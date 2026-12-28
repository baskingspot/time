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

/// The Gregorian date at the start of this ISO week date. Ben Joffe's ISO
/// week year date to rata-die inverse:
/// https://www.benjoffe.com/fast-iso-week-date#inverse
pub fn toDate(self: IsoWeekDate) Date {
    const era_years: i32 = 400 * 82;
    const shift: u32 = 82 * 146_097 + 722_089;
    const multiplier: u32 = (1 << 32) / 7 + 1;
    const year: i32 = self.year;
    const yc: u32 = @intCast(year + era_years - 1);
    const yj: u32 = @intCast(year + era_years + 7);
    const c: u32 = yc / 100;
    const y: u32 = ((yj * 1461) >> 2) - c + (c >> 2);
    const weekday: u32 = @as(u32, self.weekday.toMondayZeroOffset()) + 1;
    const d: u32 = 7 * @as(u32, self.week) + weekday -% shift;
    const w: u32 = (y *% multiplier) >> 29;
    const days: u32 = d +% y -% w;
    return Date.fromUnixEpochDay(@bitCast(days)) catch unreachable;
}

/// Number of ISO weeks in this week date's year, 52 or 53.
pub fn weeksInYear(self: IsoWeekDate) u8 {
    return if (calendar.isLongIsoWeekYear(self.year)) 53 else 52;
}

/// Whether `year` has 53 ISO weeks.
pub fn isLongIsoWeekYear(year: i16) bool {
    return calendar.isLongIsoWeekYear(year);
}

fn toDateReference(self: IsoWeekDate) Date {
    const jan4: Date = .{ .year = self.year, .month = 1, .day = 4 };
    const jan4_weekday: i32 = jan4.weekday().toMondayZeroOffset();
    const start = jan4.toUnixEpochDay() - jan4_weekday;
    const weekday_offset: i32 = self.weekday.toMondayZeroOffset();
    const days = start + (@as(i32, self.week - 1) * 7) + weekday_offset;
    return Date.fromUnixEpochDay(days) catch unreachable;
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

test "Joffe ISO week date inverse matches the reference across centuries" {
    const start = calendar.daysFromCivil(1800, 1, 1);
    const end = calendar.daysFromCivil(2200, 1, 1);
    var day: i32 = start;
    while (day < end) : (day += 1) {
        const date = Date.fromUnixEpochDay(day) catch unreachable;
        const iso = date.toIsoWeekDate();
        try testing.expectEqual(date, iso.toDate());
        try testing.expectEqual(date, iso.toDateReference());
    }

    const extremes = [_]Date{
        Date.min,
        Date.max,
        Date{ .year = -9999, .month = 12, .day = 31 },
        Date{ .year = -400, .month = 2, .day = 29 },
        Date{ .year = 0, .month = 1, .day = 1 },
        Date{ .year = 2024, .month = 12, .day = 31 },
        Date{ .year = 9999, .month = 1, .day = 1 },
    };
    for (extremes) |date| {
        const iso = date.toIsoWeekDate();
        try testing.expectEqual(date, iso.toDate());
        try testing.expectEqual(date, iso.toDateReference());
    }

    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    var i: u32 = 0;
    while (i < 20_000) : (i += 1) {
        const epoch_day = random.intRangeAtMost(
            i32,
            calendar.min_epoch_day,
            calendar.max_epoch_day,
        );
        const date: Date = try .fromUnixEpochDay(epoch_day);
        const iso = date.toIsoWeekDate();
        try testing.expectEqual(date, iso.toDate());
        try testing.expectEqual(date, iso.toDateReference());
    }
}

test "long years follow the 400-year cycle" {
    try testing.expect(IsoWeekDate.isLongIsoWeekYear(2020));
    try testing.expect(!IsoWeekDate.isLongIsoWeekYear(2021));
    try testing.expect(IsoWeekDate.isLongIsoWeekYear(-8));
    try testing.expect(IsoWeekDate.isLongIsoWeekYear(-2));
    try testing.expect(!IsoWeekDate.isLongIsoWeekYear(-4));
    try testing.expect(!IsoWeekDate.isLongIsoWeekYear(0));
}
