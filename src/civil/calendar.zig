//! Pure proleptic Gregorian calendar math.

const std = @import("std");
const testing = std.testing;

/// Smallest Unix epoch day in the supported `Date` range.
pub const min_epoch_day: i32 = daysFromCivil(-9999, 1, 1);
/// Largest Unix epoch day in the supported `Date` range.
pub const max_epoch_day: i32 = daysFromCivil(9999, 12, 31);

/// A year, month, and day before validation or type wrapping.
pub const Ymd = struct {
    year: i16,
    month: u8,
    day: u8,
};

/// Whether `year` is a leap year in the proleptic Gregorian calendar.
pub fn isLeapYear(year: i16) bool {
    return @mod(year, 4) == 0 and (@mod(year, 100) != 0 or @mod(year, 400) == 0);
}

/// Number of days in `month` of `year`, or 0 for an invalid month.
pub fn daysInMonth(year: i16, month: u8) u8 {
    return switch (month) {
        2 => if (isLeapYear(year)) 29 else 28,
        4, 6, 9, 11 => 30,
        1, 3, 5, 7, 8, 10, 12 => 31,
        else => 0,
    };
}

/// Day of the year, `1..=366`.
pub fn dayOfYear(year: i16, month: u8, day: u8) u16 {
    const cumulative = [12]u16{ 0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334 };
    const leap: u16 = if (month > 2 and isLeapYear(year)) 1 else 0;
    return cumulative[month - 1] + leap + day;
}

/// Days since 1970-01-01 for a valid civil date. Howard Hinnant's
/// days-from-civil algorithm, with floor division so negative years work.
pub fn daysFromCivil(year: i16, month: u8, day: u8) i32 {
    const m: i64 = month;
    const y: i64 = @as(i64, year) - @as(i64, if (m <= 2) 1 else 0);
    const era: i64 = @divFloor(y, 400);
    const yoe: i64 = y - era * 400;
    const mp: i64 = m + (if (m > 2) @as(i64, -3) else 9);
    const doy: i64 = @divTrunc(153 * mp + 2, 5) + @as(i64, day) - 1;
    const doe: i64 = yoe * 365 + @divTrunc(yoe, 4) - @divTrunc(yoe, 100) + doy;
    const days: i64 = era * 146097 + doe - 719468;
    return @intCast(days);
}

/// Civil date for a Unix epoch day in `min_epoch_day..=max_epoch_day`.
pub fn civilFromDays(days: i32) Ymd {
    std.debug.assert(days >= min_epoch_day);
    std.debug.assert(days <= max_epoch_day);
    const z: i64 = @as(i64, days) + 719468;
    const era: i64 = @divFloor(z, 146097);
    const doe: i64 = z - era * 146097;
    const yoe: i64 = @divTrunc(
        doe - @divTrunc(doe, 1460) + @divTrunc(doe, 36524) - @divTrunc(doe, 146096),
        365,
    );
    const y: i64 = yoe + era * 400;
    const doy: i64 = doe - (365 * yoe + @divTrunc(yoe, 4) - @divTrunc(yoe, 100));
    const mp: i64 = @divTrunc(5 * doy + 2, 153);
    const d: i64 = doy - @divTrunc(153 * mp + 2, 5) + 1;
    const m: i64 = mp + (if (mp < 10) @as(i64, 3) else @as(i64, -9));
    const y_final: i64 = y + (if (m <= 2) @as(i64, 1) else @as(i64, 0));
    return .{
        .year = @intCast(y_final),
        .month = @intCast(m),
        .day = @intCast(d),
    };
}

/// Monday-zero weekday index, `0..=6`, for a Unix epoch day.
/// 1970-01-01 was a Thursday.
pub fn weekdayIndex(days: i32) u8 {
    return @intCast(@mod(days + 3, 7));
}

/// Whether `year` has 53 ISO weeks.
pub fn isLongIsoWeekYear(year: i16) bool {
    const last = daysFromCivil(year, 12, 31);
    const index = weekdayIndex(last);
    // A year is long when it ends on Thursday, or on Friday in a leap year.
    return index == 3 or (isLeapYear(year) and index == 4);
}

test "epoch day bounds" {
    try testing.expectEqual(@as(i32, -4371587), min_epoch_day);
    try testing.expectEqual(@as(i32, 2932896), max_epoch_day);
    try testing.expectEqual(@as(i32, 0), daysFromCivil(1970, 1, 1));
    try testing.expectEqual(@as(i32, -719528), daysFromCivil(0, 1, 1));
    try testing.expectEqual(@as(i32, 7_304_483), max_epoch_day - min_epoch_day);
}

test "civil from days round-trips known dates" {
    try testing.expectEqual(Ymd{ .year = 1970, .month = 1, .day = 1 }, civilFromDays(0));
    try testing.expectEqual(Ymd{ .year = 0, .month = 1, .day = 1 }, civilFromDays(-719528));
    try testing.expectEqual(
        Ymd{ .year = -9999, .month = 1, .day = 1 },
        civilFromDays(min_epoch_day),
    );
    try testing.expectEqual(
        Ymd{ .year = 9999, .month = 12, .day = 31 },
        civilFromDays(max_epoch_day),
    );
}

test "weekday indices" {
    try testing.expectEqual(@as(u8, 3), weekdayIndex(0)); // Thursday
    try testing.expectEqual(@as(u8, 0), weekdayIndex(min_epoch_day)); // Monday
    try testing.expectEqual(@as(u8, 4), weekdayIndex(max_epoch_day)); // Friday
}
