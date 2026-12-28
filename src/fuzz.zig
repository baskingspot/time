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

const DateTime = @import("civil/DateTime.zig");
const rfc3339 = @import("fmt/rfc3339.zig");
const rfc9557 = @import("fmt/rfc9557.zig");
const Offset = @import("Offset.zig");
const Timestamp = @import("Timestamp.zig");
const Disambiguation = @import("tz/ambiguous.zig").Disambiguation;
const Database = @import("tz/Database.zig");
const Posix = @import("tz/Posix.zig");
const TimeZone = @import("tz/TimeZone.zig");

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
    defer zone.deinit();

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
    defer db.deinit();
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
    var zdt = rfc9557.parseZonedDateTime(db, input_buf[0..length], options) catch return;
    defer zdt.deinit();
    const zone_offset = zdt.zone.toOffset(zdt.timestamp);
    try testing.expectEqual(zdt.offset.seconds, zone_offset.seconds);
    const derived: DateTime = zdt.timestamp.toDateTime(zdt.offset);
    try testing.expectEqual(derived, zdt.datetime);

    var output_buf: [256]u8 = undefined;
    const printed = rfc9557.printZonedDateTime(zdt, &output_buf) catch |err| {
        try testing.expectEqual(error.OutOfRange, err);
        return;
    };
    var reparsed = rfc9557.parseZonedDateTime(db, printed, .{}) catch return;
    defer reparsed.deinit();
    const want_seconds = zdt.timestamp.seconds;
    const want_nanos = zdt.timestamp.nanoseconds;
    try testing.expectEqual(want_seconds, reparsed.timestamp.seconds);
    try testing.expectEqual(want_nanos, reparsed.timestamp.nanoseconds);
}
