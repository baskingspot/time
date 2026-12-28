//! A civil time of day with nanosecond precision.

const std = @import("std");
const testing = std.testing;

const Time = @This();

pub const Error = error{
    InvalidHour,
    InvalidMinute,
    InvalidSecond,
    InvalidNanosecond,
};

/// Hour of the day, `0..=23`.
hour: u8,
/// Minute of the hour, `0..=59`.
minute: u8,
/// Second of the minute, `0..=59`. Second 60 is rejected.
second: u8,
/// Total nanoseconds within the second, `0..=999_999_999`.
nanosecond: u32,

pub const min: Time = .{ .hour = 0, .minute = 0, .second = 0, .nanosecond = 0 };
pub const max: Time = .{ .hour = 23, .minute = 59, .second = 59, .nanosecond = 999_999_999 };

/// Validate and build a civil time.
pub fn init(hour: u8, minute: u8, second: u8, nanosecond: u32) Error!Time {
    if (hour > 23) return error.InvalidHour;
    if (minute > 59) return error.InvalidMinute;
    if (second > 59) return error.InvalidSecond;
    if (nanosecond > 999_999_999) return error.InvalidNanosecond;
    return .{
        .hour = hour,
        .minute = minute,
        .second = second,
        .nanosecond = nanosecond,
    };
}

test "bounds" {
    try testing.expectEqual(Time.min, try Time.init(0, 0, 0, 0));
    try testing.expectEqual(Time.max, try Time.init(23, 59, 59, 999_999_999));
    try testing.expectEqual(
        @as(Time, .{ .hour = 12, .minute = 30, .second = 5, .nanosecond = 1 }),
        try Time.init(12, 30, 5, 1),
    );
}

test "each field rejects out of range" {
    try testing.expectError(error.InvalidHour, Time.init(24, 0, 0, 0));
    try testing.expectError(error.InvalidMinute, Time.init(0, 60, 0, 0));
    try testing.expectError(error.InvalidSecond, Time.init(0, 0, 60, 0));
    try testing.expectError(error.InvalidNanosecond, Time.init(0, 0, 0, 1_000_000_000));
}

test "second 60 is rejected by the leap-second policy" {
    try testing.expectError(error.InvalidSecond, Time.init(23, 59, 60, 0));
}
