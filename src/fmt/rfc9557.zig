//! RFC 9557 Internet Extended Date/Time Format (IXDTF) for zoned datetimes.
//!
//! A zoned datetime is an RFC 3339 date-time, a required time-zone annotation
//! `[Zone]` or `[±HH:MM]`, and zero or more suffix tags. Parsing is strict
//! RFC 9557 section 4.1: Temporal-only forms (offset-less time, date-only,
//! space separator, compact fields) are rejected.

const std = @import("std");
const testing = std.testing;

const DateTime = @import("../civil/DateTime.zig");
const Offset = @import("../Offset.zig");
const Timestamp = @import("../Timestamp.zig");
const Disambiguation = @import("../tz/ambiguous.zig").Disambiguation;
const Database = @import("../tz/Database.zig");
const TimeZone = @import("../tz/TimeZone.zig");
const ZonedDateTime = @import("../ZonedDateTime.zig");
const rfc3339 = @import("rfc3339.zig");

/// How a numeric offset that disagrees with the zone annotation resolves.
pub const OffsetConflict = enum {
    reject,
    always_offset,
    always_time_zone,
    prefer_offset,
};

pub const ParseOptions = struct {
    disambiguation: Disambiguation = .compatible,
    offset_conflict: OffsetConflict = .reject,
};

pub const Error = error{
    InvalidFormat,
    InvalidDate,
    InvalidTime,
    InvalidFraction,
    InvalidOffset,
    InvalidAnnotation,
    UnsupportedAnnotation,
    MissingTimeZoneAnnotation,
    OffsetConflict,
    AmbiguousGap,
    AmbiguousFold,
    OutOfRange,
    ZoneNotFound,
    ZoneUnreadable,
    InvalidTzif,
    UnsupportedTzifVersion,
    InvalidFooter,
    InvalidPosixTz,
    OutOfMemory,
};

const ZoneAnnotation = union(enum) {
    name: []const u8,
    offset: Offset,
};

/// Parse an RFC 9557 zoned datetime. The zone is looked up in `db` when the
/// annotation is an IANA name; a numeric annotation builds a fixed zone.
pub fn parseZonedDateTime(
    db: *Database,
    input: []const u8,
    options: ParseOptions,
) Error!ZonedDateTime {
    const bracket: usize = std.mem.findScalar(u8, input, '[') orelse {
        _ = try rfc3339.parseDateTimeParts(input);
        return error.MissingTimeZoneAnnotation;
    };
    const parts = try rfc3339.parseDateTimeParts(input[0..bracket]);
    var index: usize = bracket;
    const annotation = try parseAnnotations(input, &index);

    var zone: TimeZone = undefined;
    var owned = false;
    switch (annotation) {
        .offset => |offset| zone = .fixed(db.gpa, offset),
        .name => |name| {
            zone = try db.get(name);
            owned = true;
        },
    }
    defer if (owned) zone.deinit();

    const datetime = parts.datetime;
    if (parts.offset_unknown) {
        // `Z` and `-00:00` assert the UTC instant and leave the local offset
        // to the zone annotation.
        const ts = Timestamp.fromDateTime(datetime, Offset.utc) catch {
            return error.OutOfRange;
        };
        return .init(ts, zone);
    }

    const parsed = parts.offset;
    switch (options.offset_conflict) {
        .always_time_zone => return ZonedDateTime.fromDateTime(
            datetime,
            zone,
            options.disambiguation,
        ),
        .always_offset => {
            const ts = Timestamp.fromDateTime(datetime, parsed) catch {
                return error.OutOfRange;
            };
            return ZonedDateTime.init(ts, zone);
        },
        .reject, .prefer_offset => {
            const candidate = Timestamp.fromDateTime(datetime, parsed) catch {
                return error.OutOfRange;
            };
            const actual = zone.toOffset(candidate);
            if (offsetMatches(parsed, actual)) {
                // Resolve with the zone's true offset, which can differ from
                // the parsed minute-precision offset by a few seconds.
                const resolved = Timestamp.fromDateTime(datetime, actual) catch {
                    return error.OutOfRange;
                };
                return ZonedDateTime.init(resolved, zone);
            }
            if (options.offset_conflict == .reject) return error.OffsetConflict;
            return ZonedDateTime.fromDateTime(datetime, zone, options.disambiguation);
        },
    }
}

/// Print an RFC 9557 zoned datetime into a caller buffer.
///
/// The offset is numeric with minute precision (`+00:00` for zero). The
/// annotation is the zone's IANA name when known, otherwise the rounded
/// offset. Years outside 0000..9999 and offsets beyond 23:59 return
/// `error.OutOfRange`.
pub fn printZonedDateTime(
    zdt: ZonedDateTime,
    buf: []u8,
) error{ NoSpaceLeft, OutOfRange }![]const u8 {
    const dt = zdt.datetime;
    const year = dt.date.year;
    if (year < 0 or year > 9999) return error.OutOfRange;
    const nanos = dt.time.nanosecond;
    if (nanos > 999_999_999) return error.OutOfRange;

    const rounded = roundOffsetToMinutes(zdt.offset.seconds);
    const magnitude: u32 = @intCast(if (rounded < 0) -rounded else rounded);
    const offset_hours = magnitude / 3600;
    const offset_minutes = (magnitude % 3600) / 60;
    if (offset_hours > 23) return error.OutOfRange;
    const offset_text = [6]u8{
        if (zdt.offset.seconds < 0) '-' else '+',
        '0' + @as(u8, @intCast(offset_hours / 10)),
        '0' + @as(u8, @intCast(offset_hours % 10)),
        ':',
        '0' + @as(u8, @intCast(offset_minutes / 10)),
        '0' + @as(u8, @intCast(offset_minutes % 10)),
    };

    var fraction_len: usize = 0;
    if (nanos != 0) {
        fraction_len = 9;
        var value: u32 = nanos;
        while (value % 10 == 0) : (value /= 10) fraction_len -= 1;
    }
    const fraction_chars: usize = if (fraction_len == 0) 0 else 1 + fraction_len;
    const name = zdt.zone.name();
    const annotation_chars: usize = if (name) |n| 2 + n.len else 8;
    const needed: usize = 19 + fraction_chars + 6 + annotation_chars;
    if (buf.len < needed) return error.NoSpaceLeft;

    writeFour(buf[0..4], @intCast(year));
    buf[4] = '-';
    writeTwo(buf[5..7], dt.date.month);
    buf[7] = '-';
    writeTwo(buf[8..10], dt.date.day);
    buf[10] = 'T';
    writeTwo(buf[11..13], dt.time.hour);
    buf[13] = ':';
    writeTwo(buf[14..16], dt.time.minute);
    buf[16] = ':';
    writeTwo(buf[17..19], dt.time.second);
    var index: usize = 19;
    if (fraction_len > 0) {
        buf[index] = '.';
        index += 1;
        var divisor: u32 = 100_000_000;
        var digit: usize = 0;
        while (digit < fraction_len) : (digit += 1) {
            buf[index] = '0' + @as(u8, @intCast((nanos / divisor) % 10));
            index += 1;
            divisor /= 10;
        }
    }
    @memcpy(buf[index .. index + 6], &offset_text);
    index += 6;
    buf[index] = '[';
    index += 1;
    if (name) |zone_name| {
        @memcpy(buf[index .. index + zone_name.len], zone_name);
        index += zone_name.len;
    } else {
        @memcpy(buf[index .. index + 6], &offset_text);
        index += 6;
    }
    buf[index] = ']';
    index += 1;
    return buf[0..index];
}

fn parseAnnotations(input: []const u8, index: *usize) Error!ZoneAnnotation {
    var zone: ?ZoneAnnotation = null;
    var seen_suffix = false;
    while (index.* < input.len) {
        if (input[index.*] != '[') return error.InvalidAnnotation;
        index.* += 1;
        var critical = false;
        if (index.* < input.len and input[index.*] == '!') {
            critical = true;
            index.* += 1;
        }
        const start = index.*;
        while (index.* < input.len and input[index.*] != ']') : (index.* += 1) {}
        if (index.* >= input.len) return error.InvalidAnnotation;
        const content = input[start..index.*];
        index.* += 1;
        if (content.len == 0) return error.InvalidAnnotation;

        if (std.mem.findScalar(u8, content, '=') != null) {
            if (!validSuffixTag(content)) return error.InvalidAnnotation;
            if (critical) return error.UnsupportedAnnotation;
            seen_suffix = true;
        } else {
            if (seen_suffix or zone != null) return error.InvalidAnnotation;
            zone = try parseZoneAnnotation(content);
        }
    }
    return zone orelse error.MissingTimeZoneAnnotation;
}

fn validSuffixTag(content: []const u8) bool {
    const equals = std.mem.findScalar(u8, content, '=') orelse return false;
    const key = content[0..equals];
    const value = content[equals + 1 ..];
    if (key.len == 0 or value.len == 0) return false;
    if (!(isLower(key[0]) or key[0] == '_')) return false;
    for (key[1..]) |byte| {
        if (!(isLower(byte) or isDigit(byte) or byte == '_' or byte == '-')) return false;
    }
    var components = std.mem.splitScalar(u8, value, '-');
    while (components.next()) |component| {
        if (component.len == 0) return false;
        for (component) |byte| {
            if (!(isAlpha(byte) or isDigit(byte))) return false;
        }
    }
    return true;
}

fn parseZoneAnnotation(content: []const u8) Error!ZoneAnnotation {
    if (content[0] == '+' or content[0] == '-') {
        if (content.len != 6) return error.InvalidAnnotation;
        if (content[3] != ':') return error.InvalidAnnotation;
        const hour = parseTwoDigits(content[1..3]) orelse return error.InvalidAnnotation;
        const minute = parseTwoDigits(content[4..6]) orelse return error.InvalidAnnotation;
        if (hour > 23 or minute > 59) return error.InvalidAnnotation;
        const magnitude: i32 = @as(i32, @intCast(hour)) * 3600 +
            @as(i32, @intCast(minute)) * 60;
        const seconds: i32 = if (content[0] == '-') -magnitude else magnitude;
        const offset: Offset = Offset.init(seconds) catch return error.InvalidAnnotation;
        return .{ .offset = offset };
    }
    if (!validZoneName(content)) return error.InvalidAnnotation;
    return .{ .name = content };
}

fn validZoneName(content: []const u8) bool {
    var parts = std.mem.splitScalar(u8, content, '/');
    while (parts.next()) |part| {
        if (part.len == 0) return false;
        if (std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
        const first = part[0];
        if (!(isAlpha(first) or first == '.' or first == '_')) return false;
        for (part[1..]) |byte| {
            if (!(isAlpha(byte) or isDigit(byte) or byte == '.' or
                byte == '_' or byte == '-' or byte == '+'))
            {
                return false;
            }
        }
    }
    return true;
}

fn parseTwoDigits(bytes: []const u8) ?u32 {
    if (bytes.len != 2) return null;
    if (!isDigit(bytes[0]) or !isDigit(bytes[1])) return null;
    return @as(u32, bytes[0] - '0') * 10 + (bytes[1] - '0');
}

fn isAlpha(byte: u8) bool {
    return (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z');
}

fn isLower(byte: u8) bool {
    return byte >= 'a' and byte <= 'z';
}

fn isDigit(byte: u8) bool {
    return byte >= '0' and byte <= '9';
}

/// The offset rounded to the nearest minute, as jiff's
/// `round_to_nearest_minute` does: 30 or more seconds round away from zero,
/// and the result is clamped to the largest offset.
fn roundOffsetToMinutes(seconds: i32) i32 {
    const negative = seconds < 0;
    const magnitude: i64 = if (negative) -@as(i64, seconds) else @as(i64, seconds);
    var minutes: i64 = @divTrunc(magnitude + 30, 60);
    const max_minutes: i64 = 25 * 60 + 59;
    if (minutes > max_minutes) minutes = max_minutes;
    return @intCast(if (negative) -minutes * 60 else minutes * 60);
}

fn offsetMatches(parsed: Offset, actual: Offset) bool {
    if (parsed.seconds == actual.seconds) return true;
    return parsed.seconds == roundOffsetToMinutes(actual.seconds);
}

fn writeTwo(dest: []u8, value: u8) void {
    dest[0] = '0' + value / 10;
    dest[1] = '0' + value % 10;
}

fn writeFour(dest: []u8, value: u16) void {
    dest[0] = '0' + @as(u8, @intCast(value / 1000));
    dest[1] = '0' + @as(u8, @intCast((value / 100) % 10));
    dest[2] = '0' + @as(u8, @intCast((value / 10) % 10));
    dest[3] = '0' + @as(u8, @intCast(value % 10));
}

fn errorFromName(name: []const u8) Error {
    if (std.mem.eql(u8, name, "InvalidFormat")) return error.InvalidFormat;
    if (std.mem.eql(u8, name, "InvalidDate")) return error.InvalidDate;
    if (std.mem.eql(u8, name, "InvalidTime")) return error.InvalidTime;
    if (std.mem.eql(u8, name, "InvalidFraction")) return error.InvalidFraction;
    if (std.mem.eql(u8, name, "InvalidOffset")) return error.InvalidOffset;
    if (std.mem.eql(u8, name, "InvalidAnnotation")) return error.InvalidAnnotation;
    if (std.mem.eql(u8, name, "UnsupportedAnnotation")) return error.UnsupportedAnnotation;
    if (std.mem.eql(u8, name, "MissingTimeZoneAnnotation")) {
        return error.MissingTimeZoneAnnotation;
    }
    if (std.mem.eql(u8, name, "OffsetConflict")) return error.OffsetConflict;
    if (std.mem.eql(u8, name, "AmbiguousGap")) return error.AmbiguousGap;
    if (std.mem.eql(u8, name, "AmbiguousFold")) return error.AmbiguousFold;
    if (std.mem.eql(u8, name, "OutOfRange")) return error.OutOfRange;
    if (std.mem.eql(u8, name, "ZoneNotFound")) return error.ZoneNotFound;
    if (std.mem.eql(u8, name, "ZoneUnreadable")) return error.ZoneUnreadable;
    if (std.mem.eql(u8, name, "InvalidTzif")) return error.InvalidTzif;
    if (std.mem.eql(u8, name, "UnsupportedTzifVersion")) {
        return error.UnsupportedTzifVersion;
    }
    if (std.mem.eql(u8, name, "InvalidFooter")) return error.InvalidFooter;
    if (std.mem.eql(u8, name, "InvalidPosixTz")) return error.InvalidPosixTz;
    if (std.mem.eql(u8, name, "OutOfMemory")) return error.OutOfMemory;
    unreachable;
}

const vector_fixture = @embedFile("../fixtures/rfc9557.tsv");

fn parseDisambiguation(text: []const u8) !Disambiguation {
    if (std.mem.eql(u8, text, "compatible")) return .compatible;
    if (std.mem.eql(u8, text, "earlier")) return .earlier;
    if (std.mem.eql(u8, text, "later")) return .later;
    if (std.mem.eql(u8, text, "reject")) return .reject;
    return error.BadFixture;
}

fn parseConflict(text: []const u8) !OffsetConflict {
    if (std.mem.eql(u8, text, "reject")) return .reject;
    if (std.mem.eql(u8, text, "always_offset")) return .always_offset;
    if (std.mem.eql(u8, text, "always_time_zone")) return .always_time_zone;
    if (std.mem.eql(u8, text, "prefer_offset")) return .prefer_offset;
    return error.BadFixture;
}

test "RFC 9557 conformance vectors" {
    var db: Database = try .init(testing.allocator, testing.io, .{
        .dir = "src/fixtures/zoneinfo",
    });
    defer db.deinit();

    var lines = std.mem.splitScalar(u8, vector_fixture, '\n');
    var ok_count: usize = 0;
    var error_count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const kind = fields.next() orelse return error.BadFixture;
        const expected_error = fields.next() orelse return error.BadFixture;
        const disambiguation_text = fields.next() orelse return error.BadFixture;
        const conflict_text = fields.next() orelse return error.BadFixture;
        const seconds_text = fields.next() orelse return error.BadFixture;
        const nanos_text = fields.next() orelse return error.BadFixture;
        const offset_text = fields.next() orelse return error.BadFixture;
        const zone_text = fields.next() orelse return error.BadFixture;
        const canonical = fields.next() orelse return error.BadFixture;
        const input = fields.next() orelse return error.BadFixture;
        try testing.expect(fields.next() == null);

        const options: ParseOptions = .{
            .disambiguation = try parseDisambiguation(disambiguation_text),
            .offset_conflict = try parseConflict(conflict_text),
        };
        if (std.mem.eql(u8, kind, "ok")) {
            var zdt = try parseZonedDateTime(&db, input, options);
            defer zdt.deinit();
            const seconds = try std.fmt.parseInt(i64, seconds_text, 10);
            const nanos = try std.fmt.parseInt(i32, nanos_text, 10);
            const offset_seconds = try std.fmt.parseInt(i32, offset_text, 10);
            try testing.expectEqual(seconds, zdt.timestamp.seconds);
            try testing.expectEqual(nanos, zdt.timestamp.nanoseconds);
            try testing.expectEqual(offset_seconds, zdt.offset.seconds);
            if (std.mem.eql(u8, zone_text, "-")) {
                try testing.expect(zdt.zone.name() == null);
            } else {
                try testing.expectEqualStrings(zone_text, zdt.zone.name().?);
            }
            // Invariants: offset and datetime agree with the zone and instant.
            const zone_offset = zdt.zone.toOffset(zdt.timestamp);
            try testing.expectEqual(zdt.offset.seconds, zone_offset.seconds);
            const derived: DateTime = zdt.timestamp.toDateTime(zdt.offset);
            try testing.expectEqual(derived, zdt.datetime);

            var buf: [256]u8 = undefined;
            if (std.mem.eql(u8, canonical, "-")) {
                try testing.expectError(error.OutOfRange, printZonedDateTime(zdt, &buf));
            } else {
                const printed = try printZonedDateTime(zdt, &buf);
                try testing.expectEqualStrings(canonical, printed);
                if (@rem(zdt.offset.seconds, 60) == 0) {
                    var reparsed = try parseZonedDateTime(&db, printed, .{});
                    defer reparsed.deinit();
                    const want_seconds = zdt.timestamp.seconds;
                    const want_nanos = zdt.timestamp.nanoseconds;
                    const want_offset = zdt.offset.seconds;
                    try testing.expectEqual(want_seconds, reparsed.timestamp.seconds);
                    try testing.expectEqual(want_nanos, reparsed.timestamp.nanoseconds);
                    try testing.expectEqual(want_offset, reparsed.offset.seconds);
                    var exact: [256]u8 = undefined;
                    const printed_again = try printZonedDateTime(reparsed, &exact);
                    try testing.expectEqualStrings(printed, printed_again);
                }
            }
            ok_count += 1;
        } else {
            const expected = errorFromName(expected_error);
            try testing.expectError(expected, parseZonedDateTime(&db, input, options));
            error_count += 1;
        }
    }
    try testing.expect(ok_count >= 100);
    try testing.expect(error_count >= 70);
}

test "print needs exactly the advertised buffer" {
    var db: Database = try .init(testing.allocator, testing.io, .{
        .dir = "src/fixtures/zoneinfo",
    });
    defer db.deinit();
    var zdt = try parseZonedDateTime(
        &db,
        "2024-06-15T12:34:56.123-04:00[America/New_York]",
        .{},
    );
    defer zdt.deinit();
    var big: [128]u8 = undefined;
    const printed = try printZonedDateTime(zdt, &big);
    try testing.expectEqualStrings(
        "2024-06-15T12:34:56.123-04:00[America/New_York]",
        printed,
    );
    try testing.expectEqual(@as(usize, 47), printed.len);

    var exact: [47]u8 = undefined;
    const exact_print = try printZonedDateTime(zdt, &exact);
    try testing.expectEqualStrings(printed, exact_print);

    var small: [46]u8 = undefined;
    try testing.expectError(error.NoSpaceLeft, printZonedDateTime(zdt, &small));
}

test "fixed offset annotation prints its own offset twice" {
    var db: Database = try .init(testing.allocator, testing.io, .{
        .dir = "src/fixtures/zoneinfo",
    });
    defer db.deinit();
    var zdt = try parseZonedDateTime(&db, "2024-06-15T12:00:00+05:30[+05:30]", .{});
    defer zdt.deinit();
    try testing.expect(zdt.zone.name() == null);
    var buf: [64]u8 = undefined;
    const printed = try printZonedDateTime(zdt, &buf);
    try testing.expectEqualStrings("2024-06-15T12:00:00+05:30[+05:30]", printed);
}

test "print rejects offsets beyond RFC 9557's hour range" {
    const offset: Offset = try .init(24 * 3600);
    const zone: TimeZone = .fixed(testing.allocator, offset);
    defer zone.deinit();
    const ts: Timestamp = try .init(1_718_454_896, 0);
    var zdt: ZonedDateTime = .init(ts, zone);
    defer zdt.deinit();
    var buf: [64]u8 = undefined;
    try testing.expectError(error.OutOfRange, printZonedDateTime(zdt, &buf));
}
