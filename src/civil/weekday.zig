//! A day of the week, Monday through Sunday.

const std = @import("std");
const testing = std.testing;

pub const Weekday = enum(u8) {
    monday,
    tuesday,
    wednesday,
    thursday,
    friday,
    saturday,
    sunday,

    /// Convert a weekday to its Monday-based offset, `0..=6`.
    pub fn toMondayZeroOffset(self: Weekday) u8 {
        return @backingInt(self);
    }

    /// Convert a Monday-based offset, `0..=6`, to a weekday.
    pub fn fromMondayZeroOffset(offset: u8) error{InvalidWeekday}!Weekday {
        return switch (offset) {
            0 => .monday,
            1 => .tuesday,
            2 => .wednesday,
            3 => .thursday,
            4 => .friday,
            5 => .saturday,
            6 => .sunday,
            else => error.InvalidWeekday,
        };
    }

    /// Convert a weekday to its Sunday-based offset, `0..=6`.
    pub fn toSundayZeroOffset(self: Weekday) u8 {
        return (self.toMondayZeroOffset() + 1) % 7;
    }

    /// Convert a Sunday-based offset, `0..=6`, to a weekday.
    pub fn fromSundayZeroOffset(offset: u8) error{InvalidWeekday}!Weekday {
        return switch (offset) {
            0 => .sunday,
            1 => .monday,
            2 => .tuesday,
            3 => .wednesday,
            4 => .thursday,
            5 => .friday,
            6 => .saturday,
            else => error.InvalidWeekday,
        };
    }

    /// The following day of the week, wrapping Sunday to Monday.
    pub fn next(self: Weekday) Weekday {
        const offset: u8 = (self.toMondayZeroOffset() + 1) % 7;
        return @fromBackingInt(offset);
    }

    /// The preceding day of the week, wrapping Monday to Sunday.
    pub fn previous(self: Weekday) Weekday {
        const offset: u8 = (self.toMondayZeroOffset() + 6) % 7;
        return @fromBackingInt(offset);
    }

    /// Number of days from `other` forward to `self`, in `0..=6`.
    pub fn since(self: Weekday, other: Weekday) i8 {
        const self_offset: i8 = @intCast(self.toMondayZeroOffset());
        const other_offset: i8 = @intCast(other.toMondayZeroOffset());
        return @intCast(@mod(self_offset - other_offset, 7));
    }

    /// Number of days from `self` forward to `other`, in `0..=6`.
    pub fn until(self: Weekday, other: Weekday) i8 {
        return other.since(self);
    }
};

test "offsets round-trip for every weekday" {
    var offset: u8 = 0;
    while (offset < 7) : (offset += 1) {
        const day: Weekday = try .fromMondayZeroOffset(offset);
        try testing.expectEqual(day, try Weekday.fromMondayZeroOffset(day.toMondayZeroOffset()));
        try testing.expectEqual(day, try Weekday.fromSundayZeroOffset(day.toSundayZeroOffset()));
    }
}

test "Monday and Sunday offsets" {
    try testing.expectEqual(@as(u8, 0), Weekday.monday.toMondayZeroOffset());
    try testing.expectEqual(@as(u8, 0), Weekday.sunday.toSundayZeroOffset());
    try testing.expectEqual(@as(u8, 1), Weekday.monday.toSundayZeroOffset());
    try testing.expectEqual(@as(u8, 6), Weekday.sunday.toMondayZeroOffset());
    try testing.expectError(error.InvalidWeekday, Weekday.fromMondayZeroOffset(7));
    try testing.expectError(error.InvalidWeekday, Weekday.fromSundayZeroOffset(7));
}

test "next and previous wrap at the ends" {
    try testing.expectEqual(Weekday.tuesday, Weekday.monday.next());
    try testing.expectEqual(Weekday.monday, Weekday.sunday.next());
    try testing.expectEqual(Weekday.sunday, Weekday.monday.previous());
    try testing.expectEqual(Weekday.saturday, Weekday.sunday.previous());
}

test "since and until" {
    try testing.expectEqual(@as(i8, 0), Weekday.monday.since(.monday));
    try testing.expectEqual(@as(i8, 6), Weekday.sunday.since(.monday));
    try testing.expectEqual(@as(i8, 1), Weekday.monday.since(.sunday));
    try testing.expectEqual(@as(i8, 2), Weekday.wednesday.until(.friday));
    try testing.expectEqual(@as(i8, 5), Weekday.friday.until(.wednesday));
}
