//! TZif version 1, 2, and 3 parsing per RFC 8536.
//!
//! The parser validates structure and every RFC MUST it can check, ignores
//! leap-second records for all time arithmetic, and keeps only transitions
//! that fall in the `Timestamp` range. A synthetic transition at
//! `Timestamp.min.seconds` carries the offset in effect at the start of the
//! range.

const std = @import("std");
const Allocator = std.mem.Allocator;

const Date = @import("../civil/Date.zig");
const DateTime = @import("../civil/DateTime.zig");
const Time = @import("../civil/Time.zig");
const Offset = @import("../Offset.zig");
const Timestamp = @import("../Timestamp.zig");
const Posix = @import("Posix.zig");
const ZoneInfo = @import("ZoneInfo.zig");

pub const ParseError = error{
    OutOfMemory,
    InvalidTzif,
    UnsupportedTzifVersion,
    InvalidFooter,
    InvalidPosixTz,
};

const Header = struct {
    version: u8,
    isutcnt: u32,
    isstdcnt: u32,
    leapcnt: u32,
    timecnt: u32,
    typecnt: u32,
    charcnt: u32,
    body: usize,
};

const Block = struct {
    transitions: []const u8,
    types: []const u8,
    local_types: []const u8,
    designations: []const u8,
    leap: []const u8,
    isstd: []const u8,
    isut: []const u8,
};

const Footer = struct {
    posix: ?Posix,
    end: usize,
};

const max_offset_seconds: i32 = 93_599;
const domain_min: i64 = Timestamp.min.seconds;
const domain_max: i64 = Timestamp.max.seconds;

pub fn parse(gpa: Allocator, bytes: []const u8, name: ?[]const u8) ParseError!*ZoneInfo {
    const header32 = try parseHeader(bytes, 0, false);
    if (header32.version == 0) {
        const block = try validateBlock(bytes, header32, 4);
        if (header32.body + try blockLen(header32, 4) != bytes.len) {
            return error.InvalidTzif;
        }
        return build(gpa, header32, block, 4, null, name);
    }
    _ = try validateBlock(bytes, header32, 4);
    const v1_end = header32.body + try blockLen(header32, 4);
    const header64 = try parseHeader(bytes, v1_end, true);
    if (header64.version != header32.version) return error.InvalidTzif;
    const block64 = try validateBlock(bytes, header64, 8);
    const footer_at = header64.body + try blockLen(header64, 8);
    const footer = try parseFooter(bytes, footer_at);
    return build(gpa, header64, block64, 8, footer.posix, name);
}

fn parseHeader(bytes: []const u8, offset: usize, require_v2: bool) ParseError!Header {
    if (offset > bytes.len or bytes.len - offset < 44) {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
    if (!std.mem.eql(u8, bytes[offset .. offset + 4], "TZif")) {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
    const version = bytes[offset + 4];
    if (version != 0 and version != '2' and version != '3') {
        @branchHint(.cold);
        return error.UnsupportedTzifVersion;
    }
    if (require_v2 and version == 0) {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
    const header: Header = .{
        .version = version,
        .isutcnt = readU32(bytes, offset + 20),
        .isstdcnt = readU32(bytes, offset + 24),
        .leapcnt = readU32(bytes, offset + 28),
        .timecnt = readU32(bytes, offset + 32),
        .typecnt = readU32(bytes, offset + 36),
        .charcnt = readU32(bytes, offset + 40),
        .body = offset + 44,
    };
    if ((header.isutcnt != 0 and header.isutcnt != header.typecnt) or
        (header.isstdcnt != 0 and header.isstdcnt != header.typecnt))
    {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
    if (header.typecnt == 0 or header.charcnt == 0) {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
    return header;
}

fn blockLen(header: Header, time_size: u8) ParseError!usize {
    const total: u64 = @as(u64, header.timecnt) * time_size +
        header.timecnt +
        @as(u64, header.typecnt) * 6 +
        header.charcnt +
        @as(u64, header.leapcnt) * (time_size + 4) +
        header.isstdcnt +
        header.isutcnt;
    if (total > std.math.maxInt(usize)) {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
    return @intCast(total);
}

fn validateBlock(bytes: []const u8, header: Header, time_size: u8) ParseError!Block {
    const len = try blockLen(header, time_size);
    if (header.body > bytes.len or len > bytes.len - header.body) {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
    var pos = header.body;
    const transitions_len = try productLen(header.timecnt, time_size);
    const transitions = bytes[pos .. pos + transitions_len];
    pos += transitions_len;
    const types_len: usize = @intCast(header.timecnt);
    const types = bytes[pos .. pos + types_len];
    pos += types_len;
    const local_types_len = try productLen(header.typecnt, 6);
    const local_types = bytes[pos .. pos + local_types_len];
    pos += local_types_len;
    const designations = bytes[pos .. pos + @as(usize, @intCast(header.charcnt))];
    pos += designations.len;
    const leap_len = try productLen(header.leapcnt, time_size + 4);
    const leap = bytes[pos .. pos + leap_len];
    pos += leap_len;
    const isstd = bytes[pos .. pos + @as(usize, @intCast(header.isstdcnt))];
    pos += isstd.len;
    const isut = bytes[pos .. pos + @as(usize, @intCast(header.isutcnt))];

    var prev_time: ?i64 = null;
    var i: usize = 0;
    while (i < header.timecnt) : (i += 1) {
        const t = readTime(transitions, i, time_size);
        if (prev_time) |prev| {
            if (t <= prev) {
                @branchHint(.cold);
                return error.InvalidTzif;
            }
        }
        prev_time = t;
    }
    for (types) |type_index| {
        if (@as(u32, type_index) >= header.typecnt) {
            @branchHint(.cold);
            return error.InvalidTzif;
        }
    }
    i = 0;
    while (i < header.typecnt) : (i += 1) {
        const record = local_types[i * 6 ..][0..6];
        const utoff = readI32(record, 0);
        if (utoff < -max_offset_seconds or utoff > max_offset_seconds) {
            @branchHint(.cold);
            return error.InvalidTzif;
        }
        const dst = record[4];
        if (dst != 0 and dst != 1) {
            @branchHint(.cold);
            return error.InvalidTzif;
        }
        const idx = record[5];
        if (@as(u32, idx) >= header.charcnt) {
            @branchHint(.cold);
            return error.InvalidTzif;
        }
        if (std.mem.findScalar(u8, designations[idx..], 0) == null) {
            @branchHint(.cold);
            return error.InvalidTzif;
        }
    }
    if (designations[designations.len - 1] != 0) {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
    try validateLeapSeconds(leap, header.leapcnt, time_size);
    for (isstd) |indicator| {
        if (indicator != 0 and indicator != 1) {
            @branchHint(.cold);
            return error.InvalidTzif;
        }
    }
    for (isut, 0..) |indicator, k| {
        if (indicator != 0 and indicator != 1) {
            @branchHint(.cold);
            return error.InvalidTzif;
        }
        if (indicator == 1) {
            if (isstd.len == 0 or isstd[k] != 1) {
                @branchHint(.cold);
                return error.InvalidTzif;
            }
        }
    }
    return .{
        .transitions = transitions,
        .types = types,
        .local_types = local_types,
        .designations = designations,
        .leap = leap,
        .isstd = isstd,
        .isut = isut,
    };
}

fn validateLeapSeconds(leap: []const u8, count: u32, time_size: u8) ParseError!void {
    const record_len: usize = @as(usize, time_size) + 4;
    var prev_occur: i64 = 0;
    var prev_corr: i32 = 0;
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const record = leap[i * record_len ..][0..record_len];
        const occur = readTime(record, 0, time_size);
        const corr = readI32(record, time_size);
        if (i == 0) {
            if (occur < 0 or (corr != 1 and corr != -1)) {
                @branchHint(.cold);
                return error.InvalidTzif;
            }
        } else {
            const delta: i128 = @as(i128, occur) - @as(i128, prev_occur);
            if (delta < 2_419_199) {
                @branchHint(.cold);
                return error.InvalidTzif;
            }
            const diff: i64 = @as(i64, corr) - @as(i64, prev_corr);
            if (diff != 1 and diff != -1) {
                @branchHint(.cold);
                return error.InvalidTzif;
            }
        }
        prev_occur = occur;
        prev_corr = corr;
    }
}

fn parseFooter(bytes: []const u8, offset: usize) ParseError!Footer {
    if (offset >= bytes.len or bytes[offset] != '\n') {
        @branchHint(.cold);
        return error.InvalidFooter;
    }
    const rest = bytes[offset + 1 ..];
    const rel = std.mem.findScalar(u8, rest, '\n') orelse {
        @branchHint(.cold);
        return error.InvalidFooter;
    };
    const tz_bytes = rest[0..rel];
    if (std.mem.findScalar(u8, tz_bytes, 0) != null) {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
    const end = offset + 1 + rel + 1;
    if (end != bytes.len) {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
    const posix = if (tz_bytes.len == 0) null else try Posix.parse(tz_bytes);
    return .{ .posix = posix, .end = end };
}

fn build(
    gpa: Allocator,
    header: Header,
    block: Block,
    time_size: u8,
    posix_in: ?Posix,
    name: ?[]const u8,
) ParseError!*ZoneInfo {
    const info = try ZoneInfo.create(gpa);
    errdefer info.release();
    info.version = header.version;
    if (name) |nm| info.name_buf = try gpa.dupe(u8, nm);

    var kept: usize = 0;
    var i: usize = 0;
    while (i < header.timecnt) : (i += 1) {
        const t = readTime(block.transitions, i, time_size);
        if (t > domain_min and t <= domain_max) kept += 1;
    }
    const n = kept + 1;
    info.transitions = try gpa.alloc(i64, n);
    info.transition_types = try gpa.alloc(u8, n);
    info.starts = try gpa.alloc(DateTime, n);
    info.ends = try gpa.alloc(DateTime, n);
    info.kinds = try gpa.alloc(ZoneInfo.TransitionKind, n);
    info.local_types = try gpa.alloc(ZoneInfo.LocalTimeType, header.typecnt);
    info.designations = try gpa.alloc(u8, header.charcnt);
    @memcpy(info.designations, block.designations);

    i = 0;
    while (i < header.typecnt) : (i += 1) {
        const record = block.local_types[i * 6 ..][0..6];
        const utoff = readI32(record, 0);
        const idx: usize = record[5];
        const len = std.mem.findScalar(u8, info.designations[idx..], 0).?;
        info.local_types[i] = .{
            .offset = Offset.init(utoff) catch unreachable,
            .is_dst = record[4] == 1,
            .designation_off = @intCast(idx),
            .designation_len = @intCast(len),
        };
    }

    info.transitions[0] = domain_min;
    info.transition_types[0] = 0;
    var out: usize = 1;
    i = 0;
    while (i < header.timecnt) : (i += 1) {
        const t = readTime(block.transitions, i, time_size);
        const type_index = block.types[i];
        if (t <= domain_min) {
            info.transition_types[0] = type_index;
        } else if (t <= domain_max) {
            info.transitions[out] = t;
            info.transition_types[out] = type_index;
            out += 1;
        }
    }
    std.debug.assert(out == n);

    var posix_eff = posix_in;
    if (posix_eff != null and header.timecnt > 0) {
        const last_raw = readTime(block.transitions, header.timecnt - 1, time_size);
        if (last_raw > domain_max) posix_eff = null;
    }
    info.posix = posix_eff;

    info.starts[0] = DateTime.min;
    info.ends[0] = DateTime.min;
    info.kinds[0] = .unambiguous;
    i = 1;
    while (i < n) : (i += 1) {
        const before = info.local_types[info.transition_types[i - 1]].offset.seconds;
        const after = info.local_types[info.transition_types[i]].offset.seconds;
        const t = info.transitions[i];
        if (before == after) {
            info.kinds[i] = .unambiguous;
            info.starts[i] = civilFromSeconds(t + before);
            info.ends[i] = info.starts[i];
        } else if (before < after) {
            info.kinds[i] = .gap;
            info.starts[i] = civilFromSeconds(t + before);
            info.ends[i] = civilFromSeconds(t + after);
        } else {
            info.kinds[i] = .fold;
            info.starts[i] = civilFromSeconds(t + after);
            info.ends[i] = civilFromSeconds(t + before);
        }
        if (!datetimeLess(info.starts[i - 1], info.starts[i])) {
            @branchHint(.cold);
            return error.InvalidTzif;
        }
    }

    if (posix_eff) |*posix| {
        try verifyFooterConsistency(info, header, block, time_size, posix);
    }
    return info;
}

fn verifyFooterConsistency(
    info: *const ZoneInfo,
    header: Header,
    block: Block,
    time_size: u8,
    posix: *const Posix,
) ParseError!void {
    if (header.timecnt == 0) return;
    const last_raw = readTime(block.transitions, header.timecnt - 1, time_size);
    if (last_raw < domain_min or last_raw > domain_max) return;
    const last_type_index = if (last_raw == domain_min)
        info.transition_types[0]
    else
        info.transition_types[info.transitions.len - 1];
    const typ = info.local_types[last_type_index];
    const ts = Timestamp.fromSeconds(last_raw) catch unreachable;
    const result = posix.toOffsetResult(ts);
    const abbreviation = posix.abbreviationFor(result.is_dst);
    if (result.offset.seconds != typ.offset.seconds or
        result.is_dst != typ.is_dst or
        !std.mem.eql(u8, abbreviation, info.abbreviation(typ)))
    {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
}

fn productLen(count: u32, unit: u8) ParseError!usize {
    const total: u64 = @as(u64, count) * unit;
    if (total > std.math.maxInt(usize)) {
        @branchHint(.cold);
        return error.InvalidTzif;
    }
    return @intCast(total);
}

fn readTime(bytes: []const u8, index: usize, time_size: u8) i64 {
    const at = index * time_size;
    return if (time_size == 4)
        @as(i64, readI32(bytes, at))
    else
        readI64(bytes, at);
}

fn readU32(bytes: []const u8, at: usize) u32 {
    const b = bytes[at..][0..4];
    return (@as(u32, b[0]) << 24) |
        (@as(u32, b[1]) << 16) |
        (@as(u32, b[2]) << 8) |
        @as(u32, b[3]);
}

fn readI32(bytes: []const u8, at: usize) i32 {
    return @bitCast(readU32(bytes, at));
}

fn readI64(bytes: []const u8, at: usize) i64 {
    const b = bytes[at..][0..8];
    const high = readU32(b[0..4], 0);
    const low = readU32(b[4..8], 0);
    const value: u64 = (@as(u64, high) << 32) | @as(u64, low);
    return @bitCast(value);
}

fn civilFromSeconds(secs: i64) DateTime {
    const epoch_day = @divFloor(secs, 86_400);
    const second_of_day: u32 = @intCast(@mod(secs, 86_400));
    const date = Date.fromUnixEpochDay(@intCast(epoch_day)) catch unreachable;
    const time = Time.init(
        @intCast(second_of_day / 3600),
        @intCast((second_of_day % 3600) / 60),
        @intCast(second_of_day % 60),
        0,
    ) catch unreachable;
    return .fromParts(date, time);
}

fn datetimeLess(a: DateTime, b: DateTime) bool {
    if (a.date.year != b.date.year) return a.date.year < b.date.year;
    if (a.date.month != b.date.month) return a.date.month < b.date.month;
    if (a.date.day != b.date.day) return a.date.day < b.date.day;
    if (a.time.hour != b.time.hour) return a.time.hour < b.time.hour;
    if (a.time.minute != b.time.minute) return a.time.minute < b.time.minute;
    if (a.time.second != b.time.second) return a.time.second < b.time.second;
    return a.time.nanosecond < b.time.nanosecond;
}

const testing = std.testing;

test "parse every fixture" {
    const fixtures = [_][]const u8{
        @embedFile("../fixtures/tzif/america-boa-vista.tzif"),
        @embedFile("../fixtures/tzif/america-new-york-2026f.tzif"),
        @embedFile("../fixtures/tzif/america-new-york-v1.tzif"),
        @embedFile("../fixtures/tzif/america-new-york.tzif"),
        @embedFile("../fixtures/tzif/america-sao-paulo.tzif"),
        @embedFile("../fixtures/tzif/america-sitka.tzif"),
        @embedFile("../fixtures/tzif/america-st-johns.tzif"),
        @embedFile("../fixtures/tzif/antarctica-troll.tzif"),
        @embedFile("../fixtures/tzif/asia-jerusalem-2026f.tzif"),
        @embedFile("../fixtures/tzif/asia-kathmandu-2026f.tzif"),
        @embedFile("../fixtures/tzif/asia-tokyo.tzif"),
        @embedFile("../fixtures/tzif/australia-lord-howe-2026f.tzif"),
        @embedFile("../fixtures/tzif/australia-sydney-rhel8.tzif"),
        @embedFile("../fixtures/tzif/australia-tasmania.tzif"),
        @embedFile("../fixtures/tzif/europe-dublin.tzif"),
        @embedFile("../fixtures/tzif/pacific-apia-2026f.tzif"),
        @embedFile("../fixtures/tzif/pacific-honolulu.tzif"),
        @embedFile("../fixtures/tzif/right-america-new-york.tzif"),
        @embedFile("../fixtures/tzif/test-fat.tzif"),
        @embedFile("../fixtures/tzif/test-slim.tzif"),
        @embedFile("../fixtures/tzif/utc.tzif"),
    };
    for (fixtures) |bytes| {
        const info = try parse(testing.allocator, bytes, "fixture");
        info.release();
    }
}

test "version 1 file" {
    const bytes = @embedFile("../fixtures/tzif/america-new-york-v1.tzif");
    const info = try parse(testing.allocator, bytes, null);
    defer info.release();
    try testing.expectEqual(@as(u8, 0), info.version);
    try testing.expect(info.posix == null);
    try testing.expect(info.transitions.len > 2);
    try testing.expect(info.name() == null);
}

test "reject malformed TZif input" {
    const gpa = testing.allocator;
    const ny = @embedFile("../fixtures/tzif/america-new-york-2026f.tzif");
    var buf: [ny.len]u8 = undefined;

    @memcpy(&buf, ny[0..ny.len]);
    buf[0] = 'X';
    try testing.expectError(error.InvalidTzif, parse(gpa, &buf, null));

    @memcpy(&buf, ny[0..ny.len]);
    buf[4] = '4';
    try testing.expectError(error.UnsupportedTzifVersion, parse(gpa, &buf, null));

    @memcpy(&buf, ny[0..ny.len]);
    buf[4] = 0;
    try testing.expectError(error.InvalidTzif, parse(gpa, &buf, null));

    const extended = try gpa.alloc(u8, ny.len + 1);
    defer gpa.free(extended);
    @memcpy(extended[0..ny.len], ny[0..ny.len]);
    extended[ny.len] = 'x';
    try testing.expectError(error.InvalidTzif, parse(gpa, extended, null));

    const cuts = [_]usize{ 0, 4, 43, 44, 100, ny.len - 1 };
    for (cuts) |cut| {
        @memcpy(buf[0..cut], ny[0..cut]);
        const expected = if (cut == ny.len - 1) error.InvalidFooter else error.InvalidTzif;
        try testing.expectError(expected, parse(gpa, buf[0..cut], null));
    }

    // Locate the second header and the footer newline.
    var second: usize = 44;
    while (second + 4 <= ny.len) : (second += 1) {
        if (std.mem.eql(u8, ny[second .. second + 4], "TZif")) break;
    }
    var footer_open: usize = ny.len - 1;
    while (footer_open > 0) {
        footer_open -= 1;
        if (ny[footer_open] == '\n') break;
    }

    @memcpy(&buf, ny[0..ny.len]);
    buf[second + 4] = '3';
    try testing.expectError(error.InvalidTzif, parse(gpa, &buf, null));

    @memcpy(&buf, ny[0..ny.len]);
    @memcpy(buf[second + 52 .. second + 60], buf[second + 44 .. second + 52]);
    try testing.expectError(error.InvalidTzif, parse(gpa, &buf, null));

    const timecnt = (@as(u32, ny[second + 32]) << 24) |
        (@as(u32, ny[second + 33]) << 16) |
        (@as(u32, ny[second + 34]) << 8) |
        @as(u32, ny[second + 35]);
    const types_at = second + 44 + @as(usize, timecnt) * 8;
    @memcpy(&buf, ny[0..ny.len]);
    buf[types_at] = 255;
    try testing.expectError(error.InvalidTzif, parse(gpa, &buf, null));

    @memcpy(&buf, ny[0..ny.len]);
    buf[footer_open] = 'X';
    try testing.expectError(error.InvalidFooter, parse(gpa, &buf, null));

    @memcpy(&buf, ny[0..ny.len]);
    buf[footer_open + 1] = 0;
    try testing.expectError(error.InvalidTzif, parse(gpa, &buf, null));

    @memcpy(&buf, ny[0..ny.len]);
    buf[footer_open + 1] = '!';
    try testing.expectError(error.InvalidPosixTz, parse(gpa, &buf, null));
}
