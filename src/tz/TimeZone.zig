//! A reference-counted time zone handle.

const std = @import("std");
const Allocator = std.mem.Allocator;

const DateTime = @import("../civil/DateTime.zig");
const Offset = @import("../Offset.zig");
const Timestamp = @import("../Timestamp.zig");
const Ambiguous = @import("ambiguous.zig");
const AmbiguousOffset = Ambiguous.AmbiguousOffset;
const AmbiguousTimestamp = Ambiguous.AmbiguousTimestamp;
const Disambiguation = Ambiguous.Disambiguation;
const Posix = @import("Posix.zig");
const Tzif = @import("tzif.zig");
const ZoneInfo = @import("ZoneInfo.zig");

const TimeZone = @This();

/// Whether an offset is standard time or daylight saving time.
pub const Dst = enum { standard, daylight };

/// The offset in effect at an instant, with its abbreviation.
pub const OffsetInfo = struct {
    offset: Offset,
    dst: Dst,
    /// Borrowed from the zone. Valid while this handle lives.
    abbreviation: []const u8,
};

const Kind = union(enum) {
    zone: *ZoneInfo,
    fixed: Offset,
};

kind: Kind,

pub const FromPosixError = error{ OutOfMemory, InvalidPosixTz };
pub const FromTzifError = error{
    OutOfMemory,
    InvalidTzif,
    UnsupportedTzifVersion,
    InvalidFooter,
    InvalidPosixTz,
};
pub const ToTimestampError = error{ AmbiguousGap, AmbiguousFold, OutOfRange };

/// The UTC zone. This does not allocate.
pub fn utc(gpa: Allocator) TimeZone {
    _ = gpa;
    return .{ .kind = .{ .fixed = Offset.utc } };
}

/// A zone with a constant offset. This does not allocate.
pub fn fixed(gpa: Allocator, offset: Offset) TimeZone {
    _ = gpa;
    return .{ .kind = .{ .fixed = offset } };
}

/// Builds a zone from a POSIX TZ rule.
pub fn fromPosix(gpa: Allocator, rule: []const u8) FromPosixError!TimeZone {
    const parsed: Posix = try .parse(rule);
    const info = try ZoneInfo.create(gpa);
    errdefer info.release();
    info.posix = parsed;
    info.version = 0;
    info.transitions = try gpa.alloc(i64, 1);
    info.transition_types = try gpa.alloc(u8, 1);
    info.starts = try gpa.alloc(DateTime, 1);
    info.ends = try gpa.alloc(DateTime, 1);
    info.kinds = try gpa.alloc(ZoneInfo.TransitionKind, 1);
    info.local_types = try gpa.alloc(ZoneInfo.LocalTimeType, 1);
    const abbrev = parsed.stdAbbreviation();
    info.designations = try gpa.alloc(u8, abbrev.len);
    @memcpy(info.designations, abbrev);
    info.local_types[0] = .{
        .offset = parsed.std_offset,
        .is_dst = false,
        .designation_off = 0,
        .designation_len = @intCast(abbrev.len),
    };
    info.transitions[0] = Timestamp.min.seconds;
    info.transition_types[0] = 0;
    info.starts[0] = DateTime.min;
    info.ends[0] = DateTime.min;
    info.kinds[0] = .unambiguous;
    return .{ .kind = .{ .zone = info } };
}

/// Builds a zone from raw TZif bytes. The caller's bytes are not retained.
pub fn fromTzif(gpa: Allocator, bytes: []const u8) FromTzifError!TimeZone {
    return .{ .kind = .{ .zone = try Tzif.parse(gpa, bytes, null) } };
}

/// Takes ownership of a zone info allocation. Internal to the tz layer.
pub fn adoptZone(info: *ZoneInfo) TimeZone {
    return .{ .kind = .{ .zone = info } };
}

/// Adds an owner to this handle.
pub fn clone(self: TimeZone) TimeZone {
    switch (self.kind) {
        .zone => |info| info.retain(),
        .fixed => {},
    }
    return self;
}

/// Drops one owner, freeing the zone when the last owner is gone.
pub fn deinit(self: TimeZone) void {
    switch (self.kind) {
        .zone => |info| info.release(),
        .fixed => {},
    }
}

/// Returns the IANA name when this zone came from a database lookup.
pub fn name(self: TimeZone) ?[]const u8 {
    return switch (self.kind) {
        .zone => |info| info.name(),
        .fixed => null,
    };
}

/// Returns the offset in effect at the instant.
pub fn toOffset(self: TimeZone, ts: Timestamp) Offset {
    return switch (self.kind) {
        .fixed => |offset| offset,
        .zone => |info| zoneOffset(info, ts),
    };
}

/// Returns the offset, DST status, and abbreviation at the instant.
pub fn toOffsetInfo(self: TimeZone, ts: Timestamp) OffsetInfo {
    return switch (self.kind) {
        .fixed => |offset| .{
            .offset = offset,
            .dst = .standard,
            .abbreviation = "",
        },
        .zone => |info| zoneOffsetInfo(info, ts),
    };
}

/// Converts an instant to local civil time.
pub fn toDateTime(self: TimeZone, ts: Timestamp) DateTime {
    return ts.toDateTime(self.toOffset(ts));
}

/// Classifies a civil datetime against this zone.
pub fn toAmbiguousTimestamp(self: TimeZone, dt: DateTime) AmbiguousTimestamp {
    return switch (self.kind) {
        .fixed => |offset| .{
            .datetime = dt,
            .offset = .{ .unambiguous = offset },
        },
        .zone => |info| zoneAmbiguous(info, dt),
    };
}

/// Resolves a civil datetime to an instant with the given policy.
pub fn toTimestamp(self: TimeZone, dt: DateTime, d: Disambiguation) ToTimestampError!Timestamp {
    return self.toAmbiguousTimestamp(dt).resolve(d);
}

fn zoneOffset(info: *const ZoneInfo, ts: Timestamp) Offset {
    const index = findTransition(info, ts.seconds);
    if (index == info.transitions.len - 1) {
        if (info.posix) |*posix| return posix.toOffset(ts);
    }
    return info.localTimeType(index).offset;
}

fn zoneOffsetInfo(info: *const ZoneInfo, ts: Timestamp) OffsetInfo {
    const index = findTransition(info, ts.seconds);
    if (index == info.transitions.len - 1) {
        if (info.posix) |*posix| {
            const result = posix.toOffsetResult(ts);
            return .{
                .offset = result.offset,
                .dst = if (result.is_dst) .daylight else .standard,
                .abbreviation = posix.abbreviationFor(result.is_dst),
            };
        }
    }
    const typ = info.localTimeType(index);
    return .{
        .offset = typ.offset,
        .dst = if (typ.is_dst) .daylight else .standard,
        .abbreviation = info.abbreviation(typ),
    };
}

fn zoneAmbiguous(info: *const ZoneInfo, dt: DateTime) AmbiguousTimestamp {
    const index = findCivilStart(info, dt);
    const typ = info.localTimeType(index);
    const this_offset = typ.offset;
    switch (info.kinds[index]) {
        .unambiguous => {},
        .gap, .fold => {
            if (datetimeLess(dt, info.ends[index])) {
                const prev_offset = info.localTimeType(index - 1).offset;
                const ambiguous: AmbiguousOffset = if (info.kinds[index] == .gap)
                    .{ .gap = .{ .before = prev_offset, .after = this_offset } }
                else
                    .{ .fold = .{ .before = prev_offset, .after = this_offset } };
                return .{ .datetime = dt, .offset = ambiguous };
            }
        },
    }
    if (index == info.starts.len - 1) {
        if (info.posix) |*posix| {
            return .{ .datetime = dt, .offset = posix.toAmbiguousOffset(dt) };
        }
    }
    return .{ .datetime = dt, .offset = .{ .unambiguous = this_offset } };
}

fn findTransition(info: *const ZoneInfo, seconds: i64) usize {
    var lo: usize = 0;
    var hi: usize = info.transitions.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (info.transitions[mid] <= seconds) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo - 1;
}

fn findCivilStart(info: *const ZoneInfo, dt: DateTime) usize {
    var lo: usize = 0;
    var hi: usize = info.starts.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (!datetimeLess(dt, info.starts[mid])) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo - 1;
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

fn fixtureBytes(zone_name: []const u8) ![]const u8 {
    const map = struct {
        const entries = [_]struct { name: []const u8, bytes: []const u8 }{
            .{
                .name = "America/New_York",
                .bytes = @embedFile("../fixtures/tzif/america-new-york-2026f.tzif"),
            },
            .{
                .name = "America/New_York_v1",
                .bytes = @embedFile("../fixtures/tzif/america-new-york-v1.tzif"),
            },
            .{
                .name = "America/St_Johns",
                .bytes = @embedFile("../fixtures/tzif/america-st-johns.tzif"),
            },
            .{
                .name = "Antarctica/Troll",
                .bytes = @embedFile("../fixtures/tzif/antarctica-troll.tzif"),
            },
            .{
                .name = "Asia/Jerusalem",
                .bytes = @embedFile("../fixtures/tzif/asia-jerusalem-2026f.tzif"),
            },
            .{
                .name = "Asia/Kathmandu",
                .bytes = @embedFile("../fixtures/tzif/asia-kathmandu-2026f.tzif"),
            },
            .{ .name = "Asia/Tokyo", .bytes = @embedFile("../fixtures/tzif/asia-tokyo.tzif") },
            .{
                .name = "Australia/Lord_Howe",
                .bytes = @embedFile("../fixtures/tzif/australia-lord-howe-2026f.tzif"),
            },
            .{
                .name = "Europe/Dublin",
                .bytes = @embedFile("../fixtures/tzif/europe-dublin.tzif"),
            },
            .{
                .name = "Pacific/Apia",
                .bytes = @embedFile("../fixtures/tzif/pacific-apia-2026f.tzif"),
            },
            .{
                .name = "Pacific/Honolulu",
                .bytes = @embedFile("../fixtures/tzif/pacific-honolulu.tzif"),
            },
            .{
                .name = "right/America/New_York",
                .bytes = @embedFile("../fixtures/tzif/right-america-new-york.tzif"),
            },
            .{ .name = "Test/Fat", .bytes = @embedFile("../fixtures/tzif/test-fat.tzif") },
            .{ .name = "Test/Slim", .bytes = @embedFile("../fixtures/tzif/test-slim.tzif") },
        };
    };
    for (map.entries) |entry| {
        if (std.mem.eql(u8, entry.name, zone_name)) return entry.bytes;
    }
    return error.BadFixture;
}

fn nextField(fields: anytype) ![]const u8 {
    return fields.next() orelse error.BadFixture;
}

fn nextInt(comptime T: type, fields: anytype) !T {
    return std.fmt.parseInt(T, try nextField(fields), 10);
}

test "zone offset conformance table" {
    const fixture = @embedFile("../fixtures/zone_offsets.tsv");
    var lines = std.mem.splitScalar(u8, fixture, '\n');
    var current_name: []const u8 = "";
    var current: ?TimeZone = null;
    defer if (current) |zone| zone.deinit();
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const zone_name = try nextField(&fields);
        if (current == null or !std.mem.eql(u8, current_name, zone_name)) {
            if (current) |zone| zone.deinit();
            current = try .fromTzif(testing.allocator, try fixtureBytes(zone_name));
            current_name = zone_name;
        }
        const zone = current.?;
        const seconds = try nextInt(i64, &fields);
        const expected_offset = try nextInt(i32, &fields);
        const expected_abbrev = try nextField(&fields);
        const expected_dst = try nextInt(u8, &fields);
        const year = try nextInt(i16, &fields);
        const month = try nextInt(u8, &fields);
        const day = try nextInt(u8, &fields);
        const hour = try nextInt(u8, &fields);
        const minute = try nextInt(u8, &fields);
        const second = try nextInt(u8, &fields);
        try testing.expect(fields.next() == null);

        const ts: Timestamp = try .fromSeconds(seconds);
        const info = zone.toOffsetInfo(ts);
        try testing.expectEqual(expected_offset, info.offset.seconds);
        try testing.expectEqual(expected_dst == 1, info.dst == .daylight);
        try testing.expectEqualStrings(expected_abbrev, info.abbreviation);
        const dt = zone.toDateTime(ts);
        try testing.expectEqual(year, dt.date.year);
        try testing.expectEqual(month, dt.date.month);
        try testing.expectEqual(day, dt.date.day);
        try testing.expectEqual(hour, dt.time.hour);
        try testing.expectEqual(minute, dt.time.minute);
        try testing.expectEqual(second, dt.time.second);
        count += 1;
    }
    try testing.expect(count >= 300);
}

test "zone ambiguous conformance table" {
    const fixture = @embedFile("../fixtures/zone_ambiguous.tsv");
    var lines = std.mem.splitScalar(u8, fixture, '\n');
    var current_name: []const u8 = "";
    var current: ?TimeZone = null;
    defer if (current) |zone| zone.deinit();
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const zone_name = try nextField(&fields);
        if (current == null or !std.mem.eql(u8, current_name, zone_name)) {
            if (current) |zone| zone.deinit();
            current = try .fromTzif(testing.allocator, try fixtureBytes(zone_name));
            current_name = zone_name;
        }
        const zone = current.?;
        const year = try nextInt(i16, &fields);
        const month = try nextInt(u8, &fields);
        const day = try nextInt(u8, &fields);
        const hour = try nextInt(u8, &fields);
        const minute = try nextInt(u8, &fields);
        const second = try nextInt(u8, &fields);
        const nanosecond = try nextInt(u32, &fields);
        const kind = try nextField(&fields);
        const before_text = try nextField(&fields);
        const after_text = try nextField(&fields);
        const compatible = try nextInt(i64, &fields);
        const earlier = try nextInt(i64, &fields);
        const later = try nextInt(i64, &fields);
        try testing.expect(fields.next() == null);

        const dt: DateTime = try .init(year, month, day, hour, minute, second, nanosecond);
        const amb = zone.toAmbiguousTimestamp(dt);
        const resolved_compatible = try amb.resolve(.compatible);
        const resolved_earlier = try amb.resolve(.earlier);
        const resolved_later = try amb.resolve(.later);
        try testing.expectEqual(compatible, resolved_compatible.seconds);
        try testing.expectEqual(earlier, resolved_earlier.seconds);
        try testing.expectEqual(later, resolved_later.seconds);
        try testing.expectEqual(@as(i32, @intCast(nanosecond)), resolved_compatible.nanoseconds);
        if (std.mem.eql(u8, kind, "unambiguous")) {
            try testing.expectEqual(compatible, resolved_compatible.seconds);
            try testing.expect(amb.offset == .unambiguous);
        } else if (std.mem.eql(u8, kind, "gap")) {
            const before = try std.fmt.parseInt(i32, before_text, 10);
            const after = try std.fmt.parseInt(i32, after_text, 10);
            try testing.expect(amb.offset == .gap);
            try testing.expectEqual(before, amb.offset.gap.before.seconds);
            try testing.expectEqual(after, amb.offset.gap.after.seconds);
            try testing.expectError(error.AmbiguousGap, amb.resolve(.reject));
        } else if (std.mem.eql(u8, kind, "fold")) {
            const before = try std.fmt.parseInt(i32, before_text, 10);
            const after = try std.fmt.parseInt(i32, after_text, 10);
            try testing.expect(amb.offset == .fold);
            try testing.expectEqual(before, amb.offset.fold.before.seconds);
            try testing.expectEqual(after, amb.offset.fold.after.seconds);
            try testing.expectError(error.AmbiguousFold, amb.resolve(.reject));
        } else {
            return error.BadFixture;
        }
        count += 1;
    }
    try testing.expect(count >= 35);
}

test "pre-first-transition LMT" {
    const bytes = @embedFile("../fixtures/tzif/america-new-york-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();
    const ts: Timestamp = try .fromSeconds(-3786807838);
    const info = zone.toOffsetInfo(ts);
    try testing.expectEqual(@as(i32, -17762), info.offset.seconds);
    try testing.expectEqualStrings("LMT", info.abbreviation);
    try testing.expect(info.dst == .standard);
    const dt: DateTime = try .init(1850, 1, 1, 0, 0, 0, 0);
    const resolved = try zone.toTimestamp(dt, .compatible);
    try testing.expectEqual(@as(i64, -3786807838), resolved.seconds);
}

test "honolulu gap at the last transition" {
    const bytes = @embedFile("../fixtures/tzif/pacific-honolulu.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();
    const dt: DateTime = try .init(1947, 6, 8, 2, 15, 0, 0);
    const amb = zone.toAmbiguousTimestamp(dt);
    try testing.expect(amb.offset == .gap);
    try testing.expectEqual(@as(i32, -37800), amb.offset.gap.before.seconds);
    try testing.expectEqual(@as(i32, -36000), amb.offset.gap.after.seconds);
    try testing.expectEqual(@as(i64, -712149300), (try amb.resolve(.compatible)).seconds);
    try testing.expectEqual(@as(i64, -712151100), (try amb.resolve(.earlier)).seconds);
    try testing.expectEqual(@as(i64, -712149300), (try amb.resolve(.later)).seconds);
    try testing.expectError(error.AmbiguousGap, amb.resolve(.reject));
}

test "fixed and utc handles" {
    const offset: Offset = try .init(-5 * 3600);
    const fixed_zone: TimeZone = .fixed(testing.allocator, offset);
    const fixed_clone = fixed_zone.clone();
    defer fixed_clone.deinit();
    defer fixed_zone.deinit();
    try testing.expect(fixed_zone.name() == null);
    const ts: Timestamp = try .fromSeconds(0);
    try testing.expectEqual(@as(i32, -18000), fixed_zone.toOffset(ts).seconds);
    const info = fixed_zone.toOffsetInfo(ts);
    try testing.expectEqual(@as(i32, -18000), info.offset.seconds);
    try testing.expectEqualStrings("", info.abbreviation);
    try testing.expect(info.dst == .standard);
    const dt: DateTime = try .init(2024, 7, 1, 12, 0, 0, 0);
    try testing.expectEqual(
        @as(i64, 1719835200 + 5 * 3600),
        (try fixed_zone.toTimestamp(dt, .compatible)).seconds,
    );
    const amb = fixed_zone.toAmbiguousTimestamp(dt);
    try testing.expect(amb.offset == .unambiguous);
    try testing.expectEqual(@as(i32, -18000), amb.offset.unambiguous.seconds);

    const utc_zone: TimeZone = .utc(testing.allocator);
    defer utc_zone.deinit();
    try testing.expectEqual(@as(i32, 0), utc_zone.toOffset(ts).seconds);

    const max_dt: DateTime = .{
        .date = .{ .year = 9999, .month = 12, .day = 31 },
        .time = .{ .hour = 23, .minute = 59, .second = 59, .nanosecond = 999_999_999 },
    };
    const min_zone: TimeZone = .fixed(testing.allocator, Offset.min);
    defer min_zone.deinit();
    try testing.expectError(error.OutOfRange, min_zone.toTimestamp(max_dt, .compatible));
}

test "posix zone handle" {
    const zone: TimeZone = try .fromPosix(testing.allocator, "EST5EDT,M3.2.0,M11.1.0");
    defer zone.deinit();
    try testing.expect(zone.name() == null);
    const zone_clone = zone.clone();
    defer zone_clone.deinit();
    const gap_dt: DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
    const gap = zone.toAmbiguousTimestamp(gap_dt);
    try testing.expect(gap.offset == .gap);
    try testing.expectEqual(@as(i32, -18000), gap.offset.gap.before.seconds);
    try testing.expectEqual(@as(i32, -14400), gap.offset.gap.after.seconds);
    try testing.expectEqual(@as(i64, 1710055800), (try gap.resolve(.compatible)).seconds);
    const fold_dt: DateTime = try .init(2024, 11, 3, 1, 30, 0, 0);
    const fold = zone.toAmbiguousTimestamp(fold_dt);
    try testing.expect(fold.offset == .fold);
    try testing.expectEqual(@as(i64, 1730611800), (try fold.resolve(.compatible)).seconds);
    try testing.expectEqual(@as(i64, 1730615400), (try fold.resolve(.later)).seconds);
    const summer: Timestamp = try .fromSeconds(1_719_792_000);
    const info = zone.toOffsetInfo(summer);
    try testing.expectEqual(@as(i32, -14400), info.offset.seconds);
    try testing.expectEqualStrings("EDT", info.abbreviation);
    try testing.expect(info.dst == .daylight);
    try testing.expectError(error.InvalidPosixTz, TimeZone.fromPosix(testing.allocator, "nope"));
}
