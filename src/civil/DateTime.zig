//! A civil date and time in the proleptic Gregorian calendar.

const std = @import("std");
const math = std.math;
const testing = std.testing;
const std_time = std.time;

const SignedDuration = @import("../SignedDuration.zig");
const Span = @import("../Span.zig");
const Unit = @import("../unit.zig").Unit;
const Date = @import("Date.zig");
const Time = @import("Time.zig");
const Weekday = @import("weekday.zig").Weekday;

const DateTime = @This();

date: Date,
time: Time,

pub const min: DateTime = .{ .date = Date.min, .time = Time.min };
pub const max: DateTime = .{ .date = Date.max, .time = Time.max };

/// Validate and build a civil date and time.
pub fn init(
    year: i16,
    month: u8,
    day: u8,
    hour: u8,
    minute: u8,
    second: u8,
    nanosecond: u32,
) !DateTime {
    return .{
        .date = try .init(year, month, day),
        .time = try .init(hour, minute, second, nanosecond),
    };
}

/// Build a datetime from already validated parts.
pub fn fromParts(date: Date, time: Time) DateTime {
    return .{ .date = date, .time = time };
}

/// Compares two civil datetimes chronologically.
pub fn order(self: DateTime, other: DateTime) math.Order {
    const by_date = self.date.order(other.date);
    if (by_date != .eq) return by_date;
    return self.time.order(other.time);
}

/// Returns true when two civil datetimes are equal.
pub fn eql(self: DateTime, other: DateTime) bool {
    return self.date.eql(other.date) and self.time.eql(other.time);
}

/// Civil nanoseconds since the Unix epoch (1970-01-01T00:00:00).
pub fn toUnixEpochNanoseconds(self: DateTime) i128 {
    return @as(i128, self.date.toUnixEpochDay()) * std_time.ns_per_day +
        self.time.toNanosecondOfDay();
}

/// The weekday of this date.
pub fn weekday(self: DateTime) Weekday {
    return self.date.weekday();
}

/// Midnight at the start of this date.
pub fn startOfDay(self: DateTime) DateTime {
    return .{ .date = self.date, .time = Time.min };
}

/// The last nanosecond of this date.
pub fn endOfDay(self: DateTime) DateTime {
    return .{ .date = self.date, .time = Time.max };
}

/// Add civil days, keeping the time of day.
pub fn checkedAddDays(self: DateTime, days: i32) !DateTime {
    return .{ .date = try self.date.checkedAddDays(days), .time = self.time };
}

/// Subtract civil days, keeping the time of day.
pub fn checkedSubDays(self: DateTime, days: i32) !DateTime {
    return .{ .date = try self.date.checkedSubDays(days), .time = self.time };
}

/// Add a span. Calendar units apply to the date with clamping; time units
/// add to the clock and carry whole days into the date.
pub fn checkedAdd(self: DateTime, span: Span) !DateTime {
    try span.validate();
    if (span.isZero()) return self;
    const calendar_part = span.onlyCalendar();
    const time_part = span.onlyTime();
    if (time_part.isZero()) {
        const date = try self.date.checkedAdd(calendar_part);
        return .{ .date = date, .time = self.time };
    }
    const sum: i128 = @as(i128, self.time.toNanosecondOfDay()) + time_part.timeNanoseconds();
    const leftover_days = @divFloor(sum, std_time.ns_per_day);
    const time = timeFromTod(@mod(sum, std_time.ns_per_day));
    var date = self.date;
    if (!calendar_part.isZero()) date = try date.checkedAdd(calendar_part);
    date = try date.addDaysI128(leftover_days);
    return .{ .date = date, .time = time };
}

pub fn checkedSub(self: DateTime, span: Span) !DateTime {
    const negated = try span.checkedNeg();
    return self.checkedAdd(negated);
}

pub fn checkedAddDuration(self: DateTime, duration: SignedDuration) !DateTime {
    const sum: i128 = @as(i128, self.time.toNanosecondOfDay()) + duration.asNanoseconds();
    const leftover_days = @divFloor(sum, std_time.ns_per_day);
    const time = timeFromTod(@mod(sum, std_time.ns_per_day));
    const date = try self.date.addDaysI128(leftover_days);
    return .{ .date = date, .time = time };
}

pub fn checkedSubDuration(self: DateTime, duration: SignedDuration) !DateTime {
    const negated = try duration.checkedNeg();
    return self.checkedAddDuration(negated);
}

/// Difference from this datetime to `other`, balanced from `largest` down.
pub fn until(self: DateTime, other: DateTime, largest: Unit) !Span {
    const self_ns = self.toUnixEpochNanoseconds();
    const other_ns = other.toUnixEpochNanoseconds();
    const sign: i8 = math.sign(other_ns - self_ns);
    if (sign == 0) return .{};
    if (@backingInt(largest) <= @backingInt(Unit.day)) {
        return Span.fromInvariantNs(largest, other_ns - self_ns);
    }
    var tdiff: i128 = @as(i128, other.time.toNanosecondOfDay()) -
        @as(i128, self.time.toNanosecondOfDay());
    var date2 = other.date;
    if (tdiff != 0 and math.sign(tdiff) != sign) {
        if (sign > 0) {
            date2 = try date2.yesterday();
            tdiff += std_time.ns_per_day;
        } else {
            date2 = try date2.tomorrow();
            tdiff -= std_time.ns_per_day;
        }
    }
    const date_span = try self.date.untilSpan(date2, largest);
    var result: Span = try .fromInvariantNs(.hour, tdiff);
    result.years = date_span.years;
    result.months = date_span.months;
    result.weeks = date_span.weeks;
    result.days = date_span.days;
    return result;
}

pub fn since(self: DateTime, other: DateTime, largest: Unit) !Span {
    return other.until(self, largest);
}

fn timeFromTod(tod: i128) Time {
    const secs: u32 = @intCast(@divFloor(tod, std_time.ns_per_s));
    const nanos: u32 = @intCast(@mod(tod, std_time.ns_per_s));
    return .fromSecondOfDay(secs, nanos);
}

test "init validates date and time" {
    const dt: DateTime = try .init(2024, 2, 29, 12, 30, 5, 6);
    try testing.expectEqual(Date{ .year = 2024, .month = 2, .day = 29 }, dt.date);
    try testing.expectEqual(
        Time{ .hour = 12, .minute = 30, .second = 5, .nanosecond = 6 },
        dt.time,
    );
    try testing.expectError(error.InvalidDay, DateTime.init(2023, 2, 29, 0, 0, 0, 0));
    try testing.expectError(error.InvalidHour, DateTime.init(2024, 1, 1, 24, 0, 0, 0));
}

test "weekday and day boundaries" {
    const dt: DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
    try testing.expectEqual(Weekday.sunday, dt.weekday());
    try testing.expectEqual(DateTime{ .date = dt.date, .time = Time.min }, dt.startOfDay());
    try testing.expectEqual(DateTime{ .date = dt.date, .time = Time.max }, dt.endOfDay());
}

test "day arithmetic keeps time and checks bounds" {
    const dt: DateTime = try .init(2024, 2, 28, 23, 59, 59, 999_999_999);
    const next = try dt.checkedAddDays(1);
    try testing.expectEqual(Date{ .year = 2024, .month = 2, .day = 29 }, next.date);
    try testing.expectEqual(dt.time, next.time);
    try testing.expectEqual(dt, try next.checkedSubDays(1));
    try testing.expectError(error.OutOfRange, DateTime.max.checkedAddDays(1));
    try testing.expectError(error.OutOfRange, DateTime.min.checkedSubDays(1));
}
