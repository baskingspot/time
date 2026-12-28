//! Tests for the guide's examples.

const std = @import("std");
const testing = std.testing;

const time = @import("time");

test "civil values" {
    const date: time.civil.Date = try .init(2024, 2, 29);
    try testing.expectEqual(time.civil.Weekday.thursday, date.weekday());
    const next = try date.tomorrow();
    try testing.expectEqual(time.civil.Weekday.friday, next.weekday());
    const week: time.civil.IsoWeekDate = date.toIsoWeekDate();
    try testing.expectEqual(@as(u8, 9), week.week);
}

test "instants and offsets" {
    const dt: time.civil.DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
    const offset: time.Offset = try .init(-5 * 3600);
    const ts: time.Timestamp = try .fromDateTime(dt, offset);
    try testing.expectEqual(@as(i64, 1_710_055_800), ts.seconds);
    try testing.expectEqual(dt, ts.toDateTime(offset));
}

test "durations and spans" {
    const jan: time.civil.Date = try .init(2024, 1, 1);
    const month: time.Span = .{ .months = 1 };
    const days = try month.total(.day, .{ .relative = .{ .date = jan } });
    try testing.expectEqual(@as(f64, 31.0), days);

    const wait: time.Span = .{ .hours = 5, .minutes = 30 };
    const rounded = try wait.round(.{ .smallest = .hour, .mode = .halfExpand });
    try testing.expectEqual(@as(i64, 6), rounded.hours);
}

test "time zones, zones, and RFC 9557" {
    const gpa = testing.allocator;
    const io = testing.io;
    var db: time.tz.Database = try .init(gpa, io, .{ .dir = "src/fixtures/zoneinfo" });
    defer db.deinit(gpa);
    const zone = try db.get(gpa, io, "America/New_York");
    defer zone.deinit(gpa);

    const gap_dt: time.civil.DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
    const amb = zone.toAmbiguousTimestamp(gap_dt);
    try testing.expectEqual(@as(i64, 1_710_055_800), (try amb.resolve(.compatible)).seconds);
    try testing.expectError(error.AmbiguousGap, amb.resolve(.reject));

    const start: time.ZonedDateTime = try .fromDateTime(
        try time.civil.DateTime.init(2024, 3, 9, 12, 0, 0, 0),
        zone,
        .compatible,
    );
    defer start.deinit(gpa);
    const next = try start.checkedAddSpan(.{ .days = 1 });
    defer next.deinit(gpa);
    try testing.expectEqual(@as(i32, -4 * 3600), next.offset.seconds);
    try testing.expectEqual(@as(i64, 23 * 3600), start.durationUntil(next).seconds);
    const day = try start.until(next, .day);
    try testing.expectEqual(@as(i64, 1), day.days);

    var zdt = try time.fmt.rfc9557.parseZonedDateTime(
        &db,
        gpa,
        io,
        "2024-06-15T12:34:56.123-04:00[America/New_York]",
        .{},
    );
    defer zdt.deinit(gpa);
    var buf: [64]u8 = undefined;
    const text = try time.fmt.rfc9557.printZonedDateTime(zdt, &buf);
    try testing.expectEqualStrings(
        "2024-06-15T12:34:56.123-04:00[America/New_York]",
        text,
    );
}

test "RFC 3339" {
    const ts = try time.fmt.rfc3339.parseTimestamp("2024-06-15T12:34:56.1234Z");
    var buf: [32]u8 = undefined;
    const text = try time.fmt.rfc3339.formatTimestamp(ts, &buf);
    try testing.expectEqualStrings("2024-06-15T12:34:56.1234Z", text);
}
