//! Pure proleptic Gregorian calendar math.

const std = @import("std");
const debug = std.debug;
const Random = std.Random;
const testing = std.testing;
const builtin = @import("builtin");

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
/// Ben Joffe's fuzzy-century test: https://www.benjoffe.com/fast-leap-year
pub fn isLeapYear(year: i16) bool {
    const cen_mul: u32 = (1 << 32) / 100 + 1;
    const cen_cutoff: u32 = cen_mul * 4;
    const cen_bias: u32 = cen_mul / 2 * 100;
    const bits: u32 = @bitCast(@as(i32, year));
    const low: u32 = (bits +% cen_bias) *% cen_mul;
    const mask: u32 = if (low < cen_cutoff) 15 else 3;
    return (bits & mask) == 0;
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

/// Days since 1970-01-01 for a valid civil date. Ben Joffe's overflow-safe
/// inverse of the fast date algorithm:
/// https://www.benjoffe.com/fast-date#inverse
pub fn daysFromCivil(year: i16, month: u8, day: u8) i32 {
    // S = 14700 covers the signed 32-bit output range in the article.
    const year_shift: i32 = 400 * 14_700;
    const rata_shift: u32 = 719_468 + 146_097 * 14_700 + 1;
    const bump: u32 = @intFromBool(month <= 2);
    const shifted: i32 = @as(i32, year) + year_shift - @as(i32, @intCast(bump));
    const yrs: u32 = @intCast(shifted);
    const cen: u32 = yrs / 100;
    const phase: i32 = if (bump == 1) 8829 else -2919;
    const y_days: u32 = yrs * 365 + yrs / 4 - cen + cen / 4;
    const m_days: u32 = @intCast(@divFloor(979 * @as(i32, month) + phase, 32));
    const days: u32 = y_days + m_days + day -% rata_shift;
    return @bitCast(days);
}

/// Civil date for a Unix epoch day in `min_epoch_day..=max_epoch_day`.
/// Ben Joffe's very fast 64-bit date algorithm:
/// https://www.benjoffe.com/fast-date-64
pub fn civilFromDays(days: i32) Ymd {
    debug.assert(days >= min_epoch_day);
    debug.assert(days <= max_epoch_day);
    const scale: u64 = if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .arm) 1 else 32;
    return civilFromDaysScaled(scale, days);
}

fn civilFromDaysScaled(comptime scale: u64, days: i32) Ymd {
    const eras: u64 = 4_726_498_270;
    const d_shift: i64 = 146_097 * @as(i64, @intCast(eras)) - 719_469;
    const y_shift: u64 = 400 * eras - 1;
    const c1: u64 = 505_054_698_555_331;
    const c2: u64 = 50_504_432_782_230_121;
    const c3: u64 = 8_619_973_866_219_416 * 32 / scale;
    const rev: u64 = @intCast(d_shift - @as(i64, days));
    const cen: u64 = @truncate(@as(u128, rev) * c1 >> 64);
    const jul: u64 = rev + cen - cen / 4;
    const num: u128 = @as(u128, jul) * c2;
    const high_year: u64 = @truncate(num >> 64);
    const yrs: u64 = y_shift -% high_year;
    const low: u64 = @truncate(num);
    const ypt: u64 = @truncate(@as(u128, 24_451 * scale) * low >> 64);
    const year_bits: i64 = @bitCast(yrs);

    if (scale == 1) {
        const shift: u64 = 30_556 * scale;
        const n: u64 = (yrs % 4) * (16 * scale) + shift - ypt;
        const m: u64 = n / (2048 * scale);
        const bump: u64 = @intFromBool(m > 12);
        const month: u64 = if (m > 12) m - 12 else m;
        const day0: u64 = @truncate(@as(u128, n % (2048 * scale)) * c3 >> 64);
        return .{
            .year = @intCast(year_bits + @as(i64, @intCast(bump))),
            .month = @intCast(month),
            .day = @intCast(day0 + 1),
        };
    }

    const bump: u64 = @intFromBool(ypt < 3952 * scale);
    const shift: u64 = if (bump == 1) 5980 * scale else 30_556 * scale;
    const n: u64 = (yrs % 4) * (16 * scale) + shift - ypt;
    const m: u64 = n / (2048 * scale);
    const day0: u64 = @truncate(@as(u128, n % (2048 * scale)) * c3 >> 64);
    return .{
        .year = @intCast(year_bits + @as(i64, @intCast(bump))),
        .month = @intCast(m),
        .day = @intCast(day0 + 1),
    };
}

/// Monday-zero weekday index, `0..=6`, for a Unix epoch day.
/// Ben Joffe's 32-bit restricted-range weekday algorithm, ISO rotation:
/// https://www.benjoffe.com/fast-day-of-week
pub fn weekdayIndex(days: i32) u8 {
    const multiplier: u32 = (1 << 32) / 7 + 1;
    const rotation: u32 = 0x90000000;
    const bits: u32 = @bitCast(days);
    const iso = (bits *% multiplier +% rotation) >> 29;
    return @intCast(iso - 1);
}

/// Whether `year` has 53 ISO weeks. Ben Joffe's fast ISO week year length:
/// https://www.benjoffe.com/fast-iso-week-date#weeks-in-year
pub fn isLongIsoWeekYear(year: i16) bool {
    const y_step: i32 = 0x2DA0;
    const c_step: i32 = 0xE480;
    const cen: i32 = floorDiv100(year);
    const c: i32 = cen + 8 * (cen >> 2) + 126;
    const value: i32 = @as(i32, year) * y_step + c * c_step;
    const phase: u16 = @truncate(@as(u32, @bitCast(value)));
    return phase < @as(u16, @intCast(y_step));
}

/// Signed floor division by 100 using Ben Joffe's Robison constants:
/// https://www.benjoffe.com/fast-floordiv#robison=i32_100
pub fn floorDiv100(value: i32) i32 {
    const a: i64 = 1_374_389_535;
    const b: i64 = 687_144_960;
    return @intCast((@as(i64, value) * a + b) >> 37);
}

/// Howard Hinnant's days-from-civil, kept as the test reference for the
/// Joffe conversion. Not used in the library.
fn hinnantDaysFromCivil(year: i16, month: u8, day: u8) i32 {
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

/// Howard Hinnant's civil-from-days, kept as the test reference for the
/// Joffe conversion. Not used in the library.
fn hinnantCivilFromDays(days: i32) Ymd {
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

fn checkDayAgainstReference(day: i32) !void {
    const want = hinnantCivilFromDays(day);
    try testing.expectEqual(want, civilFromDays(day));
    try testing.expectEqual(want, civilFromDaysScaled(1, day));
    try testing.expectEqual(want, civilFromDaysScaled(32, day));
    try testing.expectEqual(day, daysFromCivil(want.year, want.month, want.day));
    try testing.expectEqual(day, hinnantDaysFromCivil(want.year, want.month, want.day));
    try testing.expectEqual(@as(u8, @intCast(@mod(day + 3, 7))), weekdayIndex(day));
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

test "Joffe date conversion matches Hinnant reference over centuries" {
    const start = hinnantDaysFromCivil(1600, 1, 1);
    const end = hinnantDaysFromCivil(2400, 1, 1);
    var day: i32 = start;
    while (day < end) : (day += 1) {
        try checkDayAgainstReference(day);
    }
}

test "Joffe date conversion matches extremes and random days" {
    const extremes = [_]i32{
        min_epoch_day,
        min_epoch_day + 1,
        min_epoch_day + 365,
        max_epoch_day - 365,
        max_epoch_day - 1,
        max_epoch_day,
        hinnantDaysFromCivil(-9999, 12, 31),
        hinnantDaysFromCivil(-400, 2, 29),
        hinnantDaysFromCivil(-1, 12, 31),
        hinnantDaysFromCivil(0, 1, 1),
        hinnantDaysFromCivil(0, 2, 29),
        hinnantDaysFromCivil(1, 1, 1),
        hinnantDaysFromCivil(1582, 10, 15),
        hinnantDaysFromCivil(1900, 2, 28),
        hinnantDaysFromCivil(1900, 3, 1),
        hinnantDaysFromCivil(1970, 1, 1),
        hinnantDaysFromCivil(2000, 2, 29),
        hinnantDaysFromCivil(2024, 2, 29),
        hinnantDaysFromCivil(9999, 12, 31),
    };
    for (extremes) |day| try checkDayAgainstReference(day);

    var prng: Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    var i: u32 = 0;
    while (i < 20_000) : (i += 1) {
        const day = random.intRangeAtMost(i32, min_epoch_day, max_epoch_day);
        try checkDayAgainstReference(day);
        const year = random.intRangeAtMost(i16, -9999, 9999);
        const month = random.intRangeAtMost(u8, 1, 12);
        const day_of_month = random.intRangeAtMost(u8, 1, daysInMonth(year, month));
        try testing.expectEqual(
            hinnantDaysFromCivil(year, month, day_of_month),
            daysFromCivil(year, month, day_of_month),
        );
    }
}

test "Joffe leap year matches the textbook rule across the full range" {
    var raw_year: i32 = -9999;
    while (raw_year <= 9999) : (raw_year += 1) {
        const year: i16 = @intCast(raw_year);
        const want = @mod(raw_year, 4) == 0 and
            (@mod(raw_year, 100) != 0 or @mod(raw_year, 400) == 0);
        try testing.expectEqual(want, isLeapYear(year));
    }
}

test "Joffe ISO week year length matches the reference across the full range" {
    var raw_year: i32 = -9999;
    while (raw_year <= 9999) : (raw_year += 1) {
        const year: i16 = @intCast(raw_year);
        const last = hinnantDaysFromCivil(year, 12, 31);
        const index: u8 = @intCast(@mod(last + 3, 7));
        const leap = @mod(raw_year, 4) == 0 and
            (@mod(raw_year, 100) != 0 or @mod(raw_year, 400) == 0);
        const want = index == 3 or (leap and index == 4);
        try testing.expectEqual(want, isLongIsoWeekYear(year));
    }
}
