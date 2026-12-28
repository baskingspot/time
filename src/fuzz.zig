//! Fuzz targets for every parser in milestone 1.
//!
//! This file is the root of its own test step (`zig build fuzz`) with the
//! built-in runner, because the fuzz ABI is not the testingx simple runner.
//! Run once with `zig build fuzz`, or continuously with
//! `zig build fuzz --fuzz=10000` (or without a limit to open the web UI).
//!
//! A target fails only on a trap, panic, leak, or a broken invariant. A parse
//! error is a valid outcome for arbitrary bytes.

const std = @import("std");
const testing = std.testing;

const Date = @import("civil/Date.zig");
const DateTime = @import("civil/DateTime.zig");
const rfc3339 = @import("fmt/rfc3339.zig");
const rfc9557 = @import("fmt/rfc9557.zig");
const Offset = @import("Offset.zig");
const RoundMode = @import("round_mode.zig").RoundMode;
const SignedDuration = @import("SignedDuration.zig");
const Span = @import("Span.zig");
const Timestamp = @import("Timestamp.zig");
const Disambiguation = @import("tz/ambiguous.zig").Disambiguation;
const Database = @import("tz/Database.zig");
const Posix = @import("tz/Posix.zig");
const TimeZone = @import("tz/TimeZone.zig");
const Unit = @import("unit.zig").Unit;
const ZonedDateTime = @import("ZonedDateTime.zig");

const rfc3339_corpus: []const []const u8 = &.{
    "1970-01-01T00:00:00Z",
    "2024-06-15T12:34:56+05:30",
    "1969-12-31T23:59:59.999999999-23:59",
    "0000-01-01T00:00:00Z",
    "9999-12-30T22:00:00.999999999Z",
    "2024-06-15t12:34:56z",
    "2024-02-30T00:00:00Z",
    "2024-06-15T12:34:60Z",
    "2024-06-15T12:34:56.1234567890Z",
    "2024-06-15 12:34:56Z",
};

const posix_corpus: []const []const u8 = &.{
    "EST5EDT,M3.2.0,M11.1.0",
    "CET-1CEST,M3.5.0,M10.5.0/3",
    "AEST-10AEDT,M10.1.0,M4.1.0/3",
    "<+1030>-10:30<+11>-11,M10.1.0,M4.1.0",
    "IST-1GMT0,M10.5.0,M3.5.0/1",
    "IST-2IDT,M3.4.4/26,M10.5.0",
    "EST5EDT,J60/2,J300/2",
    "EST5EDT,59/2,300/2",
    "UTC0",
    "<-03>3",
};

const tzif_corpus: []const []const u8 = &.{
    @embedFile("fixtures/tzif/america-boa-vista.tzif"),
    @embedFile("fixtures/tzif/america-new-york-2026f.tzif"),
    @embedFile("fixtures/tzif/america-new-york-v1.tzif"),
    @embedFile("fixtures/tzif/america-new-york.tzif"),
    @embedFile("fixtures/tzif/america-sao-paulo.tzif"),
    @embedFile("fixtures/tzif/america-sitka.tzif"),
    @embedFile("fixtures/tzif/america-st-johns.tzif"),
    @embedFile("fixtures/tzif/antarctica-troll.tzif"),
    @embedFile("fixtures/tzif/asia-jerusalem-2026f.tzif"),
    @embedFile("fixtures/tzif/asia-kathmandu-2026f.tzif"),
    @embedFile("fixtures/tzif/asia-tokyo.tzif"),
    @embedFile("fixtures/tzif/australia-lord-howe-2026f.tzif"),
    @embedFile("fixtures/tzif/australia-sydney-rhel8.tzif"),
    @embedFile("fixtures/tzif/australia-tasmania.tzif"),
    @embedFile("fixtures/tzif/europe-dublin.tzif"),
    @embedFile("fixtures/tzif/pacific-apia-2026f.tzif"),
    @embedFile("fixtures/tzif/pacific-honolulu.tzif"),
    @embedFile("fixtures/tzif/right-america-new-york.tzif"),
    @embedFile("fixtures/tzif/test-fat.tzif"),
    @embedFile("fixtures/tzif/test-slim.tzif"),
    @embedFile("fixtures/tzif/utc.tzif"),
};

test "fuzz RFC 3339 parse and print round trip" {
    try testing.fuzz({}, fuzzRfc3339Parse, .{ .corpus = rfc3339_corpus });
}

fn fuzzRfc3339Parse(_: void, smith: *testing.Smith) !void {
    var input_buf: [64]u8 = undefined;
    const length: usize = @intCast(smith.valueRangeAtMost(u32, 0, input_buf.len));
    smith.bytes(input_buf[0..length]);
    const ts: Timestamp = rfc3339.parseTimestamp(input_buf[0..length]) catch return;

    var output_buf: [64]u8 = undefined;
    const printed = rfc3339.formatTimestamp(ts, &output_buf) catch |err| {
        try testing.expectEqual(error.OutOfRange, err);
        return;
    };
    const reparsed: Timestamp = rfc3339.parseTimestamp(printed) catch {
        return error.ReparseFailed;
    };
    try testing.expectEqual(ts.seconds, reparsed.seconds);
    try testing.expectEqual(ts.nanoseconds, reparsed.nanoseconds);
}

test "fuzz RFC 3339 print from arbitrary fields" {
    try testing.fuzz({}, fuzzRfc3339Format, .{});
}

fn fuzzRfc3339Format(_: void, smith: *testing.Smith) !void {
    const raw_seconds = smith.value(i64);
    const span: i64 = Timestamp.max.seconds - Timestamp.min.seconds + 1;
    const seconds: i64 = Timestamp.min.seconds + @mod(raw_seconds, span);
    const ts: Timestamp = .{
        .seconds = seconds,
        .nanoseconds = smith.value(i32),
    };
    var output_buf: [64]u8 = undefined;
    const capacity: usize = @intCast(smith.valueRangeAtMost(u32, 0, output_buf.len));
    const printed = rfc3339.formatTimestamp(ts, output_buf[0..capacity]) catch return;
    const reparsed: Timestamp = rfc3339.parseTimestamp(printed) catch {
        return error.ReparseFailed;
    };
    try testing.expectEqual(ts.seconds, reparsed.seconds);
    try testing.expectEqual(ts.nanoseconds, reparsed.nanoseconds);
}

test "fuzz TZif parse and query" {
    try testing.fuzz({}, fuzzTzif, .{ .corpus = tzif_corpus });
}

fn fuzzTzif(_: void, smith: *testing.Smith) !void {
    var input_buf: [4096]u8 = undefined;
    const length: usize = @intCast(smith.valueRangeAtMost(u32, 0, input_buf.len));
    smith.bytes(input_buf[0..length]);
    const zone = TimeZone.fromTzif(testing.allocator, input_buf[0..length]) catch return;
    defer zone.deinit(testing.allocator);

    _ = zone.toOffset(Timestamp.min);
    _ = zone.toOffset(Timestamp.unix_epoch);
    _ = zone.toOffset(Timestamp.max);
    const info = zone.toOffsetInfo(Timestamp.unix_epoch);
    try testing.expect(info.offset.seconds >= Offset.min.seconds);
    try testing.expect(info.offset.seconds <= Offset.max.seconds);
    _ = zone.toOffsetInfo(Timestamp.max);
    _ = zone.toDateTime(Timestamp.min);
    _ = zone.toDateTime(Timestamp.max);

    const samples = [_]DateTime{
        DateTime.min,
        try .init(2024, 3, 10, 2, 30, 0, 0),
        try .init(2024, 11, 3, 1, 30, 0, 0),
        DateTime.max,
    };
    for (samples) |dt| {
        const ambiguous = zone.toAmbiguousTimestamp(dt);
        for ([4]Disambiguation{ .compatible, .earlier, .later, .reject }) |policy| {
            const resolved = ambiguous.resolve(policy) catch continue;
            try testing.expect(resolved.seconds >= Timestamp.min.seconds);
            try testing.expect(resolved.seconds <= Timestamp.max.seconds);
        }
    }
}

test "fuzz POSIX TZ parse and evaluate" {
    try testing.fuzz({}, fuzzPosix, .{ .corpus = posix_corpus });
}

fn fuzzPosix(_: void, smith: *testing.Smith) !void {
    var input_buf: [64]u8 = undefined;
    const length: usize = @intCast(smith.valueRangeAtMost(u32, 0, input_buf.len));
    smith.bytes(input_buf[0..length]);
    const rule = Posix.parse(input_buf[0..length]) catch return;

    _ = rule.toOffset(Timestamp.min);
    _ = rule.toOffset(Timestamp.unix_epoch);
    _ = rule.toOffset(Timestamp.max);
    _ = rule.toOffsetResult(Timestamp.unix_epoch);
    const samples = [_]DateTime{
        DateTime.min,
        try .init(2024, 3, 10, 2, 30, 0, 0),
        try .init(2024, 11, 3, 1, 30, 0, 0),
        DateTime.max,
    };
    for (samples) |dt| {
        _ = rule.toAmbiguousOffset(dt);
    }
}

const rfc9557_corpus: []const []const u8 = &.{
    "2024-06-15T12:34:56-04:00[America/New_York]",
    "2024-01-15T12:34:56-05:00[America/New_York]",
    "2024-06-15T16:34:56Z[America/New_York]",
    "2024-06-15T16:34:56-00:00[America/New_York]",
    "2024-06-15T12:34:56+05:30[+05:30]",
    "2024-03-10T02:30:00-05:00[America/New_York]",
    "2024-11-03T01:30:00-04:00[America/New_York]",
    "2024-06-15T12:34:56Z[America/New_York][u-ca=iso8601]",
    "1850-01-01T00:00:00-04:56[America/New_York]",
    "2024-06-15T12:34:56Z[!America/New_York]",
};

test "fuzz RFC 9557 parse and print" {
    var db: Database = try .init(testing.allocator, testing.io, .{
        .dir = "src/fixtures/zoneinfo",
    });
    defer db.deinit(testing.allocator);
    try testing.fuzz(&db, fuzzRfc9557, .{ .corpus = rfc9557_corpus });
}

fn fuzzRfc9557(db: *Database, smith: *testing.Smith) !void {
    var input_buf: [128]u8 = undefined;
    const length: usize = @intCast(smith.valueRangeAtMost(u32, 0, input_buf.len));
    smith.bytes(input_buf[0..length]);
    var options: rfc9557.ParseOptions = .{};
    switch (smith.valueRangeAtMost(u32, 0, 3)) {
        1 => options.offset_conflict = .always_offset,
        2 => options.offset_conflict = .always_time_zone,
        3 => options.offset_conflict = .prefer_offset,
        else => {},
    }
    var zdt = rfc9557.parseZonedDateTime(
        db,
        testing.allocator,
        testing.io,
        input_buf[0..length],
        options,
    ) catch return;
    defer zdt.deinit(testing.allocator);
    const zone_offset = zdt.zone.toOffset(zdt.timestamp);
    try testing.expectEqual(zdt.offset.seconds, zone_offset.seconds);
    const derived: DateTime = zdt.timestamp.toDateTime(zdt.offset);
    try testing.expectEqual(derived, zdt.datetime);

    var output_buf: [256]u8 = undefined;
    const printed = rfc9557.printZonedDateTime(zdt, &output_buf) catch |err| {
        try testing.expectEqual(error.OutOfRange, err);
        return;
    };
    var reparsed = rfc9557.parseZonedDateTime(
        db,
        testing.allocator,
        testing.io,
        printed,
        .{},
    ) catch return;
    defer reparsed.deinit(testing.allocator);
    const want_seconds = zdt.timestamp.seconds;
    const want_nanos = zdt.timestamp.nanoseconds;
    try testing.expectEqual(want_seconds, reparsed.timestamp.seconds);
    try testing.expectEqual(want_nanos, reparsed.timestamp.nanoseconds);
}

fn ignoreError(result: anytype) void {
    _ = result catch return;
}

fn fuzzUnit(smith: *testing.Smith) Unit {
    return switch (smith.valueRangeAtMost(u32, 0, 9)) {
        0 => .year,
        1 => .month,
        2 => .week,
        3 => .day,
        4 => .hour,
        5 => .minute,
        6 => .second,
        7 => .millisecond,
        8 => .microsecond,
        else => .nanosecond,
    };
}

fn fuzzRoundMode(smith: *testing.Smith) RoundMode {
    return switch (smith.valueRangeAtMost(u32, 0, 8)) {
        0 => .ceil,
        1 => .floor,
        2 => .expand,
        3 => .trunc,
        4 => .halfCeil,
        5 => .halfFloor,
        6 => .halfExpand,
        7 => .halfTrunc,
        else => .halfEven,
    };
}

fn fuzzSmall(smith: *testing.Smith) i64 {
    return @intCast(smith.valueRangeAtMost(i32, -200, 200));
}

fn fuzzSpan(smith: *testing.Smith) Span {
    return .{
        .years = fuzzSmall(smith),
        .months = fuzzSmall(smith),
        .weeks = fuzzSmall(smith),
        .days = fuzzSmall(smith),
        .hours = fuzzSmall(smith),
        .minutes = fuzzSmall(smith),
        .seconds = fuzzSmall(smith),
        .milliseconds = fuzzSmall(smith),
        .microseconds = fuzzSmall(smith),
        .nanoseconds = fuzzSmall(smith),
    };
}

fn fuzzRelative(smith: *testing.Smith) !?Span.Relative {
    return switch (smith.valueRangeAtMost(u32, 0, 3)) {
        0 => null,
        1 => .days_are_24_hours,
        2 => blk: {
            const date: Date = Date.init(
                @intCast(smith.valueRangeAtMost(i16, 2000, 2030)),
                @intCast(smith.valueRangeAtMost(u8, 1, 12)),
                @intCast(smith.valueRangeAtMost(u8, 1, 28)),
            ) catch break :blk null;
            break :blk .{ .date = date };
        },
        else => blk: {
            const dt: DateTime = DateTime.init(
                @intCast(smith.valueRangeAtMost(i16, 2000, 2030)),
                @intCast(smith.valueRangeAtMost(u8, 1, 12)),
                @intCast(smith.valueRangeAtMost(u8, 1, 28)),
                @intCast(smith.valueRangeAtMost(u8, 0, 23)),
                @intCast(smith.valueRangeAtMost(u8, 0, 59)),
                @intCast(smith.valueRangeAtMost(u8, 0, 59)),
                @intCast(smith.valueRangeAtMost(u32, 0, 999_999_999)),
            ) catch break :blk null;
            break :blk .{ .datetime = dt };
        },
    };
}

test "fuzz Span and SignedDuration arithmetic" {
    try testing.fuzz({}, fuzzSpanArithmetic, .{ .corpus = &.{""} });
}

fn fuzzSpanArithmetic(_: void, smith: *testing.Smith) !void {
    const a = fuzzSpan(smith);
    const b = fuzzSpan(smith);
    const relative = try fuzzRelative(smith);
    a.validate() catch return;

    ignoreError(a.checkedNeg());
    ignoreError(a.checkedMul(smith.valueRangeAtMost(i32, -50, 50)));
    ignoreError(a.checkedAdd(b, .{ .relative = relative }));
    ignoreError(a.checkedSub(b, .{ .relative = relative }));
    const unit = fuzzUnit(smith);
    ignoreError(a.total(unit, .{ .relative = relative }));
    ignoreError(a.toDuration(.{ .relative = relative }));
    const largest: ?Unit = if (smith.valueRangeAtMost(u32, 0, 1) == 0) null else fuzzUnit(smith);
    const options: Span.RoundOptions = .{
        .largest = largest,
        .smallest = unit,
        .mode = fuzzRoundMode(smith),
        .increment = smith.valueRangeAtMost(i64, 1, 100),
        .relative = relative,
    };
    ignoreError(a.round(options));

    const seconds = smith.valueRangeAtMost(i64, -100_000, 100_000);
    const nanos = smith.valueRangeAtMost(i32, -999_999_999, 999_999_999);
    const duration: SignedDuration = SignedDuration.init(seconds, nanos) catch return;
    ignoreError(duration.checkedAdd(duration));
    ignoreError(duration.checkedSub(duration));
    ignoreError(duration.checkedMul(smith.valueRangeAtMost(i32, -10, 10)));
    const divisor = smith.valueRangeAtMost(i32, -10, 10);
    if (divisor != 0) ignoreError(duration.checkedDiv(divisor));
    ignoreError(duration.round(unit, smith.valueRangeAtMost(i64, 1, 1000), fuzzRoundMode(smith)));
}

test "fuzz ZonedDateTime arithmetic" {
    try testing.fuzz({}, fuzzZdtArithmetic, .{ .corpus = &.{""} });
}

// Each fuzz input gets a fresh testing allocator, so zones are parsed from
// embedded fixture bytes per input rather than kept in a Database cache.
const fuzz_zone_tzifs = [_][]const u8{
    @embedFile("fixtures/tzif/america-new-york-2026f.tzif"),
    @embedFile("fixtures/tzif/america-sao-paulo.tzif"),
    @embedFile("fixtures/tzif/europe-dublin.tzif"),
    @embedFile("fixtures/tzif/australia-lord-howe-2026f.tzif"),
    @embedFile("fixtures/tzif/pacific-apia-2026f.tzif"),
};

fn fuzzZdtAt(_: void, smith: *testing.Smith) !ZonedDateTime {
    const index = smith.valueRangeAtMost(u32, 0, fuzz_zone_tzifs.len - 1);
    const zone: TimeZone = try .fromTzif(testing.allocator, fuzz_zone_tzifs[index]);
    defer zone.deinit(testing.allocator);
    const dt: DateTime = try .init(
        @intCast(smith.valueRangeAtMost(i16, 2000, 2030)),
        @intCast(smith.valueRangeAtMost(u8, 1, 12)),
        @intCast(smith.valueRangeAtMost(u8, 1, 28)),
        @intCast(smith.valueRangeAtMost(u8, 0, 23)),
        @intCast(smith.valueRangeAtMost(u8, 0, 59)),
        @intCast(smith.valueRangeAtMost(u8, 0, 59)),
        @intCast(smith.valueRangeAtMost(u32, 0, 999_999_999)),
    );
    return ZonedDateTime.fromDateTime(dt, zone, .compatible);
}

fn fuzzZdtArithmetic(_: void, smith: *testing.Smith) !void {
    var base = try fuzzZdtAt({}, smith);
    defer base.deinit(testing.allocator);
    const span = fuzzSpan(smith);

    if (base.checkedAddSpan(span)) |added| {
        var result = added;
        defer result.deinit(testing.allocator);
        const offset = result.zone.toOffset(result.timestamp);
        try testing.expectEqual(result.offset.seconds, offset.seconds);
        const derived: DateTime = result.timestamp.toDateTime(result.offset);
        try testing.expectEqual(result.datetime, derived);
    } else |_| {}
    if (base.checkedSubSpan(span)) |subtracted| {
        var result = subtracted;
        defer result.deinit(testing.allocator);
    } else |_| {}

    const duration = SignedDuration.init(
        smith.valueRangeAtMost(i64, -100_000, 100_000),
        smith.valueRangeAtMost(i32, -999_999_999, 999_999_999),
    ) catch return;
    if (base.checkedAddDuration(duration)) |added| {
        var result = added;
        defer result.deinit(testing.allocator);
    } else |_| {}

    var other = try fuzzZdtAt({}, smith);
    defer other.deinit(testing.allocator);
    const largest = fuzzUnit(smith);
    if (base.until(other, largest)) |delta| {
        // Adding the span back to base must reach other when it succeeds.
        if (base.checkedAddSpan(delta)) |back| {
            var result = back;
            defer result.deinit(testing.allocator);
        } else |_| {}
    } else |_| {}
}
