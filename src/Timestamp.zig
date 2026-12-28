//! An instant in time: signed seconds since the Unix epoch plus nanoseconds.
//!
//! The representation is a floor decomposition. `nanoseconds` is always in
//! `0..=999_999_999`, and the instant is `seconds + nanoseconds / 1e9`.
//! Field order therefore matches chronological order.

const std = @import("std");
const math = std.math;
const testing = std.testing;

const Date = @import("civil/Date.zig");
const DateTime = @import("civil/DateTime.zig");
const Time = @import("civil/Time.zig");
const Offset = @import("Offset.zig");
const SignedDuration = @import("SignedDuration.zig");

const Timestamp = @This();

seconds: i64,
nanoseconds: i32,

pub const min: Timestamp = .{ .seconds = -377_705_023_201, .nanoseconds = 0 };
pub const max: Timestamp = .{ .seconds = 253_402_207_200, .nanoseconds = 999_999_999 };
pub const unix_epoch: Timestamp = .{ .seconds = 0, .nanoseconds = 0 };

const nanos_per_second_64: i64 = 1_000_000_000;
const seconds_per_day: i64 = 86_400;
const seconds_per_hour: i64 = 3_600;
const seconds_per_minute: i64 = 60;

/// Creates a timestamp, balancing a negative nanosecond part into the
/// preceding second. The nanosecond part must fit in one second in either
/// direction.
pub fn init(seconds: i64, nanoseconds: i32) !Timestamp {
    if (nanoseconds < -999_999_999 or nanoseconds > 999_999_999) {
        @branchHint(.cold);
        return error.InvalidNanosecond;
    }
    const carry: i64 = @divFloor(@as(i64, nanoseconds), nanos_per_second_64);
    const rem: i32 = @intCast(@mod(@as(i64, nanoseconds), nanos_per_second_64));
    const secs = math.add(i64, seconds, carry) catch {
        @branchHint(.cold);
        return error.OutOfRange;
    };
    if (secs < min.seconds or secs > max.seconds) {
        @branchHint(.cold);
        return error.OutOfRange;
    }
    return .{ .seconds = secs, .nanoseconds = rem };
}

pub fn fromSeconds(seconds: i64) !Timestamp {
    if (seconds < min.seconds or seconds > max.seconds) {
        @branchHint(.cold);
        return error.OutOfRange;
    }
    return .{ .seconds = seconds, .nanoseconds = 0 };
}

pub fn fromMilliseconds(milliseconds: i64) !Timestamp {
    const secs = @divFloor(milliseconds, 1_000);
    if (secs < min.seconds or secs > max.seconds) {
        @branchHint(.cold);
        return error.OutOfRange;
    }
    const rem: i32 = @intCast(@mod(milliseconds, 1_000));
    return .{ .seconds = secs, .nanoseconds = rem * 1_000_000 };
}

pub fn fromMicroseconds(microseconds: i64) !Timestamp {
    const secs = @divFloor(microseconds, 1_000_000);
    if (secs < min.seconds or secs > max.seconds) {
        @branchHint(.cold);
        return error.OutOfRange;
    }
    const rem: i32 = @intCast(@mod(microseconds, 1_000_000));
    return .{ .seconds = secs, .nanoseconds = rem * 1_000 };
}

pub fn fromNanoseconds(nanoseconds: i128) !Timestamp {
    const billion: i128 = nanos_per_second_64;
    const secs = @divFloor(nanoseconds, billion);
    if (secs < min.seconds or secs > max.seconds) {
        @branchHint(.cold);
        return error.OutOfRange;
    }
    const rem: i32 = @intCast(@mod(nanoseconds, billion));
    return .{ .seconds = @intCast(secs), .nanoseconds = rem };
}

/// Returns this instant as nanoseconds since the Unix epoch.
pub fn toNanoseconds(self: Timestamp) i128 {
    return @as(i128, self.seconds) * nanos_per_second_64 + self.nanoseconds;
}

/// Converts this instant to the civil time at the given offset.
///
/// This never fails: the `Timestamp` range leaves room for the largest
/// supported offset on either side of the civil range.
pub fn toDateTime(self: Timestamp, offset: Offset) DateTime {
    const local = self.seconds + @as(i64, offset.seconds);
    const epoch_day = @divFloor(local, seconds_per_day);
    const second_of_day = @mod(local, seconds_per_day);
    const nanos: u32 = @intCast(self.nanoseconds);
    return datetimeFromEpochParts(@intCast(epoch_day), @intCast(second_of_day), nanos);
}

/// Converts a civil time at the given offset to an instant.
pub fn fromDateTime(dt: DateTime, offset: Offset) !Timestamp {
    const local = @as(i64, dt.date.toUnixEpochDay()) * seconds_per_day +
        @as(i64, dt.time.hour) * seconds_per_hour +
        @as(i64, dt.time.minute) * seconds_per_minute +
        @as(i64, dt.time.second);
    const secs = local - @as(i64, offset.seconds);
    if (secs < min.seconds or secs > max.seconds) {
        @branchHint(.cold);
        return error.OutOfRange;
    }
    return .{ .seconds = secs, .nanoseconds = @intCast(dt.time.nanosecond) };
}

/// Compares two instants chronologically.
pub fn order(self: Timestamp, other: Timestamp) math.Order {
    if (self.seconds != other.seconds) {
        return math.order(self.seconds, other.seconds);
    }
    return math.order(self.nanoseconds, other.nanoseconds);
}

/// Returns true when two instants are equal.
pub fn eql(self: Timestamp, other: Timestamp) bool {
    return self.seconds == other.seconds and self.nanoseconds == other.nanoseconds;
}

fn datetimeFromEpochParts(epoch_day: i32, second_of_day: u32, nanos: u32) DateTime {
    const date = Date.fromUnixEpochDay(epoch_day) catch unreachable;
    return .fromParts(date, timeFromSecondOfDay(second_of_day, nanos));
}

/// Ben Joffe's parallel fixed-point time-of-day algorithm:
/// https://www.benjoffe.com/fast-time-of-day#new2
fn timeFromSecondOfDay(second_of_day: u32, nanos: u32) Time {
    const hprd: u64 = @as(u64, second_of_day) * 1_193_047;
    const mlow: u32 = @truncate(@as(u64, second_of_day) * 71_582_789);
    const hlow: u32 = @truncate(hprd);
    const hour: u8 = @intCast(hprd >> 32);
    const minute: u8 = @intCast((@as(u64, hlow) * 60) >> 32);
    const second: u8 = @intCast((@as(u64, mlow) * 60) >> 32);
    return Time.init(hour, minute, second, nanos) catch unreachable;
}

/// Add an exact duration, returning `error.OutOfRange` outside the range.
pub fn checkedAddDuration(self: Timestamp, duration: SignedDuration) !Timestamp {
    const total = self.toNanoseconds() + duration.asNanoseconds();
    return fromNanoseconds(total);
}

pub fn checkedSubDuration(self: Timestamp, duration: SignedDuration) !Timestamp {
    const total = self.toNanoseconds() - duration.asNanoseconds();
    return fromNanoseconds(total);
}

/// Elapsed time from this instant to `other`. Negative when `other` is earlier.
pub fn until(self: Timestamp, other: Timestamp) SignedDuration {
    const diff = other.toNanoseconds() - self.toNanoseconds();
    return SignedDuration.fromNanosecondsI128(diff) catch unreachable;
}

/// Elapsed time from `other` to this instant. Negative when `other` is later.
pub fn since(self: Timestamp, other: Timestamp) SignedDuration {
    return other.until(self);
}

test "init normalizes a negative nanosecond part" {
    const ts: Timestamp = try .init(2, -999_999_999);
    try testing.expectEqual(@as(i64, 1), ts.seconds);
    try testing.expectEqual(@as(i32, 1), ts.nanoseconds);
    const neg: Timestamp = try .init(-2, 999_999_999);
    try testing.expectEqual(@as(i64, -2), neg.seconds);
    try testing.expectEqual(@as(i32, 999_999_999), neg.nanoseconds);
    try testing.expectError(error.InvalidNanosecond, Timestamp.init(2, 1_500_000_000));
    try testing.expectError(error.OutOfRange, Timestamp.init(min.seconds, -1));
    try testing.expectError(error.OutOfRange, Timestamp.init(max.seconds + 1, 0));
}

test "epoch conversion round trips" {
    const dt: DateTime = try .init(1850, 1, 1, 0, 0, 0, 0);
    const offset: Offset = try .init(-17_762);
    const ts: Timestamp = try .fromDateTime(dt, offset);
    try testing.expectEqual(@as(i64, -3_786_807_838), ts.seconds);
    const back = ts.toDateTime(offset);
    try testing.expectEqual(dt.date.year, back.date.year);
    try testing.expectEqual(dt.date.month, back.date.month);
    try testing.expectEqual(dt.date.day, back.date.day);
    try testing.expectEqual(dt.time.hour, back.time.hour);
    try testing.expectEqual(dt.time.minute, back.time.minute);
    try testing.expectEqual(dt.time.second, back.time.second);
}

test "civil and offset limits" {
    const min_dt = DateTime.min;
    const max_dt = DateTime.max;
    const min_ts: Timestamp = try .fromDateTime(min_dt, try Offset.init(-93_599));
    try testing.expectEqual(Timestamp.min.seconds, min_ts.seconds);
    const max_ts: Timestamp = try .fromDateTime(max_dt, try Offset.init(93_599));
    try testing.expectEqual(Timestamp.max, max_ts);
    try testing.expectError(
        error.OutOfRange,
        Timestamp.fromDateTime(max_dt, try Offset.init(-93_599)),
    );
    try testing.expectError(
        error.OutOfRange,
        Timestamp.fromDateTime(min_dt, try Offset.init(93_599)),
    );
}

test "subsecond conversions" {
    const neg_ms: Timestamp = try .fromMilliseconds(-1);
    try testing.expectEqual(@as(i64, -1), neg_ms.seconds);
    try testing.expectEqual(@as(i32, 999_000_000), neg_ms.nanoseconds);
    const ns: Timestamp = try .fromNanoseconds(-1);
    try testing.expectEqual(@as(i64, -1), ns.seconds);
    try testing.expectEqual(@as(i32, 999_999_999), ns.nanoseconds);
    try testing.expectEqual(@as(i128, -1), ns.toNanoseconds());
    try testing.expectEqual(
        @as(i128, 1_000_000_001),
        (try Timestamp.fromNanoseconds(1_000_000_001)).toNanoseconds(),
    );
    try testing.expectError(
        error.OutOfRange,
        Timestamp.fromNanoseconds(@as(i128, Timestamp.min.seconds) * 1_000_000_000 - 1),
    );
    try testing.expectError(
        error.OutOfRange,
        Timestamp.fromNanoseconds(@as(i128, Timestamp.max.seconds) * 1_000_000_000 + 1_000_000_000),
    );
}

test "time of day matches division across a full day" {
    var second: u32 = 0;
    while (second < 86_400) : (second += 1) {
        const time = timeFromSecondOfDay(second, 0);
        try testing.expectEqual(@as(u8, @intCast(second / 3600)), time.hour);
        try testing.expectEqual(@as(u8, @intCast((second % 3600) / 60)), time.minute);
        try testing.expectEqual(@as(u8, @intCast(second % 60)), time.second);
    }
}

test "negative instant just before a transition" {
    const ts: Timestamp = try .init(0, -500_000_000);
    const dt = ts.toDateTime(Offset.utc);
    try testing.expectEqual(@as(i16, 1969), dt.date.year);
    try testing.expectEqual(@as(u8, 12), dt.date.month);
    try testing.expectEqual(@as(u8, 31), dt.date.day);
    try testing.expectEqual(@as(u8, 23), dt.time.hour);
    try testing.expectEqual(@as(u8, 59), dt.time.minute);
    try testing.expectEqual(@as(u8, 59), dt.time.second);
    try testing.expectEqual(@as(u32, 500_000_000), dt.time.nanosecond);
}
