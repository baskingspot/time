//! A proleptic Gregorian civil date.

const std = @import("std");
const testing = std.testing;

const SignedDuration = @import("../SignedDuration.zig");
const Span = @import("../Span.zig");
const Unit = @import("../unit.zig").Unit;
const calendar = @import("calendar.zig");
const IsoWeekDate = @import("IsoWeekDate.zig");
const Weekday = @import("weekday.zig").Weekday;

const Date = @This();

pub const Error = error{
    InvalidYear,
    InvalidMonth,
    InvalidDay,
    OutOfRange,
};

/// Proleptic Gregorian year, `-9999..=9999`. Year 0 is 1 BCE.
year: i16,
/// Month of the year, `1..=12`.
month: u8,
/// Day of the month, `1..=daysInMonth`.
day: u8,

pub const min: Date = .{ .year = -9999, .month = 1, .day = 1 };
pub const max: Date = .{ .year = 9999, .month = 12, .day = 31 };

/// Validate and build a civil date.
pub fn init(year: i16, month: u8, day: u8) Error!Date {
    if (year < -9999 or year > 9999) return error.InvalidYear;
    if (month < 1 or month > 12) return error.InvalidMonth;
    if (day < 1 or day > calendar.daysInMonth(year, month)) return error.InvalidDay;
    return .{ .year = year, .month = month, .day = day };
}

/// Build a date from days since the Unix epoch, 1970-01-01.
pub fn fromUnixEpochDay(days: i32) Error!Date {
    if (days < calendar.min_epoch_day or days > calendar.max_epoch_day) {
        return error.OutOfRange;
    }
    const ymd = calendar.civilFromDays(days);
    return .{ .year = ymd.year, .month = ymd.month, .day = ymd.day };
}

/// Days since the Unix epoch, 1970-01-01.
pub fn toUnixEpochDay(self: Date) i32 {
    return calendar.daysFromCivil(self.year, self.month, self.day);
}

/// The day of the week for this date.
pub fn weekday(self: Date) Weekday {
    return @fromBackingInt(calendar.weekdayIndex(self.toUnixEpochDay()));
}

/// Day of the year, `1..=366`.
pub fn dayOfYear(self: Date) u16 {
    return calendar.dayOfYear(self.year, self.month, self.day);
}

/// Number of days in this date's month.
pub fn daysInMonth(self: Date) u8 {
    return calendar.daysInMonth(self.year, self.month);
}

/// Number of days in this date's year.
pub fn daysInYear(self: Date) u16 {
    return if (self.inLeapYear()) 366 else 365;
}

/// Whether this date's year is a leap year.
pub fn inLeapYear(self: Date) bool {
    return calendar.isLeapYear(self.year);
}

/// The first day of this date's month.
pub fn firstOfMonth(self: Date) Date {
    return .{ .year = self.year, .month = self.month, .day = 1 };
}

/// The last day of this date's month.
pub fn lastOfMonth(self: Date) Date {
    return .{ .year = self.year, .month = self.month, .day = self.daysInMonth() };
}

/// Add days, or return `error.OutOfRange` outside `min..max`.
pub fn checkedAddDays(self: Date, days: i32) error{OutOfRange}!Date {
    const total: i64 = @as(i64, self.toUnixEpochDay()) + days;
    if (total < calendar.min_epoch_day or total > calendar.max_epoch_day) {
        return error.OutOfRange;
    }
    const ymd = calendar.civilFromDays(@intCast(total));
    return .{ .year = ymd.year, .month = ymd.month, .day = ymd.day };
}

/// Subtract days, or return `error.OutOfRange` outside `min..max`.
pub fn checkedSubDays(self: Date, days: i32) error{OutOfRange}!Date {
    const total: i64 = @as(i64, self.toUnixEpochDay()) - days;
    if (total < calendar.min_epoch_day or total > calendar.max_epoch_day) {
        return error.OutOfRange;
    }
    const ymd = calendar.civilFromDays(@intCast(total));
    return .{ .year = ymd.year, .month = ymd.month, .day = ymd.day };
}

/// The next day, or `error.OutOfRange` at `max`.
pub fn tomorrow(self: Date) error{OutOfRange}!Date {
    return self.checkedAddDays(1);
}

/// The previous day, or `error.OutOfRange` at `min`.
pub fn yesterday(self: Date) error{OutOfRange}!Date {
    return self.checkedSubDays(1);
}

/// Days from this date forward to `other`.
pub fn until(self: Date, other: Date) i32 {
    return other.toUnixEpochDay() - self.toUnixEpochDay();
}

/// Days from `other` forward to this date.
pub fn since(self: Date, other: Date) i32 {
    return self.toUnixEpochDay() - other.toUnixEpochDay();
}

/// The ISO 8601 week date for this date. Ben Joffe's standalone YMD to ISO
/// week date algorithm: https://www.benjoffe.com/fast-iso-week-date#standalone
pub fn toIsoWeekDate(self: Date) IsoWeekDate {
    const d_step: u32 = 9363;
    const w_step: u32 = 1256;
    const y_step: u32 = 3_419_559;
    const cy_step: u32 = 46_811;
    const cw_step: u32 = 898;
    const p_offset: u32 = 76_776;
    const pw_offset: u32 = 9_689;
    const jof: u32 = @intFromBool(self.month <= 2);
    const yrs: i32 = @as(i32, self.year) - @as(i32, @intCast(jof));
    const cen: i32 = calendar.floorDiv100(yrs);
    const coe: u32 = @as(u32, @bitCast(cen)) & 3;
    const doy: u32 = @as(u32, self.month) * 489 / 16 + self.day;
    const cwp: u32 = if (jof == 1)
        p_offset + 276 * d_step
    else
        p_offset -% (91 * d_step);
    const n0: u32 = @as(u32, @bitCast(yrs)) *% y_step -%
        @as(u32, @bitCast(cen)) *% (y_step * 100);
    const n1: u32 = n0 +% doy *% d_step +% coe *% cy_step +% cwp;
    const wc: u32 = n1 / 65536;
    const wf: u32 = n1 % 65536;
    const n2: u32 = wc *% w_step -% coe *% cw_step +% pw_offset;
    const yc: u32 = n2 / 65536;
    const yf: u32 = n2 % 65536;
    const iso_year: i16 = @intCast(cen * 100 + @as(i32, @intCast(yc)));
    const week: u8 = @intCast(yf / w_step + 1);
    const weekday_offset: u8 = @intCast(wf / d_step);
    return .{
        .year = iso_year,
        .week = week,
        .weekday = @fromBackingInt(weekday_offset),
    };
}

/// Add a span. Years and months clamp the day to the month end; the
/// time-only portion is truncated to whole civil days.
pub fn checkedAdd(self: Date, span: Span) error{ OutOfRange, InvalidSpan }!Date {
    try span.validate();
    if (span.isZero()) return self;
    const months_i128: i128 = @as(i128, span.years) * 12 + span.months;
    const total_month: i128 = @as(i128, self.year) * 12 + (self.month - 1) + months_i128;
    const year_i128 = @divFloor(total_month, 12);
    if (year_i128 < -9999 or year_i128 > 9999) return error.OutOfRange;
    const year: i16 = @intCast(year_i128);
    const month: u8 = @intCast(@mod(total_month, 12) + 1);
    const day: u8 = @min(self.day, calendar.daysInMonth(year, month));
    const date: Date = .{ .year = year, .month = month, .day = day };

    const time_ns: i128 = @as(i128, span.hours) * 3600 * 1_000_000_000 +
        @as(i128, span.minutes) * 60 * 1_000_000_000 +
        @as(i128, span.seconds) * 1_000_000_000 +
        @as(i128, span.milliseconds) * 1_000_000 +
        @as(i128, span.microseconds) * 1_000 +
        span.nanoseconds;
    const secs = @divTrunc(time_ns, 1_000_000_000);
    const time_days = @divTrunc(secs, 86_400);
    const day_offset: i128 = @as(i128, span.weeks) * 7 + span.days + time_days;
    const total_day: i128 = @as(i128, date.toUnixEpochDay()) + day_offset;
    if (total_day < calendar.min_epoch_day or total_day > calendar.max_epoch_day) {
        return error.OutOfRange;
    }
    return fromUnixEpochDay(@intCast(total_day)) catch return error.OutOfRange;
}

pub fn checkedSub(self: Date, span: Span) error{ OutOfRange, InvalidSpan }!Date {
    const negated = try span.checkedNeg();
    return self.checkedAdd(negated);
}

/// Add an exact duration, using only its whole days.
pub fn checkedAddDuration(self: Date, duration: SignedDuration) error{OutOfRange}!Date {
    const days = @divTrunc(duration.asSeconds(), 86_400);
    const total: i128 = @as(i128, self.toUnixEpochDay()) + days;
    if (total < calendar.min_epoch_day or total > calendar.max_epoch_day) {
        return error.OutOfRange;
    }
    return fromUnixEpochDay(@intCast(total)) catch return error.OutOfRange;
}

pub fn checkedSubDuration(self: Date, duration: SignedDuration) error{OutOfRange}!Date {
    const negated = duration.checkedNeg() catch return error.OutOfRange;
    return self.checkedAddDuration(negated);
}

/// Difference from this date to `other`, using units up to `largest`.
pub fn untilSpan(self: Date, other: Date, largest: Unit) error{ InvalidUnit, OutOfRange }!Span {
    if (@backingInt(largest) < @backingInt(Unit.day)) return error.InvalidUnit;
    if (self.year == other.year and self.month == other.month and self.day == other.day) return .{};
    if (largest == .day or largest == .week) {
        var days: i32 = other.toUnixEpochDay() - self.toUnixEpochDay();
        var weeks: i32 = 0;
        if (largest == .week) {
            weeks = @divTrunc(days, 7);
            days = @rem(days, 7);
        }
        return .{ .weeks = weeks, .days = days };
    }
    return dateUntilMonths(self, other, largest);
}

/// Difference from `other` to this date, using units up to `largest`.
pub fn sinceSpan(self: Date, other: Date, largest: Unit) error{ InvalidUnit, OutOfRange }!Span {
    return other.untilSpan(self, largest);
}

fn dateUntilMonths(d1: Date, d2: Date, largest: Unit) Span {
    var year2: i32 = d2.year;
    var month2: i32 = d2.month;
    const year1: i32 = d1.year;
    const month1: i32 = d1.month;
    var years: i32 = year2 - year1;
    var months: i32 = month2 - month1;
    var days: i32 = @as(i32, d2.day) - @as(i32, d1.day);
    if (years != 0 or months != 0) {
        const sign: i32 = if (years != 0) signOfInt(years) else signOfInt(months);
        var days_in_month2: i32 = d2.daysInMonth();
        var day_correct: i32 = 0;
        if (days != 0 and signOfInt(days) != sign) {
            const ym = addMonthsYm(year2, month2, -sign);
            year2 = ym.year;
            month2 = ym.month;
            years = year2 - year1;
            months = month2 - month1;
            const original = days_in_month2;
            days_in_month2 = calendar.daysInMonth(@intCast(year2), @intCast(month2));
            day_correct = if (sign < 0) -original else days_in_month2;
        }
        const day0_trunc = @min(@as(i32, d1.day), days_in_month2);
        days = @as(i32, d2.day) - day0_trunc + day_correct;
        if (years != 0) {
            months = month2 - month1;
            if (months != 0 and signOfInt(months) != sign) {
                year2 -= sign;
                years = year2 - year1;
                months = month2 - month1 + sign * 12;
            }
        }
    }
    if (largest == .month and years != 0) {
        months += years * 12;
        years = 0;
    }
    return .{ .years = years, .months = months, .days = days };
}

fn addMonthsYm(year: i32, month: i32, delta: i32) struct { year: i32, month: i32 } {
    const total = @as(i64, year) * 12 + (month - 1) + delta;
    return .{
        .year = @intCast(@divFloor(total, 12)),
        .month = @intCast(@mod(total, 12) + 1),
    };
}

fn signOfInt(value: i32) i32 {
    if (value > 0) return 1;
    if (value < 0) return -1;
    return 0;
}

/// The Gregorian date for an ISO week date.
pub fn fromIsoWeekDate(weekdate: IsoWeekDate) Date {
    return weekdate.toDate();
}

fn isoWeekDateReference(date: Date) IsoWeekDate {
    const doy: i32 = date.dayOfYear();
    const weekday_value = date.weekday();
    const weekday_index: i32 = weekday_value.toMondayZeroOffset();
    const thursday: i32 = doy + 3 - weekday_index;
    const week: i32 = @divTrunc(thursday + 6, 7);
    if (week >= 1 and week <= 52) {
        return .{ .year = date.year, .week = @intCast(week), .weekday = weekday_value };
    }
    if (week == 0) {
        const prev: i16 = date.year - 1;
        const prev_week: u8 = if (calendar.isLongIsoWeekYear(prev)) 53 else 52;
        return .{ .year = prev, .week = prev_week, .weekday = weekday_value };
    }
    if (week == 53 and calendar.isLongIsoWeekYear(date.year)) {
        return .{ .year = date.year, .week = 53, .weekday = weekday_value };
    }
    return .{ .year = date.year + 1, .week = 1, .weekday = weekday_value };
}

test "epoch day bounds" {
    try testing.expectEqual(@as(i32, -4371587), calendar.min_epoch_day);
    try testing.expectEqual(@as(i32, 2932896), calendar.max_epoch_day);
    try testing.expectEqual(calendar.min_epoch_day, Date.min.toUnixEpochDay());
    try testing.expectEqual(calendar.max_epoch_day, Date.max.toUnixEpochDay());
    try testing.expectEqual(@as(i32, 7_304_483), Date.max.since(Date.min));
}

test "init validates fields" {
    try testing.expectError(error.InvalidYear, Date.init(-10000, 1, 1));
    try testing.expectError(error.InvalidYear, Date.init(10000, 1, 1));
    try testing.expectError(error.InvalidMonth, Date.init(2024, 0, 1));
    try testing.expectError(error.InvalidMonth, Date.init(2024, 13, 1));
    try testing.expectError(error.InvalidDay, Date.init(2024, 2, 30));
    try testing.expectError(error.InvalidDay, Date.init(2023, 2, 29));
    try testing.expectError(error.InvalidDay, Date.init(2024, 4, 31));
    try testing.expectEqual(@as(u8, 29), (try Date.init(2024, 2, 29)).day);
}

test "leap years" {
    const leaps = [_]i16{ -400, -104, -4, 0, 1904, 2000, 2004, 2024 };
    const common = [_]i16{ -401, -100, -1, 1900, 1999, 2001, 2002, 2023, 2100 };
    for (leaps) |year| try testing.expect(calendar.isLeapYear(year));
    for (common) |year| try testing.expect(!calendar.isLeapYear(year));
}

test "weekdays" {
    try testing.expectEqual(Weekday.thursday, (try Date.init(1970, 1, 1)).weekday());
    try testing.expectEqual(Weekday.monday, Date.min.weekday());
    try testing.expectEqual(Weekday.friday, Date.max.weekday());
    try testing.expectEqual(Weekday.saturday, (try Date.init(2026, 2, 14)).weekday());
    try testing.expectEqual(Weekday.sunday, (try Date.init(2026, 2, 15)).weekday());
    try testing.expectEqual(Weekday.monday, (try Date.init(2026, 2, 16)).weekday());
}

test "day of year" {
    try testing.expectEqual(@as(u16, 1), (try Date.init(2024, 1, 1)).dayOfYear());
    try testing.expectEqual(@as(u16, 60), (try Date.init(2024, 2, 29)).dayOfYear());
    try testing.expectEqual(@as(u16, 61), (try Date.init(2024, 3, 1)).dayOfYear());
    try testing.expectEqual(@as(u16, 60), (try Date.init(2023, 3, 1)).dayOfYear());
    try testing.expectEqual(@as(u16, 365), Date.max.dayOfYear());
}

test "month and year helpers" {
    const d: Date = try .init(2024, 2, 10);
    try testing.expectEqual(@as(u8, 29), d.daysInMonth());
    try testing.expectEqual(@as(u16, 366), d.daysInYear());
    try testing.expect(d.inLeapYear());
    try testing.expectEqual(Date{ .year = 2024, .month = 2, .day = 1 }, d.firstOfMonth());
    try testing.expectEqual(Date{ .year = 2024, .month = 2, .day = 29 }, d.lastOfMonth());
}

test "day arithmetic and bounds" {
    const leap_day: Date = try .init(2024, 2, 28);
    try testing.expectEqual(@as(u8, 29), (try leap_day.checkedAddDays(1)).day);
    try testing.expectEqual(@as(u8, 28), (try (try Date.init(2023, 3, 1)).checkedSubDays(1)).day);
    try testing.expectEqual(
        @as(i16, 2024),
        (try (try Date.init(2023, 12, 31)).checkedAddDays(1)).year,
    );
    try testing.expectError(error.OutOfRange, Date.max.checkedAddDays(1));
    try testing.expectError(error.OutOfRange, Date.min.checkedSubDays(1));
    try testing.expectError(error.OutOfRange, Date.min.checkedAddDays(-2_147_483_648));
    try testing.expectEqual(
        @as(i32, 366),
        (try Date.init(2023, 7, 1)).until(try Date.init(2024, 7, 1)),
    );
    try testing.expectEqual(
        @as(i32, 366),
        (try Date.init(2024, 7, 1)).since(try Date.init(2023, 7, 1)),
    );
    try testing.expectEqual(
        @as(i32, -366),
        (try Date.init(2023, 7, 1)).since(try Date.init(2024, 7, 1)),
    );
}

test "unix epoch day round-trip across the full range" {
    var days: i32 = calendar.min_epoch_day;
    while (days <= calendar.max_epoch_day) : (days += 1) {
        const date: Date = try .fromUnixEpochDay(days);
        try testing.expectEqual(days, date.toUnixEpochDay());
    }
    try testing.expectError(error.OutOfRange, Date.fromUnixEpochDay(calendar.min_epoch_day - 1));
    try testing.expectError(error.OutOfRange, Date.fromUnixEpochDay(calendar.max_epoch_day + 1));
}

test "ISO week date round-trip across the full range" {
    var days: i32 = calendar.min_epoch_day;
    while (days <= calendar.max_epoch_day) : (days += 97) {
        const date: Date = try .fromUnixEpochDay(days);
        const iso = date.toIsoWeekDate();
        try testing.expectEqual(date, iso.toDate());
    }
}

test "Joffe ISO week conversion matches the day-of-year reference" {
    const start = calendar.daysFromCivil(1800, 1, 1);
    const end = calendar.daysFromCivil(2200, 1, 1);
    var day: i32 = start;
    while (day < end) : (day += 1) {
        const date: Date = try .fromUnixEpochDay(day);
        try testing.expectEqual(isoWeekDateReference(date), date.toIsoWeekDate());
    }

    const extremes = [_]Date{
        Date.min,
        Date.max,
        try .init(-9999, 12, 31),
        try .init(-400, 2, 29),
        try .init(-1, 12, 31),
        try .init(0, 1, 1),
        try .init(0, 2, 29),
        try .init(1, 1, 1),
        try .init(2024, 12, 31),
        try .init(9999, 1, 1),
    };
    for (extremes) |date| {
        try testing.expectEqual(isoWeekDateReference(date), date.toIsoWeekDate());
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
        try testing.expectEqual(isoWeekDateReference(date), date.toIsoWeekDate());
    }
}

test "known ISO week boundaries" {
    // 2021-01-01 is 2020-W53-5; 2021 is a short year; 2024-12-31 is 2025-W01-2.
    const d: Date = try .init(2021, 1, 1);
    const iso = d.toIsoWeekDate();
    try testing.expectEqual(@as(i16, 2020), iso.year);
    try testing.expectEqual(@as(u8, 53), iso.week);
    try testing.expectEqual(Weekday.friday, iso.weekday);
    try testing.expectEqual(d, iso.toDate());

    const jan1_2024: Date = try .init(2024, 1, 1);
    const iso24 = jan1_2024.toIsoWeekDate();
    try testing.expectEqual(@as(i16, 2024), iso24.year);
    try testing.expectEqual(@as(u8, 1), iso24.week);
    try testing.expectEqual(Weekday.monday, iso24.weekday);

    const dec31_2024: Date = try .init(2024, 12, 31);
    const iso_end = dec31_2024.toIsoWeekDate();
    try testing.expectEqual(@as(i16, 2025), iso_end.year);
    try testing.expectEqual(@as(u8, 1), iso_end.week);
    try testing.expectEqual(Weekday.tuesday, iso_end.weekday);
    try testing.expectEqual(dec31_2024, iso_end.toDate());

    try testing.expect(calendar.isLongIsoWeekYear(2020));
    try testing.expect(!calendar.isLongIsoWeekYear(2021));
    try testing.expectEqual(@as(u8, 53), (try Date.init(2020, 1, 1)).toIsoWeekDate().weeksInYear());
}
