//! Rounding modes and the shared integer rounding step.

const std = @import("std");
const debug = std.debug;
const testing = std.testing;

pub const RoundMode = enum {
    ceil,
    floor,
    expand,
    trunc,
    halfCeil,
    halfFloor,
    halfExpand,
    halfTrunc,
    halfEven,

    /// Round `quantity` to the nearest multiple of `increment` using the
    /// Temporal/jiff rules. `increment` must be positive.
    pub fn roundI128(self: RoundMode, quantity: i128, increment: i128) i128 {
        debug.assert(increment > 0);
        const quotient = @divTrunc(quantity, increment);
        const remainder = @rem(quantity, increment);
        if (remainder == 0) return quantity;
        const sign: i128 = if (remainder < 0) -1 else 1;
        const magnitude = if (remainder < 0) -remainder else remainder;
        const doubled = magnitude * 2;
        const tie = doubled == increment;
        const nearer_away = doubled > increment;
        const away = switch (self) {
            .ceil => sign > 0,
            .floor => sign < 0,
            .expand => true,
            .trunc => false,
            .halfCeil => nearer_away or (tie and sign > 0),
            .halfFloor => nearer_away or (tie and sign < 0),
            .halfExpand => nearer_away or tie,
            .halfTrunc => nearer_away,
            .halfEven => nearer_away or (tie and @mod(quotient, 2) != 0),
        };
        return (quotient + if (away) sign else 0) * increment;
    }

    /// The mode with its direction mirrored, for rounding a negative
    /// quantity by rounding its positive magnitude.
    pub fn forNegative(self: RoundMode) RoundMode {
        return switch (self) {
            .ceil => .floor,
            .floor => .ceil,
            .halfCeil => .halfFloor,
            .halfFloor => .halfCeil,
            else => self,
        };
    }
};

test "roundI128 all modes" {
    try testing.expectEqual(@as(i128, 6), RoundMode.ceil.roundI128(5, 2));
    try testing.expectEqual(@as(i128, -4), RoundMode.ceil.roundI128(-5, 2));
    try testing.expectEqual(@as(i128, 4), RoundMode.floor.roundI128(5, 2));
    try testing.expectEqual(@as(i128, -6), RoundMode.floor.roundI128(-5, 2));
    try testing.expectEqual(@as(i128, 6), RoundMode.expand.roundI128(5, 2));
    try testing.expectEqual(@as(i128, -6), RoundMode.expand.roundI128(-5, 2));
    try testing.expectEqual(@as(i128, 4), RoundMode.trunc.roundI128(5, 2));
    try testing.expectEqual(@as(i128, -4), RoundMode.trunc.roundI128(-5, 2));
    try testing.expectEqual(@as(i128, 2), RoundMode.halfCeil.roundI128(2, 2));
    try testing.expectEqual(@as(i128, 2), RoundMode.halfCeil.roundI128(1, 2));
    try testing.expectEqual(@as(i128, 0), RoundMode.halfCeil.roundI128(-1, 2));
    try testing.expectEqual(@as(i128, 2), RoundMode.halfExpand.roundI128(1, 2));
    try testing.expectEqual(@as(i128, 0), RoundMode.halfTrunc.roundI128(1, 2));
    try testing.expectEqual(@as(i128, 0), RoundMode.halfEven.roundI128(1, 2));
    try testing.expectEqual(@as(i128, 4), RoundMode.halfEven.roundI128(3, 2));
    try testing.expectEqual(@as(i128, 4), RoundMode.halfEven.roundI128(5, 2));
    try testing.expectEqual(@as(i128, 0), RoundMode.halfExpand.roundI128(0, 2));
}
