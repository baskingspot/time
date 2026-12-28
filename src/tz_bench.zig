//! Time zone and instant conversion benchmarks: UTC and TZif conversions,
//! TZif offset lookup, POSIX rule offset lookup, and the gap/fold resolution
//! path.

const std = @import("std");

const testingx = @import("testingx");
const time = @import("time");
const DateTime = time.civil.DateTime;
const Offset = time.Offset;
const Span = time.Span;
const Timestamp = time.Timestamp;
const TimeZone = time.tz.TimeZone;
const ZonedDateTime = time.ZonedDateTime;

const count = 64;

const new_york_tzif = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");

fn makeStamps() [count]Timestamp {
    var stamps: [count]Timestamp = undefined;
    for (&stamps, 0..) |*stamp, index| {
        const i: i64 = @intCast(index);
        stamp.* = .{
            .seconds = 1_700_000_000 + i * 5_371_007 - 2_200_000_000,
            .nanoseconds = @intCast((@as(u64, index) * 987_654_321) % 1_000_000_000),
        };
    }
    return stamps;
}

fn makeAmbiguousDatetimes() [8]DateTime {
    return .{
        DateTime.init(2024, 3, 10, 2, 30, 0, 0) catch unreachable,
        DateTime.init(2024, 3, 10, 2, 0, 0, 0) catch unreachable,
        DateTime.init(2024, 11, 3, 1, 30, 0, 0) catch unreachable,
        DateTime.init(2024, 11, 3, 1, 0, 0, 0) catch unreachable,
        DateTime.init(2024, 7, 4, 12, 0, 0, 0) catch unreachable,
        DateTime.init(2024, 1, 15, 8, 0, 0, 0) catch unreachable,
        DateTime.init(2020, 3, 8, 2, 30, 0, 0) catch unreachable,
        DateTime.init(2020, 11, 1, 1, 30, 0, 0) catch unreachable,
    };
}

pub fn benchmarkTimestampToDateTimeUtc(b: *testingx.B) !void {
    const stamps = makeStamps();
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const stamp = b.blackBox(&stamps[@intCast(i & (count - 1))]);
        const dt = stamp.toDateTime(Offset.utc);
        sink +%= @as(i64, dt.date.year) + dt.time.hour + dt.time.nanosecond;
    }
}

pub fn benchmarkTimestampToDateTimeNewYork(b: *testingx.B) !void {
    const zone: TimeZone = try .fromTzif(std.heap.page_allocator, new_york_tzif);
    defer zone.deinit();
    const stamps = makeStamps();
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const stamp = b.blackBox(&stamps[@intCast(i & (count - 1))]);
        const dt = zone.toDateTime(stamp.*);
        sink +%= @as(i64, dt.date.year) + dt.time.hour + dt.time.nanosecond;
    }
}

pub fn benchmarkTzifOffsetLookup(b: *testingx.B) !void {
    const zone: TimeZone = try .fromTzif(std.heap.page_allocator, new_york_tzif);
    defer zone.deinit();
    const stamps = makeStamps();
    var sink: i32 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const stamp = b.blackBox(&stamps[@intCast(i & (count - 1))]);
        sink +%= zone.toOffset(stamp.*).seconds;
    }
}

pub fn benchmarkPosixOffsetLookup(b: *testingx.B) !void {
    const zone: TimeZone = try .fromPosix(
        std.heap.page_allocator,
        "EST5EDT,M3.2.0,M11.1.0",
    );
    defer zone.deinit();
    const stamps = makeStamps();
    var sink: i32 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const stamp = b.blackBox(&stamps[@intCast(i & (count - 1))]);
        const info = zone.toOffsetInfo(stamp.*);
        sink +%= info.offset.seconds;
    }
}

pub fn benchmarkCivilToInstantGapFold(b: *testingx.B) !void {
    const zone: TimeZone = try .fromTzif(std.heap.page_allocator, new_york_tzif);
    defer zone.deinit();
    const datetimes = makeAmbiguousDatetimes();
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const dt = b.blackBox(&datetimes[i & (datetimes.len - 1)]);
        const ts = try zone.toTimestamp(dt.*, .compatible);
        sink +%= ts.seconds +% ts.nanoseconds;
    }
}

pub fn benchmarkZonedDateTimeAddSpanDst(b: *testingx.B) !void {
    const zone: TimeZone = try .fromTzif(std.heap.page_allocator, new_york_tzif);
    defer zone.deinit();
    const start: DateTime = try .init(2024, 3, 9, 2, 30, 0, 0);
    const base: ZonedDateTime = try .fromDateTime(start, zone, .compatible);
    defer base.deinit();
    const spans = [_]Span{ .{ .days = 1 }, .{ .hours = 24 } };
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const span = spans[i & 1];
        const result = try base.checkedAddSpan(span);
        defer result.deinit();
        sink +%= result.timestamp.seconds +% result.offset.seconds;
        sink +%= result.datetime.time.hour;
    }
}

pub fn benchmarkZonedDateTimeUntilFold(b: *testingx.B) !void {
    const zone: TimeZone = try .fromTzif(std.heap.page_allocator, new_york_tzif);
    defer zone.deinit();
    const start: DateTime = try .init(2024, 11, 2, 1, 30, 0, 0);
    const first: ZonedDateTime = try .fromDateTime(start, zone, .compatible);
    defer first.deinit();
    // 2024-11-03T01:30:00-05:00, the second occurrence in the fold.
    const later_ts: Timestamp = try .init(1_730_615_400, 0);
    const second: ZonedDateTime = .init(later_ts, zone);
    defer second.deinit();
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const span = try first.until(second, .day);
        sink +%= span.days * 100 + span.hours;
    }
}
