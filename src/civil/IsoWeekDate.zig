//! An ISO 8601 week date.

const std = @import("std");
const testing = std.testing;

const calendar = @import("calendar.zig");
const Date = @import("Date.zig");
const Weekday = @import("weekday.zig").Weekday;

const IsoWeekDate = @This();

pub const Error = error{
    InvalidYear,
    InvalidWeek,
    InvalidWeekday,
    OutOfRange,
};

/// ISO week-numbering year, `-9999..=9999`.
year: i16,
/// ISO week number, `1..=53`; week 53 exists only in a long year.
week: u8,
/// Day of the week.
weekday: Weekday,

pub const min: IsoWeekDate = .{ .year = -9999, .week = 1, .weekday = .monday };
pub const max: IsoWeekDate = .{ .year = 9999, .week = 52, .weekday = .friday };

/// Validate and build an ISO week date.
pub fn init(year: i16, week: u8, weekday: Weekday) Error!IsoWeekDate {
    if (year < -9999 or year > 9999) return error.InvalidYear;
    if (week < 1 or week > 53) return error.InvalidWeek;
    if (week == 53 and !calendar.isLongIsoWeekYear(year)) return error.InvalidWeek;
    // 9999-12-31 is 9999-W52-5; later weekdays would map past Date.max.
    if (year == 9999 and week == 52 and weekday.toMondayZeroOffset() > 4) {
        return error.InvalidWeekday;
    }
    return .{ .year = year, .week = week, .weekday = weekday };
}

/// The ISO week date for a Gregorian date.
pub fn fromDate(date: Date) IsoWeekDate {
    return date.toIsoWeekDate();
}

/// The Gregorian date at the start of this ISO week date.
pub fn toDate(self: IsoWeekDate) Date {
    // Jan 4 is always in ISO week 1.
    const jan4: Date = .{ .year = self.year, .month = 1, .day = 4 };
    const jan4_weekday: i32 = jan4.weekday().toMondayZeroOffset();
    const start = jan4.toUnixEpochDay() - jan4_weekday;
    const weekday_offset: i32 = self.weekday.toMondayZeroOffset();
    const days = start + (@as(i32, self.week - 1) * 7) + weekday_offset;
    return Date.fromUnixEpochDay(days) catch unreachable;
}

/// Number of ISO weeks in this week date's year, 52 or 53.
pub fn weeksInYear(self: IsoWeekDate) u8 {
    return if (calendar.isLongIsoWeekYear(self.year)) 53 else 52;
}

/// Whether `year` has 53 ISO weeks.
pub fn isLongIsoWeekYear(year: i16) bool {
    return calendar.isLongIsoWeekYear(year);
}

test "known week dates" {
    const w: IsoWeekDate = try .init(2020, 53, .friday);
    try testing.expectEqual(Date{ .year = 2021, .month = 1, .day = 1 }, w.toDate());
    const back: IsoWeekDate = .fromDate(.{ .year = 2021, .month = 1, .day = 1 });
    try testing.expectEqual(@as(i16, 2020), back.year);
    try testing.expectEqual(@as(u8, 53), back.week);
    try testing.expectEqual(Weekday.friday, back.weekday);
    try testing.expectEqual(@as(u8, 53), w.weeksInYear());
}

test "bounds and validation" {
    try testing.expectEqual(Date.min, IsoWeekDate.min.toDate());
    try testing.expectEqual(Date.max, IsoWeekDate.max.toDate());
    try testing.expectError(error.InvalidYear, IsoWeekDate.init(10000, 1, .monday));
    try testing.expectError(error.InvalidWeek, IsoWeekDate.init(2024, 0, .monday));
    try testing.expectError(error.InvalidWeek, IsoWeekDate.init(2024, 54, .monday));
    try testing.expectError(error.InvalidWeek, IsoWeekDate.init(2024, 53, .monday));
    try testing.expectError(error.InvalidWeekday, IsoWeekDate.init(9999, 52, .saturday));
    try testing.expectError(error.InvalidWeekday, IsoWeekDate.init(9999, 52, .sunday));
}

test "long years follow the 400-year cycle" {
    try testing.expect(IsoWeekDate.isLongIsoWeekYear(2020));
    try testing.expect(!IsoWeekDate.isLongIsoWeekYear(2021));
    try testing.expect(IsoWeekDate.isLongIsoWeekYear(-8));
    try testing.expect(IsoWeekDate.isLongIsoWeekYear(-2));
    try testing.expect(!IsoWeekDate.isLongIsoWeekYear(-4));
    try testing.expect(!IsoWeekDate.isLongIsoWeekYear(0));
}
