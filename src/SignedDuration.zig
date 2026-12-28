//! A signed, exact duration with second and nanosecond precision.

const std = @import("std");
const testing = std.testing;

const RoundMode = @import("round_mode.zig").RoundMode;
const Unit = @import("unit.zig").Unit;

const SignedDuration = @This();

pub const Error = error{OutOfRange};
pub const RoundError = error{ InvalidUnit, InvalidIncrement, OutOfRange };
pub const DivError = error{ OutOfRange, DivisionByZero };

const billion: i64 = 1_000_000_000;

/// Whole seconds, truncated toward zero.
seconds: i64,
/// Fractional nanoseconds, same sign as seconds and less than one second.
nanoseconds: i32,

pub const zero: SignedDuration = .{ .seconds = 0, .nanoseconds = 0 };
pub const min: SignedDuration = .{ .seconds = std.math.minInt(i64), .nanoseconds = -999_999_999 };
pub const max: SignedDuration = .{ .seconds = std.math.maxInt(i64), .nanoseconds = 999_999_999 };

/// Build a duration from seconds and nanoseconds, balancing any nanosecond
/// overflow and aligning the signs.
pub fn init(seconds: i64, nanoseconds: i32) Error!SignedDuration {
    var secs = seconds;
    var nanos = nanoseconds;
    const billion_i32: i32 = 1_000_000_000;
    if (nanos <= -billion_i32 or nanos >= billion_i32) {
        const carry: i64 = @divTrunc(nanos, billion_i32);
        const rest: i32 = @rem(nanos, billion_i32);
        secs = std.math.add(i64, secs, carry) catch return error.OutOfRange;
        nanos = rest;
    }
    if (nanos != 0 and secs != 0 and ((secs < 0) != (nanos < 0))) {
        if (secs < 0) {
            secs += 1;
            nanos -= billion_i32;
        } else {
            secs -= 1;
            nanos += billion_i32;
        }
    }
    return .{ .seconds = secs, .nanoseconds = nanos };
}

pub fn fromSeconds(seconds: i64) SignedDuration {
    return .{ .seconds = seconds, .nanoseconds = 0 };
}

pub fn fromMilliseconds(milliseconds: i64) SignedDuration {
    return .{
        .seconds = @divTrunc(milliseconds, 1_000),
        .nanoseconds = @intCast(@rem(milliseconds, 1_000) * 1_000_000),
    };
}

pub fn fromMicroseconds(microseconds: i64) SignedDuration {
    return .{
        .seconds = @divTrunc(microseconds, 1_000_000),
        .nanoseconds = @intCast(@rem(microseconds, 1_000_000) * 1_000),
    };
}

pub fn fromNanoseconds(nanoseconds: i64) SignedDuration {
    return .{
        .seconds = @divTrunc(nanoseconds, billion),
        .nanoseconds = @intCast(@rem(nanoseconds, billion)),
    };
}

pub fn fromNanosecondsI128(nanoseconds: i128) Error!SignedDuration {
    const secs = @divTrunc(nanoseconds, billion);
    if (secs < min.seconds or secs > max.seconds) return error.OutOfRange;
    const nanos = @rem(nanoseconds, billion);
    return .{ .seconds = @intCast(secs), .nanoseconds = @intCast(nanos) };
}

pub fn fromMinutes(minutes: i64) Error!SignedDuration {
    const secs = std.math.mul(i64, minutes, 60) catch return error.OutOfRange;
    return .{ .seconds = secs, .nanoseconds = 0 };
}

pub fn fromHours(hours: i64) Error!SignedDuration {
    const secs = std.math.mul(i64, hours, 3600) catch return error.OutOfRange;
    return .{ .seconds = secs, .nanoseconds = 0 };
}

pub fn asSeconds(self: SignedDuration) i64 {
    return self.seconds;
}

pub fn subsecNanoseconds(self: SignedDuration) i32 {
    return self.nanoseconds;
}

pub fn asNanoseconds(self: SignedDuration) i128 {
    return @as(i128, self.seconds) * billion + self.nanoseconds;
}

pub fn asMilliseconds(self: SignedDuration) i128 {
    return @divTrunc(self.asNanoseconds(), 1_000_000);
}

pub fn asMicroseconds(self: SignedDuration) i128 {
    return @divTrunc(self.asNanoseconds(), 1_000);
}

pub fn isZero(self: SignedDuration) bool {
    return self.seconds == 0 and self.nanoseconds == 0;
}

pub fn signum(self: SignedDuration) i8 {
    if (self.seconds < 0 or self.nanoseconds < 0) return -1;
    if (self.seconds > 0 or self.nanoseconds > 0) return 1;
    return 0;
}

pub fn order(self: SignedDuration, other: SignedDuration) std.math.Order {
    if (self.seconds != other.seconds) return std.math.order(self.seconds, other.seconds);
    return std.math.order(self.nanoseconds, other.nanoseconds);
}

pub fn eql(self: SignedDuration, other: SignedDuration) bool {
    return self.seconds == other.seconds and self.nanoseconds == other.nanoseconds;
}

pub fn checkedNeg(self: SignedDuration) Error!SignedDuration {
    if (self.seconds == std.math.minInt(i64)) return error.OutOfRange;
    return .{ .seconds = -self.seconds, .nanoseconds = -self.nanoseconds };
}

pub fn checkedAdd(self: SignedDuration, other: SignedDuration) Error!SignedDuration {
    return fromNanosecondsI128(self.asNanoseconds() + other.asNanoseconds());
}

pub fn checkedSub(self: SignedDuration, other: SignedDuration) Error!SignedDuration {
    return fromNanosecondsI128(self.asNanoseconds() - other.asNanoseconds());
}

pub fn checkedMul(self: SignedDuration, rhs: i32) Error!SignedDuration {
    return fromNanosecondsI128(self.asNanoseconds() * rhs);
}

pub fn checkedDiv(self: SignedDuration, rhs: i32) DivError!SignedDuration {
    if (rhs == 0) return error.DivisionByZero;
    return fromNanosecondsI128(@divTrunc(self.asNanoseconds(), rhs)) catch return error.OutOfRange;
}

/// Round to a multiple of `increment` of `unit`. Units larger than an hour
/// are rejected.
pub fn round(
    self: SignedDuration,
    unit: Unit,
    increment: i64,
    mode: RoundMode,
) RoundError!SignedDuration {
    if (@backingInt(unit) > @backingInt(Unit.hour)) return error.InvalidUnit;
    if (increment < 1 or increment > 1_000_000_000) return error.InvalidIncrement;
    const unit_ns: i128 = unit.toNanoseconds().?;
    const rounded = mode.roundI128(self.asNanoseconds(), unit_ns * increment);
    return fromNanosecondsI128(rounded) catch return error.OutOfRange;
}

test "init balances and aligns signs" {
    try testing.expectEqual(SignedDuration.zero, try SignedDuration.init(0, 0));
    try testing.expectEqual(
        SignedDuration{ .seconds = 11, .nanoseconds = 999_999_999 },
        try SignedDuration.init(12, -1),
    );
    try testing.expectEqual(
        SignedDuration{ .seconds = -11, .nanoseconds = -999_999_999 },
        try SignedDuration.init(-12, 1),
    );
    try testing.expectEqual(
        SignedDuration{ .seconds = 13, .nanoseconds = 0 },
        try SignedDuration.init(12, 1_000_000_000),
    );
    try testing.expectEqual(
        SignedDuration{ .seconds = 11, .nanoseconds = 0 },
        try SignedDuration.init(12, -1_000_000_000),
    );
    try testing.expectError(
        error.OutOfRange,
        SignedDuration.init(std.math.maxInt(i64), 2_000_000_000),
    );
}

test "constructors and conversions" {
    try testing.expectEqual(@as(i64, 12), SignedDuration.fromMilliseconds(12_456).seconds);
    try testing.expectEqual(
        @as(i32, 456_000_000),
        SignedDuration.fromMilliseconds(12_456).nanoseconds,
    );
    try testing.expectEqual(@as(i64, -12), SignedDuration.fromMilliseconds(-12_456).seconds);
    try testing.expectEqual(
        @as(i32, -456_000_000),
        SignedDuration.fromMilliseconds(-12_456).nanoseconds,
    );
    try testing.expectEqual(@as(i128, -1), SignedDuration.fromNanoseconds(-1).asNanoseconds());
    try testing.expectEqual(@as(i32, -1), SignedDuration.fromNanoseconds(-1).subsecNanoseconds());
    try testing.expectEqual(@as(i64, 0), SignedDuration.fromNanoseconds(-1).seconds);
    try testing.expectEqual(
        @as(i128, 1_000_000_001),
        (try SignedDuration.fromNanosecondsI128(1_000_000_001)).asNanoseconds(),
    );
    try testing.expectError(
        error.OutOfRange,
        SignedDuration.fromNanosecondsI128(@as(i128, std.math.maxInt(i64)) * billion + billion),
    );
    try testing.expectError(
        error.OutOfRange,
        SignedDuration.fromMinutes(@divTrunc(std.math.maxInt(i64), 60) + 1),
    );
}

test "arithmetic" {
    const a: SignedDuration = .fromSeconds(5);
    const b: SignedDuration = .fromMilliseconds(1500);
    try testing.expectEqual(SignedDuration.fromMilliseconds(6500), try a.checkedAdd(b));
    try testing.expectEqual(SignedDuration.fromMilliseconds(3500), try a.checkedSub(b));
    try testing.expectEqual(SignedDuration.fromSeconds(-5), try a.checkedNeg());
    try testing.expectEqual(SignedDuration.fromSeconds(15), try a.checkedMul(3));
    try testing.expectEqual(SignedDuration.fromMilliseconds(2500), try a.checkedDiv(2));
    try testing.expectError(error.DivisionByZero, a.checkedDiv(0));
    try testing.expectError(error.OutOfRange, SignedDuration.min.checkedNeg());
    try testing.expectEqual(
        std.math.Order.lt,
        SignedDuration.fromSeconds(-1).order(SignedDuration.fromSeconds(1)),
    );
    try testing.expect(SignedDuration.fromSeconds(1).eql(SignedDuration.fromSeconds(1)));
}

test "rounding" {
    const d: SignedDuration = try .init(15 * 60 + 46, 0);
    try testing.expectEqual(
        SignedDuration.fromSeconds(16 * 60),
        try d.round(.minute, 1, .halfExpand),
    );
    try testing.expectEqual(SignedDuration.fromSeconds(15 * 60), try d.round(.minute, 1, .trunc));
    try testing.expectEqual(SignedDuration.fromSeconds(16 * 60), try d.round(.minute, 1, .ceil));
    try testing.expectError(error.InvalidUnit, d.round(.day, 1, .trunc));
    try testing.expectError(error.InvalidIncrement, d.round(.minute, 0, .trunc));
}
