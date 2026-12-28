//! A civil date and time in the proleptic Gregorian calendar.

const std = @import("std");
const testing = std.testing;

const SignedDuration = @import("../SignedDuration.zig");
const Span = @import("../Span.zig");
const Unit = @import("../unit.zig").Unit;
const calendar = @import("calendar.zig");
const Date = @import("Date.zig");
const Time = @import("Time.zig");
const Weekday = @import("weekday.zig").Weekday;

const DateTime = @This();

pub const Error = Date.Error || Time.Error;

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
) Error!DateTime {
    return .{
        .date = try .init(year, month, day),
        .time = try .init(hour, minute, second, nanosecond),
    };
}

/// Build a datetime from already validated parts.
pub fn fromParts(date: Date, time: Time) DateTime {
    return .{ .date = date, .time = time };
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
pub fn checkedAddDays(self: DateTime, days: i32) error{OutOfRange}!DateTime {
    return .{ .date = try self.date.checkedAddDays(days), .time = self.time };
}

/// Subtract civil days, keeping the time of day.
pub fn checkedSubDays(self: DateTime, days: i32) error{OutOfRange}!DateTime {
    return .{ .date = try self.date.checkedSubDays(days), .time = self.time };
}

/// Add a span. Calendar units apply to the date with clamping; time units
/// add to the clock and carry whole days into the date.
pub fn checkedAdd(self: DateTime, span: Span) error{ OutOfRange, InvalidSpan }!DateTime {
    try span.validate();
    if (span.isZero()) return self;
    const calendar_part = span.onlyCalendar();
    const time_part = span.onlyTime();
    if (time_part.isZero()) {
        const date = try self.date.checkedAdd(calendar_part);
        return .{ .date = date, .time = self.time };
    }
    const sum = timeNsOfDay(self.time) + timeNsOfSpan(time_part);
    const leftover_days = @divFloor(sum, ns_per_day);
    const time = timeFromTod(@mod(sum, ns_per_day));
    var date = self.date;
    if (!calendar_part.isZero()) date = try date.checkedAdd(calendar_part);
    date = try addDaysI128(date, leftover_days);
    return .{ .date = date, .time = time };
}

pub fn checkedSub(self: DateTime, span: Span) error{ OutOfRange, InvalidSpan }!DateTime {
    const negated = try span.checkedNeg();
    return self.checkedAdd(negated);
}

pub fn checkedAddDuration(self: DateTime, duration: SignedDuration) error{OutOfRange}!DateTime {
    const sum = timeNsOfDay(self.time) + duration.asNanoseconds();
    const leftover_days = @divFloor(sum, ns_per_day);
    const time = timeFromTod(@mod(sum, ns_per_day));
    const date = try addDaysI128(self.date, leftover_days);
    return .{ .date = date, .time = time };
}

pub fn checkedSubDuration(self: DateTime, duration: SignedDuration) error{OutOfRange}!DateTime {
    const negated = duration.checkedNeg() catch return error.OutOfRange;
    return self.checkedAddDuration(negated);
}

/// Difference from this datetime to `other`, balanced from `largest` down.
pub fn until(self: DateTime, other: DateTime, largest: Unit) error{ InvalidUnit, OutOfRange }!Span {
    const self_ns = civilNs(self);
    const other_ns = civilNs(other);
    const sign = signOf128(other_ns - self_ns);
    if (sign == 0) return .{};
    if (@backingInt(largest) <= @backingInt(Unit.day)) {
        return Feb.fromInvariant(largest, other_ns - self_ns);
    }
    var tdiff = timeNsOfDay(other.time) - timeNsOfDay(self.time);
    var date2 = other.date;
    if (tdiff != 0 and signOf128(tdiff) != sign) {
        if (sign > 0) {
            date2 = date2.yesterday() catch return error.OutOfRange;
            tdiff += ns_per_day;
        } else {
            date2 = date2.tomorrow() catch return error.OutOfRange;
            tdiff -= ns_per_day;
        }
    }
    const date_span = self.date.untilSpan(date2, largest) catch |err| switch (err) {
        error.InvalidUnit => return error.InvalidUnit,
        error.OutOfRange => return error.OutOfRange,
    };
    var result = Feb.fromInvariant(.hour, tdiff) catch return error.OutOfRange;
    result.years = date_span.years;
    result.months = date_span.months;
    result.weeks = date_span.weeks;
    result.days = date_span.days;
    return result;
}

pub fn since(self: DateTime, other: DateTime, largest: Unit) error{ InvalidUnit, OutOfRange }!Span {
    return other.until(self, largest);
}

const Feb = struct {
    fn fromInvariant(unit: Unit, ns: i128) error{ InvalidUnit, OutOfRange }!Span {
        return Span.fromInvariantNs(unit, ns) catch |err| switch (err) {
            error.OutOfRange => return error.OutOfRange,
            else => return error.InvalidUnit,
        };
    }
};

const ns_per_second: i128 = 1_000_000_000;
const ns_per_day: i128 = 86_400 * ns_per_second;

fn timeNsOfDay(time: Time) i128 {
    const secs: i128 = @as(i128, time.hour) * 3600 + @as(i128, time.minute) * 60 + time.second;
    return secs * ns_per_second + time.nanosecond;
}

fn timeNsOfSpan(span: Span) i128 {
    return @as(i128, span.hours) * 3600 * ns_per_second +
        @as(i128, span.minutes) * 60 * ns_per_second +
        @as(i128, span.seconds) * ns_per_second +
        @as(i128, span.milliseconds) * 1_000_000 +
        @as(i128, span.microseconds) * 1_000 +
        span.nanoseconds;
}

fn timeFromTod(tod: i128) Time {
    const secs: i128 = @divFloor(tod, ns_per_second);
    const nanos: u32 = @intCast(@mod(tod, ns_per_second));
    return .{
        .hour = @intCast(@divFloor(secs, 3600)),
        .minute = @intCast(@divFloor(@mod(secs, 3600), 60)),
        .second = @intCast(@mod(secs, 60)),
        .nanosecond = nanos,
    };
}

fn civilNs(dt: DateTime) i128 {
    return @as(i128, dt.date.toUnixEpochDay()) * ns_per_day + timeNsOfDay(dt.time);
}

fn signOf128(value: i128) i8 {
    if (value > 0) return 1;
    if (value < 0) return -1;
    return 0;
}

fn addDaysI128(date: Date, days: i128) error{OutOfRange}!Date {
    const total = @as(i128, date.toUnixEpochDay()) + days;
    if (total < @as(i128, calendar.min_epoch_day) or
        total > @as(i128, calendar.max_epoch_day))
    {
        return error.OutOfRange;
    }
    return Date.fromUnixEpochDay(@intCast(total)) catch return error.OutOfRange;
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
