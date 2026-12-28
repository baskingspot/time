//! A civil time of day with nanosecond precision.

const std = @import("std");
const debug = std.debug;
const math = std.math;
const testing = std.testing;
const std_time = std.time;

const Time = @This();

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
pub fn init(hour: u8, minute: u8, second: u8, nanosecond: u32) !Time {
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

/// Compares two civil times chronologically.
pub fn order(self: Time, other: Time) math.Order {
    if (self.hour != other.hour) return math.order(self.hour, other.hour);
    if (self.minute != other.minute) return math.order(self.minute, other.minute);
    if (self.second != other.second) return math.order(self.second, other.second);
    return math.order(self.nanosecond, other.nanosecond);
}

/// Returns true when two civil times are equal.
pub fn eql(self: Time, other: Time) bool {
    return self.hour == other.hour and
        self.minute == other.minute and
        self.second == other.second and
        self.nanosecond == other.nanosecond;
}

/// Whole seconds since midnight, `0..=86_399`.
pub fn toSecondOfDay(self: Time) u32 {
    return @as(u32, self.hour) * std_time.s_per_hour +
        @as(u32, self.minute) * std_time.s_per_min +
        self.second;
}

/// Nanoseconds since midnight, `0..=86_399_999_999_999`.
pub fn toNanosecondOfDay(self: Time) u64 {
    return @as(u64, self.toSecondOfDay()) * std_time.ns_per_s + self.nanosecond;
}

/// Build a civil time from whole seconds since midnight (`0..=86_399`) and
/// sub-second nanoseconds (`0..=999_999_999`).
/// Ben Joffe's parallel fixed-point time-of-day algorithm:
/// https://www.benjoffe.com/fast-time-of-day#new2
pub fn fromSecondOfDay(second_of_day: u32, nanosecond: u32) Time {
    debug.assert(second_of_day < std_time.s_per_day);
    debug.assert(nanosecond < std_time.ns_per_s);
    const hprd: u64 = @as(u64, second_of_day) * 1_193_047;
    const mlow: u32 = @truncate(@as(u64, second_of_day) * 71_582_789);
    const hlow: u32 = @truncate(hprd);
    return .{
        .hour = @intCast(hprd >> 32),
        .minute = @intCast((@as(u64, hlow) * 60) >> 32),
        .second = @intCast((@as(u64, mlow) * 60) >> 32),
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

test "fromSecondOfDay matches division across a full day" {
    var second: u32 = 0;
    while (second < std_time.s_per_day) : (second += 1) {
        const t: Time = .fromSecondOfDay(second, 0);
        try testing.expectEqual(@as(u8, @intCast(second / 3600)), t.hour);
        try testing.expectEqual(@as(u8, @intCast((second % 3600) / 60)), t.minute);
        try testing.expectEqual(@as(u8, @intCast(second % 60)), t.second);
        try testing.expectEqual(second, t.toSecondOfDay());
    }
}
