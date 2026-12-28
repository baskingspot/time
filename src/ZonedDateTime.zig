//! An instant together with the time zone and offset that give it civil time.

const std = @import("std");

const Date = @import("civil/Date.zig");
const DateTime = @import("civil/DateTime.zig");
const Time = @import("civil/Time.zig");
const Weekday = @import("civil/weekday.zig").Weekday;
const Offset = @import("Offset.zig");
const Timestamp = @import("Timestamp.zig");
const Ambiguous = @import("tz/ambiguous.zig");
const Disambiguation = Ambiguous.Disambiguation;
const TimeZone = @import("tz/TimeZone.zig");

const ZonedDateTime = @This();

/// The instant.
timestamp: Timestamp,
/// The offset in effect at `timestamp` in `zone`.
offset: Offset,
/// The civil time at `timestamp` in `zone`.
datetime: DateTime,
/// The owned time zone handle. Use `clone()` and `deinit()` to copy and
/// release a value.
zone: TimeZone,

pub const Error = error{ AmbiguousGap, AmbiguousFold, OutOfRange, OutOfMemory };

pub const DayError = error{ AmbiguousGap, AmbiguousFold, OutOfRange };

/// Builds a zoned datetime from an instant. Clones `zone`.
pub fn init(timestamp: Timestamp, zone: TimeZone) ZonedDateTime {
    const offset = zone.toOffset(timestamp);
    return .{
        .timestamp = timestamp,
        .offset = offset,
        .datetime = timestamp.toDateTime(offset),
        .zone = zone.clone(),
    };
}

/// Builds a zoned datetime from a civil datetime in `zone`. Clones `zone`.
pub fn fromDateTime(
    dt: DateTime,
    zone: TimeZone,
    disambiguation: Disambiguation,
) error{ AmbiguousGap, AmbiguousFold, OutOfRange }!ZonedDateTime {
    const amb = zone.toAmbiguousTimestamp(dt);
    const ts = try amb.resolve(disambiguation);
    return init(ts, zone);
}

/// Adds an owner to the time zone handle.
pub fn clone(self: ZonedDateTime) ZonedDateTime {
    return .{
        .timestamp = self.timestamp,
        .offset = self.offset,
        .datetime = self.datetime,
        .zone = self.zone.clone(),
    };
}

/// Releases the owned time zone handle.
pub fn deinit(self: ZonedDateTime) void {
    self.zone.deinit();
}

/// Returns the civil date.
pub fn date(self: ZonedDateTime) Date {
    return self.datetime.date;
}

/// Returns the civil time of day.
pub fn time(self: ZonedDateTime) Time {
    return self.datetime.time;
}

/// Returns the weekday of the civil date.
pub fn weekday(self: ZonedDateTime) Weekday {
    return self.datetime.weekday();
}

/// Returns the time zone handle. The handle is borrowed; clone it to keep it.
pub fn timeZone(self: ZonedDateTime) TimeZone {
    return self.zone;
}

/// Returns the same instant viewed in another time zone. Clones `zone`.
pub fn withTimeZone(self: ZonedDateTime, zone: TimeZone) ZonedDateTime {
    return init(self.timestamp, zone);
}

/// Compares two zoned datetimes by instant.
pub fn eql(self: ZonedDateTime, other: ZonedDateTime) bool {
    return self.timestamp.eql(other.timestamp);
}

/// Orders two zoned datetimes by instant.
pub fn order(self: ZonedDateTime, other: ZonedDateTime) std.math.Order {
    return self.timestamp.order(other.timestamp);
}

/// Returns midnight at the start of this civil date in this zone.
pub fn startOfDay(self: ZonedDateTime) DayError!ZonedDateTime {
    const dt: DateTime = .fromParts(self.datetime.date, Time.min);
    const ts = try self.zone.toTimestamp(dt, .compatible);
    return init(ts, self.zone);
}

/// Returns the same civil time on the next civil date, resolved with
/// compatible disambiguation.
pub fn tomorrow(self: ZonedDateTime) DayError!ZonedDateTime {
    const next_date = self.datetime.date.tomorrow() catch {
        @branchHint(.cold);
        return error.OutOfRange;
    };
    return self.atResolved(DateTime.fromParts(next_date, self.datetime.time));
}

/// Returns the same civil time on the previous civil date, resolved with
/// compatible disambiguation.
pub fn yesterday(self: ZonedDateTime) DayError!ZonedDateTime {
    const prev_date = self.datetime.date.yesterday() catch {
        @branchHint(.cold);
        return error.OutOfRange;
    };
    return self.atResolved(DateTime.fromParts(prev_date, self.datetime.time));
}

/// Returns the same civil time on the first day of this civil month.
pub fn firstOfMonth(self: ZonedDateTime) DayError!ZonedDateTime {
    const first = self.datetime.date.firstOfMonth();
    return self.atResolved(DateTime.fromParts(first, self.datetime.time));
}

/// Returns the same civil time on the last day of this civil month.
pub fn lastOfMonth(self: ZonedDateTime) DayError!ZonedDateTime {
    const last = self.datetime.date.lastOfMonth();
    return self.atResolved(DateTime.fromParts(last, self.datetime.time));
}

fn atResolved(self: ZonedDateTime, dt: DateTime) DayError!ZonedDateTime {
    const ts = try self.zone.toTimestamp(dt, .compatible);
    return init(ts, self.zone);
}

/// Returns the last instant of this civil date in this zone.
pub fn endOfDay(self: ZonedDateTime) DayError!ZonedDateTime {
    const dt: DateTime = .fromParts(self.datetime.date, Time.max);
    const amb = self.zone.toAmbiguousTimestamp(dt);
    const chosen: Offset = switch (amb.offset) {
        .unambiguous => |value| value,
        .gap => |value| value.after,
        .fold => |value| value.after,
    };
    const ts = Timestamp.fromDateTime(dt, chosen) catch return error.OutOfRange;
    return init(ts, self.zone);
}

test "init and accessors" {
    const testing = std.testing;
    const bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();

    const ts: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 7, 1, 12, 0, 0, 0),
        try Offset.init(-4 * 3600),
    );
    const zdt: ZonedDateTime = .init(ts, zone);
    defer zdt.deinit();
    try testing.expectEqual(ts, zdt.timestamp);
    try testing.expectEqual(@as(i32, -4 * 3600), zdt.offset.seconds);
    try testing.expectEqual(@as(i16, 2024), zdt.date().year);
    try testing.expectEqual(@as(u8, 12), zdt.time().hour);
    try testing.expectEqual(Weekday.monday, zdt.weekday());

    const zdt_clone = zdt.clone();
    defer zdt_clone.deinit();
    try testing.expectEqual(zdt.datetime, zdt_clone.datetime);
    try testing.expectEqual(zdt.offset, zdt_clone.offset);
}

test "fromDateTime resolves gaps and folds" {
    const testing = std.testing;
    const bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();

    const gap_dt: DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
    const compatible: ZonedDateTime = try .fromDateTime(gap_dt, zone, .compatible);
    defer compatible.deinit();
    try testing.expectEqual(@as(i64, 1710055800), compatible.timestamp.seconds);
    try testing.expectEqual(@as(u8, 3), compatible.time().hour);
    try testing.expectEqual(@as(u8, 30), compatible.time().minute);
    try testing.expectEqual(@as(i32, -14400), compatible.offset.seconds);

    const earlier: ZonedDateTime = try .fromDateTime(gap_dt, zone, .earlier);
    defer earlier.deinit();
    try testing.expectEqual(@as(i64, 1710052200), earlier.timestamp.seconds);
    try testing.expectEqual(@as(u8, 1), earlier.time().hour);
    try testing.expectEqual(@as(u8, 30), earlier.time().minute);

    try testing.expectError(
        error.AmbiguousGap,
        ZonedDateTime.fromDateTime(gap_dt, zone, .reject),
    );

    const fold_dt: DateTime = try .init(2024, 11, 3, 1, 30, 0, 0);
    const earlier_fold: ZonedDateTime = try .fromDateTime(fold_dt, zone, .earlier);
    defer earlier_fold.deinit();
    try testing.expectEqual(@as(i64, 1730611800), earlier_fold.timestamp.seconds);
    const later_fold: ZonedDateTime = try .fromDateTime(fold_dt, zone, .later);
    defer later_fold.deinit();
    try testing.expectEqual(@as(i64, 1730615400), later_fold.timestamp.seconds);
    try testing.expectError(
        error.AmbiguousFold,
        ZonedDateTime.fromDateTime(fold_dt, zone, .reject),
    );
}

test "start and end of day across an ambiguous midnight" {
    const testing = std.testing;
    // Pacific/Apia skipped 2011-12-30 entirely.
    const bytes = @embedFile("fixtures/tzif/pacific-apia-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();
    const dst_dt: DateTime = try .init(2011, 12, 29, 12, 0, 0, 0);
    const zdt: ZonedDateTime = try .fromDateTime(dst_dt, zone, .compatible);
    defer zdt.deinit();
    const start = try zdt.startOfDay();
    defer start.deinit();
    try testing.expectEqual(@as(u8, 29), start.date().day);
    try testing.expectEqual(@as(u8, 0), start.time().hour);
    const end = try zdt.endOfDay();
    defer end.deinit();
    try testing.expectEqual(@as(u8, 29), end.date().day);
    try testing.expectEqual(@as(u8, 23), end.time().hour);
    try testing.expectEqual(@as(u8, 59), end.time().minute);
    try testing.expectEqual(@as(u8, 59), end.time().second);
    try testing.expectEqual(@as(u32, 999_999_999), end.time().nanosecond);
}

test "day steps keep wall time across DST" {
    const testing = std.testing;
    const bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();
    // 2024-03-09 is 24h before 2024-03-10 in NY, but the wall clock is the
    // same time on each date.
    const dt: DateTime = try .init(2024, 3, 10, 12, 0, 0, 0);
    const zdt: ZonedDateTime = try .fromDateTime(dt, zone, .compatible);
    defer zdt.deinit();
    const next = try zdt.tomorrow();
    defer next.deinit();
    try testing.expectEqual(@as(u8, 11), next.date().day);
    try testing.expectEqual(@as(u8, 12), next.time().hour);
    const prev = try zdt.yesterday();
    defer prev.deinit();
    try testing.expectEqual(@as(u8, 9), prev.date().day);
    try testing.expectEqual(@as(u8, 12), prev.time().hour);
    // The civil day from 2024-03-10 00:00 to 2024-03-11 00:00 is 23 hours.
    const day_start = try zdt.startOfDay();
    defer day_start.deinit();
    const next_midnight = try zone.toTimestamp(
        try DateTime.init(2024, 3, 11, 0, 0, 0, 0),
        .compatible,
    );
    try testing.expectEqual(
        @as(i64, 82_800),
        next_midnight.seconds - day_start.timestamp.seconds,
    );
    const first = try zdt.firstOfMonth();
    defer first.deinit();
    try testing.expectEqual(@as(u8, 1), first.date().day);
    const last = try zdt.lastOfMonth();
    defer last.deinit();
    try testing.expectEqual(@as(u8, 31), last.date().day);
}

test "withTimeZone keeps the instant" {
    const testing = std.testing;
    const ny_bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const tokyo_bytes = @embedFile("fixtures/tzif/asia-tokyo.tzif");
    const ny: TimeZone = try .fromTzif(testing.allocator, ny_bytes);
    defer ny.deinit();
    const tokyo: TimeZone = try .fromTzif(testing.allocator, tokyo_bytes);
    defer tokyo.deinit();
    const ts: Timestamp = try .fromSeconds(1_719_792_000);
    const in_ny: ZonedDateTime = .init(ts, ny);
    defer in_ny.deinit();
    const in_tokyo = in_ny.withTimeZone(tokyo);
    defer in_tokyo.deinit();
    try testing.expectEqual(ts, in_tokyo.timestamp);
    try testing.expectEqual(@as(i32, 32400), in_tokyo.offset.seconds);
    try testing.expectEqual(@as(i16, 2024), in_tokyo.date().year);
}
