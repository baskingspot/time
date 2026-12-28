//! Units of time, ordered from smallest to largest.

const std = @import("std");
const testing = std.testing;
const time = std.time;

pub const Unit = enum(u8) {
    nanosecond = 0,
    microsecond,
    millisecond,
    second,
    minute,
    hour,
    day,
    week,
    month,
    year,

    /// The next larger unit, or null for years.
    pub fn next(self: Unit) ?Unit {
        return if (self == .year) null else @fromBackingInt(@backingInt(self) + 1);
    }

    /// Nanoseconds in one fixed-length unit, or null for months and years.
    pub fn toNanoseconds(self: Unit) ?i128 {
        return switch (self) {
            .nanosecond => 1,
            .microsecond => time.ns_per_us,
            .millisecond => time.ns_per_ms,
            .second => time.ns_per_s,
            .minute => time.ns_per_min,
            .hour => time.ns_per_hour,
            .day => time.ns_per_day,
            .week => time.ns_per_week,
            .month, .year => null,
        };
    }

    /// True for day and larger units. Calendar units vary by reference date.
    pub fn isCalendar(self: Unit) bool {
        return @backingInt(self) >= @backingInt(Unit.day);
    }
};

test "unit ordering and fixed lengths" {
    try testing.expect(@backingInt(Unit.year) > @backingInt(Unit.month));
    try testing.expect(@backingInt(Unit.hour) > @backingInt(Unit.minute));
    try testing.expectEqual(Unit.hour, Unit.minute.next().?);
    try testing.expect(Unit.year.next() == null);
    try testing.expectEqual(@as(?i128, null), Unit.month.toNanoseconds());
    try testing.expectEqual(@as(?i128, 86_400 * 1_000_000_000), Unit.day.toNanoseconds());
    try testing.expect(Unit.day.isCalendar());
    try testing.expect(!Unit.hour.isCalendar());
}
