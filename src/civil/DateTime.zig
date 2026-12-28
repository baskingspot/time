//! A civil date and time in the proleptic Gregorian calendar.

const std = @import("std");
const testing = std.testing;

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
