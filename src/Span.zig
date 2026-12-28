//! A span of time as a bag of calendar and clock units.

const std = @import("std");
const testing = std.testing;

const Date = @import("civil/Date.zig");
const DateTime = @import("civil/DateTime.zig");
const RoundMode = @import("round_mode.zig").RoundMode;
const SignedDuration = @import("SignedDuration.zig");
const Unit = @import("unit.zig").Unit;

const Span = @This();

pub const Error = error{
    OutOfRange,
    InvalidSpan,
    InvalidUnit,
    RelativeRequired,
    InvalidIncrement,
};

/// How to interpret calendar units. Civil days are 24 hours long.
pub const Relative = union(enum) {
    date: Date,
    datetime: DateTime,
    days_are_24_hours: void,
};

pub const AddOptions = struct { relative: ?Relative = null };
pub const TotalOptions = struct { relative: ?Relative = null };
pub const DurationOptions = struct { relative: ?Relative = null };

pub const RoundOptions = struct {
    largest: ?Unit = null,
    smallest: Unit = .nanosecond,
    mode: RoundMode = .halfExpand,
    increment: i64 = 1,
    relative: ?Relative = null,
};

years: i64 = 0,
months: i64 = 0,
weeks: i64 = 0,
days: i64 = 0,
hours: i64 = 0,
minutes: i64 = 0,
seconds: i64 = 0,
milliseconds: i64 = 0,
microseconds: i64 = 0,
nanoseconds: i64 = 0,

pub const zero: Span = .{};

const ns_per_second: i128 = 1_000_000_000;
const ns_per_minute: i128 = 60 * ns_per_second;
const ns_per_hour: i128 = 3600 * ns_per_second;
const ns_per_day: i128 = 86_400 * ns_per_second;
const ns_per_week: i128 = 7 * ns_per_day;

pub fn isZero(self: Span) bool {
    return self.years == 0 and self.months == 0 and self.weeks == 0 and self.days == 0 and
        self.hours == 0 and self.minutes == 0 and self.seconds == 0 and
        self.milliseconds == 0 and self.microseconds == 0 and self.nanoseconds == 0;
}

pub fn validate(self: Span) error{InvalidSpan}!void {
    var positive = false;
    var negative = false;
    inline for (.{
        self.years,        self.months,      self.weeks,   self.days,
        self.hours,        self.minutes,     self.seconds, self.milliseconds,
        self.microseconds, self.nanoseconds,
    }) |value| {
        if (value > 0) positive = true;
        if (value < 0) negative = true;
    }
    if (positive and negative) return error.InvalidSpan;
}

pub fn signum(self: Span) i8 {
    inline for (.{
        self.years,        self.months,      self.weeks,   self.days,
        self.hours,        self.minutes,     self.seconds, self.milliseconds,
        self.microseconds, self.nanoseconds,
    }) |value| {
        if (value > 0) return 1;
        if (value < 0) return -1;
    }
    return 0;
}

pub fn largestUnit(self: Span) ?Unit {
    const units = [_]Unit{
        .year,
        .month,
        .week,
        .day,
        .hour,
        .minute,
        .second,
        .millisecond,
        .microsecond,
        .nanosecond,
    };
    const values = [_]i64{
        self.years,
        self.months,
        self.weeks,
        self.days,
        self.hours,
        self.minutes,
        self.seconds,
        self.milliseconds,
        self.microseconds,
        self.nanoseconds,
    };
    for (units, values) |unit, value| {
        if (value != 0) return unit;
    }
    return null;
}

pub fn onlyCalendar(self: Span) Span {
    return .{
        .years = self.years,
        .months = self.months,
        .weeks = self.weeks,
        .days = self.days,
    };
}

pub fn onlyTime(self: Span) Span {
    return .{
        .hours = self.hours,
        .minutes = self.minutes,
        .seconds = self.seconds,
        .milliseconds = self.milliseconds,
        .microseconds = self.microseconds,
        .nanoseconds = self.nanoseconds,
    };
}

pub fn eql(self: Span, other: Span) bool {
    return self.years == other.years and self.months == other.months and
        self.weeks == other.weeks and self.days == other.days and
        self.hours == other.hours and self.minutes == other.minutes and
        self.seconds == other.seconds and self.milliseconds == other.milliseconds and
        self.microseconds == other.microseconds and self.nanoseconds == other.nanoseconds;
}

pub fn checkedNeg(self: Span) error{ OutOfRange, InvalidSpan }!Span {
    try self.validate();
    return .{
        .years = try negateField(self.years),
        .months = try negateField(self.months),
        .weeks = try negateField(self.weeks),
        .days = try negateField(self.days),
        .hours = try negateField(self.hours),
        .minutes = try negateField(self.minutes),
        .seconds = try negateField(self.seconds),
        .milliseconds = try negateField(self.milliseconds),
        .microseconds = try negateField(self.microseconds),
        .nanoseconds = try negateField(self.nanoseconds),
    };
}

pub fn checkedMul(self: Span, factor: i64) error{ OutOfRange, InvalidSpan }!Span {
    try self.validate();
    if (factor == 0) return .{};
    return .{
        .years = try mulField(self.years, factor),
        .months = try mulField(self.months, factor),
        .weeks = try mulField(self.weeks, factor),
        .days = try mulField(self.days, factor),
        .hours = try mulField(self.hours, factor),
        .minutes = try mulField(self.minutes, factor),
        .seconds = try mulField(self.seconds, factor),
        .milliseconds = try mulField(self.milliseconds, factor),
        .microseconds = try mulField(self.microseconds, factor),
        .nanoseconds = try mulField(self.nanoseconds, factor),
    };
}

pub fn checkedAdd(self: Span, other: Span, options: AddOptions) Error!Span {
    try self.validate();
    try other.validate();
    const max_unit = maxUnit(
        self.largestUnit() orelse .nanosecond,
        other.largestUnit() orelse .nanosecond,
    );
    if (!max_unit.isCalendar()) {
        return fromInvariantNs(max_unit, self.fixedNs() + other.fixedNs());
    }
    const relative = options.relative orelse return error.RelativeRequired;
    switch (relative) {
        .days_are_24_hours => {
            if (max_unit == .month or max_unit == .year) return error.RelativeRequired;
            if (self.years != 0 or self.months != 0 or other.years != 0 or other.months != 0) {
                return error.RelativeRequired;
            }
            return fromInvariantNs(max_unit, self.fixedNs() + other.fixedNs());
        },
        .date, .datetime => {
            const start = relativeDateTime(relative);
            const mid = try start.checkedAdd(self);
            const end = try mid.checkedAdd(other);
            return start.until(end, max_unit);
        },
    }
}

pub fn checkedSub(self: Span, other: Span, options: AddOptions) Error!Span {
    const negated = try other.checkedNeg();
    return self.checkedAdd(negated, options);
}

pub fn toDuration(self: Span, options: DurationOptions) Error!SignedDuration {
    try self.validate();
    if (self.isZero()) return .zero;
    const largest = self.largestUnit().?;
    if (!largest.isCalendar()) {
        return signedFromNs(self.fixedNs());
    }
    const relative = options.relative orelse return error.RelativeRequired;
    switch (relative) {
        .days_are_24_hours => {
            if (self.years != 0 or self.months != 0) return error.RelativeRequired;
            return signedFromNs(self.fixedNs());
        },
        .date, .datetime => {
            const start = relativeDateTime(relative);
            const end = try start.checkedAdd(self);
            return signedFromNs(civilNs(end) - civilNs(start));
        },
    }
}

pub fn total(self: Span, unit: Unit, options: TotalOptions) Error!f64 {
    try self.validate();
    const largest = self.largestUnit() orelse .nanosecond;
    const max_unit = maxUnit(unit, largest);
    if (!max_unit.isCalendar()) {
        const denom: f64 = @floatFromInt(unit.toNanoseconds().?);
        return @as(f64, @floatFromInt(self.fixedNs())) / denom;
    }
    const relative = options.relative orelse return error.RelativeRequired;
    switch (relative) {
        .days_are_24_hours => {
            if (unit == .month or unit == .year or self.years != 0 or self.months != 0) {
                return error.RelativeRequired;
            }
            if (self.isZero()) return 0.0;
            const denom: f64 = @floatFromInt(unit.toNanoseconds().?);
            return @as(f64, @floatFromInt(self.fixedNs())) / denom;
        },
        .date, .datetime => {
            if (self.isZero()) return 0.0;
            const start = relativeDateTime(relative);
            const end = try start.checkedAdd(self);
            const elapsed = civilNs(end) - civilNs(start);
            if (unit != .month and unit != .year) {
                const denom: f64 = @floatFromInt(unit.toNanoseconds().?);
                return @as(f64, @floatFromInt(elapsed)) / denom;
            }
            return totalCalendar(start, end, unit);
        },
    }
}

fn totalCalendar(start: DateTime, end: DateTime, unit: Unit) Error!f64 {
    const relspan = try start.until(end, unit);
    const sign = relspan.signum();
    if (sign == 0) return 0.0;
    var whole = relspan.withoutLower(unit);
    var value = getField(whole, unit);
    var r0 = civilNs(try start.checkedAdd(whole));
    var span1 = whole;
    setField(&span1, unit, try addField(value, sign));
    var r1 = civilNs(try start.checkedAdd(span1));
    const end_ns = civilNs(end);
    if (unit == .month and signOf(end_ns - r1) == sign) {
        value = try addField(value, sign);
        whole = relspan.withoutLower(unit);
        setField(&whole, unit, value);
        r0 = civilNs(try start.checkedAdd(whole));
        span1 = whole;
        setField(&span1, unit, try addField(value, sign));
        r1 = civilNs(try start.checkedAdd(span1));
    }
    const denom = r1 - r0;
    if (denom == 0) return error.OutOfRange;
    const numer = end_ns - r0;
    const fraction: f64 = @as(f64, @floatFromInt(numer)) / @as(f64, @floatFromInt(denom));
    return @as(f64, @floatFromInt(value)) + fraction * @as(f64, @floatFromInt(sign));
}

pub fn round(self: Span, options: RoundOptions) Error!Span {
    try self.validate();
    const smallest = options.smallest;
    const largest = options.largest orelse maxUnit(self.largestUnit() orelse .nanosecond, smallest);
    if (@backingInt(largest) < @backingInt(smallest)) return error.InvalidUnit;
    if (options.increment < 1 or options.increment > 1_000_000_000) {
        return error.InvalidIncrement;
    }
    const span_largest = self.largestUnit() orelse .nanosecond;
    const max_used = maxUnit(largest, span_largest);
    if (!max_used.isCalendar()) {
        const step: i128 = smallest.toNanoseconds().? * options.increment;
        const rounded = options.mode.roundI128(self.fixedNs(), step);
        return fromInvariantNs(largest, rounded);
    }
    const relative = options.relative orelse return error.RelativeRequired;
    switch (relative) {
        .days_are_24_hours => {
            if (largest == .month or largest == .year or self.years != 0 or self.months != 0) {
                return error.RelativeRequired;
            }
            const step = smallest.toNanoseconds().? * options.increment;
            const rounded = options.mode.roundI128(self.fixedNs(), step);
            return fromInvariantNs(largest, rounded);
        },
        .date, .datetime => {
            const start = relativeDateTime(relative);
            const end = try start.checkedAdd(self);
            if (!largest.isCalendar() or largest == .day) {
                const step = smallest.toNanoseconds().? * options.increment;
                const rounded = options.mode.roundI128(civilNs(end) - civilNs(start), step);
                return fromInvariantNs(largest, rounded);
            }
            return roundCalendar(start, end, largest, options);
        },
    }
}

fn roundCalendar(
    start: DateTime,
    end: DateTime,
    largest: Unit,
    options: RoundOptions,
) Error!Span {
    const relspan = try start.until(end, largest);
    if (relspan.isZero()) return .{};
    const sign = relspan.signum();
    const smallest = options.smallest;
    const mode = options.mode;
    if (smallest == .nanosecond and options.increment == 1) return relspan;
    if (!smallest.isCalendar()) {
        const time_ns = timeNs(relspan);
        const step = smallest.toNanoseconds().? * options.increment;
        const rounded_time = mode.roundI128(time_ns, step);
        const calendar = relspan.withoutLower(.day);
        const base = try start.checkedAdd(calendar);
        const duration = signedFromNs(rounded_time) catch return error.OutOfRange;
        const candidate = try base.checkedAddDuration(duration);
        return start.until(candidate, largest);
    }
    if (smallest == .day or smallest == .week) {
        var high = relspan.withoutLower(smallest);
        setField(&high, smallest, 0);
        if (smallest == .day) {
            high.days = 0;
            const lower = @as(i128, relspan.days) * ns_per_day + timeNs(relspan);
            const step = options.increment * ns_per_day;
            const rounded = mode.roundI128(lower, step);
            const days: i64 = @intCast(@divTrunc(rounded, ns_per_day));
            high.days = days;
            const candidate = try start.checkedAdd(high);
            return start.until(candidate, largest);
        }
        const lower = @as(i128, relspan.weeks) * ns_per_week +
            @as(i128, relspan.days) * ns_per_day + timeNs(relspan);
        const step = options.increment * ns_per_week;
        const rounded = mode.roundI128(lower, step);
        const weeks: i64 = @intCast(@divTrunc(rounded, ns_per_week));
        high.weeks = weeks;
        const candidate = try start.checkedAdd(high);
        return start.until(candidate, largest);
    }
    return roundCalendarMonthYear(start, end, relspan, largest, sign, options);
}

fn roundCalendarMonthYear(
    start: DateTime,
    end: DateTime,
    relspan: Span,
    largest: Unit,
    sign: i8,
    options: RoundOptions,
) Error!Span {
    const smallest = options.smallest;
    var whole = relspan.withoutLower(smallest);
    const value = getField(whole, smallest);
    const base = value - @rem(value, options.increment);
    setField(&whole, smallest, base);
    var span1 = whole;
    setField(&span1, smallest, try addField(base, sign * options.increment));
    const dt0 = try start.checkedAdd(whole);
    const dt1 = try start.checkedAdd(span1);
    const end_ns = civilNs(end);
    const r0 = civilNs(dt0);
    const r1 = civilNs(dt1);
    const denom = if (sign > 0) r1 - r0 else r0 - r1;
    if (denom <= 0) return error.OutOfRange;
    var rem = if (sign > 0) end_ns - r0 else r0 - end_ns;
    if (rem < 0) rem = 0;
    if (rem > denom) rem = denom;
    const active_mode = if (sign < 0) options.mode.forNegative() else options.mode;
    const away = active_mode.roundI128(rem, denom) != 0;
    const chosen = if (away) span1 else whole;
    const candidate = try start.checkedAdd(chosen);
    return start.until(candidate, largest);
}

pub fn withoutLower(self: Span, unit: Unit) Span {
    var span = self;
    if (@backingInt(unit) > @backingInt(Unit.nanosecond)) span.nanoseconds = 0;
    if (@backingInt(unit) > @backingInt(Unit.microsecond)) span.microseconds = 0;
    if (@backingInt(unit) > @backingInt(Unit.millisecond)) span.milliseconds = 0;
    if (@backingInt(unit) > @backingInt(Unit.second)) span.seconds = 0;
    if (@backingInt(unit) > @backingInt(Unit.minute)) span.minutes = 0;
    if (@backingInt(unit) > @backingInt(Unit.hour)) span.hours = 0;
    if (@backingInt(unit) > @backingInt(Unit.day)) span.days = 0;
    if (@backingInt(unit) > @backingInt(Unit.week)) span.weeks = 0;
    if (@backingInt(unit) > @backingInt(Unit.month)) span.months = 0;
    return span;
}

fn relativeDateTime(value: Relative) DateTime {
    return switch (value) {
        .date => |date| .{
            .date = date,
            .time = .{ .hour = 0, .minute = 0, .second = 0, .nanosecond = 0 },
        },
        .datetime => |datetime| datetime,
        .days_are_24_hours => unreachable,
    };
}

pub fn civilNs(dt: DateTime) i128 {
    const day: i128 = dt.date.toUnixEpochDay();
    const secs: i128 = @as(
        i128,
        dt.time.hour,
    ) * 3600 + @as(i128, dt.time.minute) * 60 + dt.time.second;
    return day * ns_per_day + secs * ns_per_second + dt.time.nanosecond;
}

fn timeNs(span: Span) i128 {
    return @as(i128, span.hours) * ns_per_hour +
        @as(i128, span.minutes) * ns_per_minute +
        @as(i128, span.seconds) * ns_per_second +
        @as(i128, span.milliseconds) * 1_000_000 +
        @as(i128, span.microseconds) * 1_000 +
        span.nanoseconds;
}

fn fixedNs(self: Span) i128 {
    return @as(i128, self.years) * 0 +
        @as(i128, self.months) * 0 +
        @as(i128, self.weeks) * ns_per_week +
        @as(i128, self.days) * ns_per_day +
        timeNs(self);
}

fn signedFromNs(ns: i128) error{OutOfRange}!SignedDuration {
    return SignedDuration.fromNanosecondsI128(ns) catch return error.OutOfRange;
}

pub fn fromInvariantNs(largest: Unit, ns: i128) Error!Span {
    if (largest == .month or largest == .year) return error.InvalidUnit;
    if (ns == 0) return .{};
    const sign: i8 = if (ns < 0) -1 else 1;
    var magnitude: u128 = if (ns < 0) @intCast(-ns) else @intCast(ns);
    var span: Span = .{};
    const units = [_]Unit{
        .week,
        .day,
        .hour,
        .minute,
        .second,
        .millisecond,
        .microsecond,
        .nanosecond,
    };
    for (units) |unit| {
        if (@backingInt(unit) > @backingInt(largest)) continue;
        const unit_ns: u128 = @intCast(unit.toNanoseconds().?);
        const value = magnitude / unit_ns;
        magnitude %= unit_ns;
        if (value > std.math.maxInt(i64)) return error.OutOfRange;
        setField(&span, unit, @as(i64, @intCast(value)) * sign);
    }
    return span;
}

fn maxUnit(a: Unit, b: Unit) Unit {
    return if (@backingInt(a) >= @backingInt(b)) a else b;
}

fn getField(span: Span, unit: Unit) i64 {
    return switch (unit) {
        .year => span.years,
        .month => span.months,
        .week => span.weeks,
        .day => span.days,
        .hour => span.hours,
        .minute => span.minutes,
        .second => span.seconds,
        .millisecond => span.milliseconds,
        .microsecond => span.microseconds,
        .nanosecond => span.nanoseconds,
    };
}

fn setField(span: *Span, unit: Unit, value: i64) void {
    switch (unit) {
        .year => span.years = value,
        .month => span.months = value,
        .week => span.weeks = value,
        .day => span.days = value,
        .hour => span.hours = value,
        .minute => span.minutes = value,
        .second => span.seconds = value,
        .millisecond => span.milliseconds = value,
        .microsecond => span.microseconds = value,
        .nanosecond => span.nanoseconds = value,
    }
}

fn signOf(value: i128) i8 {
    if (value > 0) return 1;
    if (value < 0) return -1;
    return 0;
}

fn negateField(value: i64) error{OutOfRange}!i64 {
    if (value == std.math.minInt(i64)) return error.OutOfRange;
    return -value;
}

fn mulField(value: i64, factor: i64) error{OutOfRange}!i64 {
    return std.math.mul(i64, value, factor) catch return error.OutOfRange;
}

fn addField(value: i64, delta: anytype) error{OutOfRange}!i64 {
    return std.math.add(i64, value, @as(i64, delta)) catch return error.OutOfRange;
}

test "construction and sign validation" {
    try testing.expect(Span.zero.isZero());
    const s: Span = .{ .years = 1, .months = 2, .days = 3 };
    try testing.expectEqual(Unit.year, s.largestUnit().?);
    try testing.expectEqual(@as(i8, 1), s.signum());
    try s.validate();
    const mixed: Span = .{ .hours = 1, .minutes = -1 };
    try testing.expectError(error.InvalidSpan, mixed.validate());
    try testing.expectError(error.InvalidSpan, mixed.checkedNeg());
}

test "fixed span helpers" {
    const s: Span = .{ .days = 1, .hours = 2 };
    try testing.expectEqual(@as(i128, 93_600 * 1_000_000_000), s.fixedNs());
    const neg = try s.checkedNeg();
    try testing.expectEqual(@as(i64, -1), neg.days);
    const mul = try s.checkedMul(2);
    try testing.expectEqual(@as(i64, 2), mul.days);
    const rounded = try s.round(.{
        .smallest = .hour,
        .mode = .trunc,
        .relative = .{ .days_are_24_hours = {} },
    });
    try testing.expectEqual(@as(i64, 1), rounded.days);
    try testing.expectEqual(@as(i64, 2), rounded.hours);
}

test "invariant add and balance" {
    const a: Span = .{ .hours = 1 };
    const b: Span = .{ .minutes = 90 };
    const sum = try a.checkedAdd(b, .{});
    try testing.expectEqual(@as(i64, 2), sum.hours);
    try testing.expectEqual(@as(i64, 30), sum.minutes);
    try testing.expectEqual(@as(f64, 2.5), try sum.total(.hour, .{}));
}

test "calendar add relative to a date" {
    const start: Date = try .init(2024, 1, 31);
    const s: Span = .{ .months = 1 };
    const options: AddOptions = .{ .relative = .{ .date = start } };
    const sum = try s.checkedAdd(.{ .days = 1 }, options);
    try testing.expectEqual(@as(i64, 1), sum.months);
    try testing.expectEqual(@as(i64, 1), sum.days);
}

test "total relative to civil dates" {
    const relative: TotalOptions = .{ .relative = .{ .datetime = try .init(
        2024,
        1,
        1,
        0,
        0,
        0,
        0,
    ) } };
    const month: Span = .{ .months = 1 };
    try testing.expectEqual(@as(f64, 31.0), try month.total(.day, relative));
    const hours: Span = .{ .hours = 744 };
    try testing.expectEqual(
        @as(f64, 1.0),
        try hours.total(
            .month,
            .{ .relative = .{ .datetime = try DateTime.init(2024, 3, 1, 0, 0, 0, 0) } },
        ),
    );
}

test "round with relative calendar units" {
    const opts: RoundOptions = .{
        .smallest = .month,
        .increment = 3,
        .mode = .trunc,
        .relative = .{ .date = try .init(2024, 1, 1) },
    };
    const s: Span = .{ .months = 10, .days = 15 };
    const rounded = try s.round(opts);
    try testing.expectEqual(@as(i64, 9), rounded.months);
    try testing.expectEqual(@as(i64, 0), rounded.days);
}

test "jiff invariant rounding examples" {
    const raw: Span = .{ .nanoseconds = 123_456_789_123_456_789 };
    const by_hour = try raw.round(.{ .largest = .hour });
    try testing.expectEqual(@as(i64, 34_293), by_hour.hours);
    try testing.expectEqual(@as(i64, 33), by_hour.minutes);
    try testing.expectEqual(@as(i64, 9), by_hour.seconds);
    try testing.expectEqual(@as(i64, 123), by_hour.milliseconds);
    try testing.expectEqual(@as(i64, 456), by_hour.microseconds);
    try testing.expectEqual(@as(i64, 789), by_hour.nanoseconds);

    const by_day = try raw.round(.{ .largest = .day, .relative = .{ .days_are_24_hours = {} } });
    try testing.expectEqual(@as(i64, 1428), by_day.days);
    try testing.expectEqual(@as(i64, 21), by_day.hours);

    const near_hour = try raw.round(.{ .smallest = .hour });
    try testing.expectEqual(@as(i64, 34_294), near_hour.hours);
    try testing.expectEqual(@as(i64, 0), near_hour.minutes);
}

test "jiff half-hour rounding and totals" {
    const s: Span = .{ .hours = 23, .minutes = 50, .seconds = 3, .milliseconds = 123 };
    const rounded = try s.round(.{ .smallest = .minute, .increment = 30 });
    try testing.expectEqual(@as(i64, 24), rounded.hours);
    try testing.expectEqual(@as(i64, 0), rounded.minutes);

    const t: Span = .{ .hours = 3, .minutes = 10 };
    try testing.expectEqual(@as(f64, 11_400.0), try t.total(.second, .{}));
}

test "jiff calendar rebalance and totals" {
    const relative: RoundOptions = .{
        .largest = .year,
        .relative = .{ .date = Date{ .year = 2000, .month = 1, .day = 1 } },
    };
    const s: Span = .{ .days = 1000 };
    const rounded = try s.round(relative);
    try testing.expectEqual(@as(i64, 2), rounded.years);
    try testing.expectEqual(@as(i64, 8), rounded.months);
    try testing.expectEqual(@as(i64, 26), rounded.days);

    const month: TotalOptions = .{
        .relative = .{ .date = Date{ .year = 2024, .month = 1, .day = 1 } },
    };
    const one_month: Span = .{ .months = 1 };
    try testing.expectEqual(@as(f64, 31.0), try one_month.total(.day, month));
    const ten: Span = .{ .months = 10, .days = 15 };
    const trunc: RoundOptions = .{
        .smallest = .month,
        .increment = 3,
        .mode = .trunc,
        .relative = .{ .date = Date{ .year = 2024, .month = 1, .day = 1 } },
    };
    const q = try ten.round(trunc);
    try testing.expectEqual(@as(i64, 9), q.months);
    try testing.expectEqual(@as(i64, 0), q.days);
}

test "jiff civil arithmetic examples" {
    const d: Date = try .init(2024, 1, 31);
    const plus_month = try d.checkedAdd(.{ .months = 1 });
    try testing.expectEqual(@as(u8, 2), plus_month.month);
    try testing.expectEqual(@as(u8, 29), plus_month.day);
    const mar31: Date = try .init(2024, 3, 31);
    const plus_23h = try mar31.checkedAdd(.{ .hours = 23 });
    try testing.expectEqual(mar31, plus_23h);
    const plus_28h = try mar31.checkedAdd(.{ .hours = 28 });
    try testing.expectEqual(@as(u8, 4), plus_28h.month);
    try testing.expectEqual(@as(u8, 1), plus_28h.day);

    const d1: Date = try .init(1995, 12, 7);
    const d2: Date = try .init(2019, 1, 31);
    const span = try d1.untilSpan(d2, .year);
    try testing.expectEqual(@as(i64, 23), span.years);
    try testing.expectEqual(@as(i64, 1), span.months);
    try testing.expectEqual(@as(i64, 24), span.days);

    const dt1: DateTime = try .init(2024, 3, 2, 0, 0, 0, 0);
    const dt2: DateTime = try .init(2024, 5, 1, 0, 0, 0, 0);
    const diff = try dt1.until(dt2, .month);
    try testing.expectEqual(@as(i64, 1), diff.months);
    try testing.expectEqual(@as(i64, 29), diff.days);
}
