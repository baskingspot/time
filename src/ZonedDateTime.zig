//! An instant together with the time zone and offset that give it civil time.

const std = @import("std");

const Date = @import("civil/Date.zig");
const DateTime = @import("civil/DateTime.zig");
const Time = @import("civil/Time.zig");
const Weekday = @import("civil/weekday.zig").Weekday;
const Offset = @import("Offset.zig");
const SignedDuration = @import("SignedDuration.zig");
const Span = @import("Span.zig");
const Timestamp = @import("Timestamp.zig");
const Ambiguous = @import("tz/ambiguous.zig");
const Disambiguation = Ambiguous.Disambiguation;
const TimeZone = @import("tz/TimeZone.zig");
const Unit = @import("unit.zig").Unit;

const ZonedDateTime = @This();

/// The instant.
timestamp: Timestamp,
/// The offset in effect at `timestamp` in `zone`.
offset: Offset,
/// The civil time at `timestamp` in `zone`.
datetime: DateTime,
/// The owned time zone handle. Use `clone()` and `deinit()` to copy and
/// release a value.
zone: TimeZone,

pub const Error = error{ AmbiguousGap, AmbiguousFold, OutOfRange, OutOfMemory };

pub const DayError = error{OutOfRange};

/// Builds a zoned datetime from an instant. Clones `zone`.
pub fn init(timestamp: Timestamp, zone: TimeZone) ZonedDateTime {
    const offset = zone.toOffset(timestamp);
    return .{
        .timestamp = timestamp,
        .offset = offset,
        .datetime = timestamp.toDateTime(offset),
        .zone = zone.clone(),
    };
}

/// Builds a zoned datetime from a civil datetime in `zone`. Clones `zone`.
pub fn fromDateTime(
    dt: DateTime,
    zone: TimeZone,
    disambiguation: Disambiguation,
) error{ AmbiguousGap, AmbiguousFold, OutOfRange }!ZonedDateTime {
    const amb = zone.toAmbiguousTimestamp(dt);
    const ts = try amb.resolve(disambiguation);
    return init(ts, zone);
}

/// Adds an owner to the time zone handle.
pub fn clone(self: ZonedDateTime) ZonedDateTime {
    return .{
        .timestamp = self.timestamp,
        .offset = self.offset,
        .datetime = self.datetime,
        .zone = self.zone.clone(),
    };
}

/// Releases the owned time zone handle.
pub fn deinit(self: ZonedDateTime) void {
    self.zone.deinit();
}

/// Returns the civil date.
pub fn date(self: ZonedDateTime) Date {
    return self.datetime.date;
}

/// Returns the civil time of day.
pub fn time(self: ZonedDateTime) Time {
    return self.datetime.time;
}

/// Returns the weekday of the civil date.
pub fn weekday(self: ZonedDateTime) Weekday {
    return self.datetime.weekday();
}

/// Returns the time zone handle. The handle is borrowed; clone it to keep it.
pub fn timeZone(self: ZonedDateTime) TimeZone {
    return self.zone;
}

/// Returns the same instant viewed in another time zone. Clones `zone`.
pub fn withTimeZone(self: ZonedDateTime, zone: TimeZone) ZonedDateTime {
    return init(self.timestamp, zone);
}

/// Compares two zoned datetimes by instant.
pub fn eql(self: ZonedDateTime, other: ZonedDateTime) bool {
    return self.timestamp.eql(other.timestamp);
}

/// Orders two zoned datetimes by instant.
pub fn order(self: ZonedDateTime, other: ZonedDateTime) std.math.Order {
    return self.timestamp.order(other.timestamp);
}

/// Returns midnight at the start of this civil date in this zone.
pub fn startOfDay(self: ZonedDateTime) DayError!ZonedDateTime {
    const dt: DateTime = .fromParts(self.datetime.date, Time.min);
    return self.atResolved(dt);
}

/// Returns the same civil time on the next civil date, resolved with
/// compatible disambiguation.
pub fn tomorrow(self: ZonedDateTime) DayError!ZonedDateTime {
    const next_date = self.datetime.date.tomorrow() catch {
        @branchHint(.cold);
        return error.OutOfRange;
    };
    return self.atResolved(DateTime.fromParts(next_date, self.datetime.time));
}

/// Returns the same civil time on the previous civil date, resolved with
/// compatible disambiguation.
pub fn yesterday(self: ZonedDateTime) DayError!ZonedDateTime {
    const prev_date = self.datetime.date.yesterday() catch {
        @branchHint(.cold);
        return error.OutOfRange;
    };
    return self.atResolved(DateTime.fromParts(prev_date, self.datetime.time));
}

/// Returns the same civil time on the first day of this civil month.
pub fn firstOfMonth(self: ZonedDateTime) DayError!ZonedDateTime {
    const first = self.datetime.date.firstOfMonth();
    return self.atResolved(DateTime.fromParts(first, self.datetime.time));
}

/// Returns the same civil time on the last day of this civil month.
pub fn lastOfMonth(self: ZonedDateTime) DayError!ZonedDateTime {
    const last = self.datetime.date.lastOfMonth();
    return self.atResolved(DateTime.fromParts(last, self.datetime.time));
}

fn atResolved(self: ZonedDateTime, dt: DateTime) DayError!ZonedDateTime {
    const ts = self.zone.toTimestamp(dt, .compatible) catch |err| switch (err) {
        error.OutOfRange => return error.OutOfRange,
        error.AmbiguousGap, error.AmbiguousFold => unreachable,
    };
    return init(ts, self.zone);
}

/// Adds a span of time. Calendar units apply to the civil datetime first and
/// resolve with compatible disambiguation; time units then add to the instant.
pub fn checkedAddSpan(
    self: ZonedDateTime,
    span: Span,
) error{ OutOfRange, InvalidSpan }!ZonedDateTime {
    span.validate() catch {
        @branchHint(.cold);
        return error.InvalidSpan;
    };
    const calendar = span.onlyCalendar();
    const time_part = span.onlyTime();
    if (calendar.isZero()) {
        const duration = timePartDuration(time_part) catch |err| switch (err) {
            error.OutOfRange => return error.OutOfRange,
            error.InvalidSpan => return error.InvalidSpan,
        };
        return self.checkedAddDuration(duration);
    }
    const dt = self.datetime.checkedAdd(calendar) catch |err| switch (err) {
        error.OutOfRange => return error.OutOfRange,
        error.InvalidSpan => return error.InvalidSpan,
    };
    const resolved = self.zone.toTimestamp(dt, .compatible) catch |err| switch (err) {
        error.OutOfRange => return error.OutOfRange,
        error.AmbiguousGap, error.AmbiguousFold => unreachable,
    };
    if (time_part.isZero()) return init(resolved, self.zone);
    const duration = timePartDuration(time_part) catch |err| switch (err) {
        error.OutOfRange => return error.OutOfRange,
        error.InvalidSpan => return error.InvalidSpan,
    };
    const ts = resolved.checkedAddDuration(duration) catch return error.OutOfRange;
    return init(ts, self.zone);
}

/// Subtracts a span of time.
pub fn checkedSubSpan(
    self: ZonedDateTime,
    span: Span,
) error{ OutOfRange, InvalidSpan }!ZonedDateTime {
    const negated = span.checkedNeg() catch |err| switch (err) {
        error.OutOfRange => return error.OutOfRange,
        error.InvalidSpan => return error.InvalidSpan,
    };
    return self.checkedAddSpan(negated);
}

/// Adds an exact duration to the instant.
pub fn checkedAddDuration(
    self: ZonedDateTime,
    duration: SignedDuration,
) error{OutOfRange}!ZonedDateTime {
    const ts = self.timestamp.checkedAddDuration(duration) catch return error.OutOfRange;
    return init(ts, self.zone);
}

/// Subtracts an exact duration from the instant.
pub fn checkedSubDuration(
    self: ZonedDateTime,
    duration: SignedDuration,
) error{OutOfRange}!ZonedDateTime {
    const ts = self.timestamp.checkedSubDuration(duration) catch return error.OutOfRange;
    return init(ts, self.zone);
}

/// Returns the exact duration from this instant until `other`.
pub fn durationUntil(self: ZonedDateTime, other: ZonedDateTime) SignedDuration {
    return self.timestamp.until(other.timestamp);
}

/// Returns the exact duration from `other` until this instant.
pub fn durationSince(self: ZonedDateTime, other: ZonedDateTime) SignedDuration {
    return self.timestamp.since(other.timestamp);
}

/// Returns the span from this zoned datetime until `other`.
///
/// Units of an hour and below use the exact instant difference. Calendar
/// units require equivalent time zones and borrow days around gaps and folds.
pub fn until(
    self: ZonedDateTime,
    other: ZonedDateTime,
    largest: Unit,
) error{ InvalidUnit, OutOfRange, DifferentTimeZones }!Span {
    if (@backingInt(largest) < @backingInt(Unit.day)) {
        const duration = self.timestamp.until(other.timestamp);
        return spanFromDuration(duration, largest);
    }
    const sign = compareTimestamp(other.timestamp, self.timestamp);
    if (sign == 0) return .zero;
    if (!self.zone.equivalent(other.zone)) {
        @branchHint(.cold);
        return error.DifferentTimeZones;
    }
    const dt1 = self.datetime;
    var end_date = other.datetime.date;
    if (compareDate(end_date, dt1.date) != sign) {
        return spanFromDuration(self.timestamp.until(other.timestamp), .hour);
    }
    var mid = try self.intermediateAt(end_date);
    defer mid.deinit();
    const shifted = compareDateTime(mid.datetime, DateTime.fromParts(end_date, dt1.time)) != 0;
    const gap_masks = shifted and compareTime(other.datetime.time, dt1.time) == -sign;
    var correction: usize = 0;
    while (correction < 4) : (correction += 1) {
        const borrow_for_gap = correction == 0 and gap_masks;
        const against = compareTimestamp(other.timestamp, mid.timestamp);
        if (!borrow_for_gap and against != -sign) break;
        const delta: i32 = -@as(i32, sign);
        end_date = end_date.checkedAddDays(delta) catch return error.OutOfRange;
        const next_mid = try self.intermediateAt(end_date);
        mid.deinit();
        mid = next_mid;
    }
    const remainder = mid.timestamp.until(other.timestamp);
    const time_span = try spanFromDuration(remainder, .hour);
    const date_span = self.datetime.date.untilSpan(end_date, largest) catch |err| switch (err) {
        error.InvalidUnit => return error.InvalidUnit,
        error.OutOfRange => return error.OutOfRange,
    };
    return .{
        .years = date_span.years,
        .months = date_span.months,
        .weeks = date_span.weeks,
        .days = date_span.days,
        .hours = time_span.hours,
        .minutes = time_span.minutes,
        .seconds = time_span.seconds,
        .milliseconds = time_span.milliseconds,
        .microseconds = time_span.microseconds,
        .nanoseconds = time_span.nanoseconds,
    };
}

/// Returns the span from `other` until this zoned datetime.
pub fn since(
    self: ZonedDateTime,
    other: ZonedDateTime,
    largest: Unit,
) error{ InvalidUnit, OutOfRange, DifferentTimeZones }!Span {
    return other.until(self, largest);
}

fn intermediateAt(
    self: ZonedDateTime,
    target_date: Date,
) error{OutOfRange}!ZonedDateTime {
    const current = self.datetime.date;
    if (target_date.year == current.year and target_date.month == current.month and
        target_date.day == current.day)
    {
        return self.clone();
    }
    const dt: DateTime = .fromParts(target_date, self.datetime.time);
    return ZonedDateTime.fromDateTime(dt, self.zone, .compatible) catch |err| switch (err) {
        error.OutOfRange => return error.OutOfRange,
        error.AmbiguousGap, error.AmbiguousFold => unreachable,
    };
}

fn timePartDuration(span: Span) error{ OutOfRange, InvalidSpan }!SignedDuration {
    return span.toDuration(.{}) catch |err| switch (err) {
        error.OutOfRange => error.OutOfRange,
        error.InvalidSpan => error.InvalidSpan,
        error.InvalidUnit, error.InvalidIncrement, error.RelativeRequired => unreachable,
    };
}

fn spanFromDuration(duration: SignedDuration, largest: Unit) error{OutOfRange}!Span {
    return Span.fromInvariantNs(largest, duration.asNanoseconds()) catch |err| switch (err) {
        error.OutOfRange => error.OutOfRange,
        else => unreachable,
    };
}

fn compareTimestamp(a: Timestamp, b: Timestamp) i8 {
    return switch (a.order(b)) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    };
}

fn compareDate(a: Date, b: Date) i8 {
    if (a.year != b.year) return if (a.year < b.year) -1 else 1;
    if (a.month != b.month) return if (a.month < b.month) -1 else 1;
    if (a.day != b.day) return if (a.day < b.day) -1 else 1;
    return 0;
}

fn compareTime(a: Time, b: Time) i8 {
    if (a.hour != b.hour) return if (a.hour < b.hour) -1 else 1;
    if (a.minute != b.minute) return if (a.minute < b.minute) -1 else 1;
    if (a.second != b.second) return if (a.second < b.second) -1 else 1;
    if (a.nanosecond != b.nanosecond) return if (a.nanosecond < b.nanosecond) -1 else 1;
    return 0;
}

fn compareDateTime(a: DateTime, b: DateTime) i8 {
    const by_date = compareDate(a.date, b.date);
    if (by_date != 0) return by_date;
    return compareTime(a.time, b.time);
}

/// Returns the last instant of this civil date in this zone.
pub fn endOfDay(self: ZonedDateTime) DayError!ZonedDateTime {
    const dt: DateTime = .fromParts(self.datetime.date, Time.max);
    const amb = self.zone.toAmbiguousTimestamp(dt);
    const chosen: Offset = switch (amb.offset) {
        .unambiguous => |value| value,
        .gap => |value| value.after,
        .fold => |value| value.after,
    };
    const ts = Timestamp.fromDateTime(dt, chosen) catch return error.OutOfRange;
    return init(ts, self.zone);
}

test "init and accessors" {
    const testing = std.testing;
    const bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();

    const ts: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 7, 1, 12, 0, 0, 0),
        try Offset.init(-4 * 3600),
    );
    const zdt: ZonedDateTime = .init(ts, zone);
    defer zdt.deinit();
    try testing.expectEqual(ts, zdt.timestamp);
    try testing.expectEqual(@as(i32, -4 * 3600), zdt.offset.seconds);
    try testing.expectEqual(@as(i16, 2024), zdt.date().year);
    try testing.expectEqual(@as(u8, 12), zdt.time().hour);
    try testing.expectEqual(Weekday.monday, zdt.weekday());

    const zdt_clone = zdt.clone();
    defer zdt_clone.deinit();
    try testing.expectEqual(zdt.datetime, zdt_clone.datetime);
    try testing.expectEqual(zdt.offset, zdt_clone.offset);
}

test "fromDateTime resolves gaps and folds" {
    const testing = std.testing;
    const bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();

    const gap_dt: DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
    const compatible: ZonedDateTime = try .fromDateTime(gap_dt, zone, .compatible);
    defer compatible.deinit();
    try testing.expectEqual(@as(i64, 1710055800), compatible.timestamp.seconds);
    try testing.expectEqual(@as(u8, 3), compatible.time().hour);
    try testing.expectEqual(@as(u8, 30), compatible.time().minute);
    try testing.expectEqual(@as(i32, -14400), compatible.offset.seconds);

    const earlier: ZonedDateTime = try .fromDateTime(gap_dt, zone, .earlier);
    defer earlier.deinit();
    try testing.expectEqual(@as(i64, 1710052200), earlier.timestamp.seconds);
    try testing.expectEqual(@as(u8, 1), earlier.time().hour);
    try testing.expectEqual(@as(u8, 30), earlier.time().minute);

    try testing.expectError(
        error.AmbiguousGap,
        ZonedDateTime.fromDateTime(gap_dt, zone, .reject),
    );

    const fold_dt: DateTime = try .init(2024, 11, 3, 1, 30, 0, 0);
    const earlier_fold: ZonedDateTime = try .fromDateTime(fold_dt, zone, .earlier);
    defer earlier_fold.deinit();
    try testing.expectEqual(@as(i64, 1730611800), earlier_fold.timestamp.seconds);
    const later_fold: ZonedDateTime = try .fromDateTime(fold_dt, zone, .later);
    defer later_fold.deinit();
    try testing.expectEqual(@as(i64, 1730615400), later_fold.timestamp.seconds);
    try testing.expectError(
        error.AmbiguousFold,
        ZonedDateTime.fromDateTime(fold_dt, zone, .reject),
    );
}

test "start and end of day across an ambiguous midnight" {
    const testing = std.testing;
    // Pacific/Apia skipped 2011-12-30 entirely.
    const bytes = @embedFile("fixtures/tzif/pacific-apia-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();
    const dst_dt: DateTime = try .init(2011, 12, 29, 12, 0, 0, 0);
    const zdt: ZonedDateTime = try .fromDateTime(dst_dt, zone, .compatible);
    defer zdt.deinit();
    const start = try zdt.startOfDay();
    defer start.deinit();
    try testing.expectEqual(@as(u8, 29), start.date().day);
    try testing.expectEqual(@as(u8, 0), start.time().hour);
    const end = try zdt.endOfDay();
    defer end.deinit();
    try testing.expectEqual(@as(u8, 29), end.date().day);
    try testing.expectEqual(@as(u8, 23), end.time().hour);
    try testing.expectEqual(@as(u8, 59), end.time().minute);
    try testing.expectEqual(@as(u8, 59), end.time().second);
    try testing.expectEqual(@as(u32, 999_999_999), end.time().nanosecond);
}

test "day steps keep wall time across DST" {
    const testing = std.testing;
    const bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();
    // 2024-03-09 is 24h before 2024-03-10 in NY, but the wall clock is the
    // same time on each date.
    const dt: DateTime = try .init(2024, 3, 10, 12, 0, 0, 0);
    const zdt: ZonedDateTime = try .fromDateTime(dt, zone, .compatible);
    defer zdt.deinit();
    const next = try zdt.tomorrow();
    defer next.deinit();
    try testing.expectEqual(@as(u8, 11), next.date().day);
    try testing.expectEqual(@as(u8, 12), next.time().hour);
    const prev = try zdt.yesterday();
    defer prev.deinit();
    try testing.expectEqual(@as(u8, 9), prev.date().day);
    try testing.expectEqual(@as(u8, 12), prev.time().hour);
    // The civil day from 2024-03-10 00:00 to 2024-03-11 00:00 is 23 hours.
    const day_start = try zdt.startOfDay();
    defer day_start.deinit();
    const next_midnight = try zone.toTimestamp(
        try DateTime.init(2024, 3, 11, 0, 0, 0, 0),
        .compatible,
    );
    try testing.expectEqual(
        @as(i64, 82_800),
        next_midnight.seconds - day_start.timestamp.seconds,
    );
    const first = try zdt.firstOfMonth();
    defer first.deinit();
    try testing.expectEqual(@as(u8, 1), first.date().day);
    const last = try zdt.lastOfMonth();
    defer last.deinit();
    try testing.expectEqual(@as(u8, 31), last.date().day);
}

test "start and end of day at a midnight gap" {
    const testing = std.testing;
    // America/Sao_Paulo started DST at midnight on 2018-11-04: the clock
    // jumped from 00:00 to 01:00.
    const bytes = @embedFile("fixtures/tzif/america-sao-paulo.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();
    const zdt: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2018, 11, 4, 12, 0, 0, 0),
        zone,
        .compatible,
    );
    defer zdt.deinit();
    try testing.expectEqual(@as(i32, -2 * 3600), zdt.offset.seconds);
    const start = try zdt.startOfDay();
    defer start.deinit();
    try testing.expectEqual(@as(u8, 4), start.date().day);
    try testing.expectEqual(@as(u8, 1), start.time().hour);
    try testing.expectEqual(@as(u8, 0), start.time().minute);
    try testing.expectEqual(@as(i32, -2 * 3600), start.offset.seconds);
    const end = try zdt.endOfDay();
    defer end.deinit();
    try testing.expectEqual(@as(u8, 4), end.date().day);
    try testing.expectEqual(@as(u8, 23), end.time().hour);
    try testing.expectEqual(@as(u8, 59), end.time().second);
    try testing.expectEqual(@as(u32, 999_999_999), end.time().nanosecond);
}

test "withTimeZone keeps the instant" {
    const testing = std.testing;
    const ny_bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const tokyo_bytes = @embedFile("fixtures/tzif/asia-tokyo.tzif");
    const ny: TimeZone = try .fromTzif(testing.allocator, ny_bytes);
    defer ny.deinit();
    const tokyo: TimeZone = try .fromTzif(testing.allocator, tokyo_bytes);
    defer tokyo.deinit();
    const ts: Timestamp = try .fromSeconds(1_719_792_000);
    const in_ny: ZonedDateTime = .init(ts, ny);
    defer in_ny.deinit();
    const in_tokyo = in_ny.withTimeZone(tokyo);
    defer in_tokyo.deinit();
    try testing.expectEqual(ts, in_tokyo.timestamp);
    try testing.expectEqual(@as(i32, 32400), in_tokyo.offset.seconds);
    try testing.expectEqual(@as(i16, 2024), in_tokyo.date().year);
}

test "add span keeps civil time across DST" {
    const testing = std.testing;
    const bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();
    const start: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 3, 10, 1, 30, 0, 0),
        zone,
        .compatible,
    );
    defer start.deinit();
    try testing.expectEqual(@as(i32, -5 * 3600), start.offset.seconds);

    // One day is 23 hours across the spring transition.
    const by_day = try start.checkedAddSpan(.{ .days = 1 });
    defer by_day.deinit();
    try testing.expectEqual(@as(u8, 11), by_day.date().day);
    try testing.expectEqual(@as(u8, 1), by_day.time().hour);
    try testing.expectEqual(@as(u8, 30), by_day.time().minute);
    try testing.expectEqual(@as(i32, -4 * 3600), by_day.offset.seconds);
    try testing.expectEqual(
        @as(i64, 23 * 3600),
        by_day.timestamp.seconds - start.timestamp.seconds,
    );

    // Twenty-four hours is a different thing.
    const by_hours = try start.checkedAddSpan(.{ .hours = 24 });
    defer by_hours.deinit();
    try testing.expectEqual(@as(u8, 11), by_hours.date().day);
    try testing.expectEqual(@as(u8, 2), by_hours.time().hour);
    try testing.expectEqual(@as(u8, 30), by_hours.time().minute);

    const back = try by_day.checkedSubSpan(.{ .days = 1 });
    defer back.deinit();
    try testing.expectEqual(start.timestamp.seconds, back.timestamp.seconds);
    try testing.expectEqual(start.datetime.date.day, back.datetime.date.day);

    // A calendar day into a gap resolves compatible: 02:30 becomes 03:30.
    const before_gap: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 3, 9, 2, 30, 0, 0),
        zone,
        .compatible,
    );
    defer before_gap.deinit();
    const into_gap = try before_gap.checkedAddSpan(.{ .days = 1 });
    defer into_gap.deinit();
    try testing.expectEqual(@as(u8, 10), into_gap.date().day);
    try testing.expectEqual(@as(u8, 3), into_gap.time().hour);
    try testing.expectEqual(@as(u8, 30), into_gap.time().minute);
    try testing.expectEqual(@as(i32, -4 * 3600), into_gap.offset.seconds);

    // Calendar plus time: resolve the civil addition, then add time.
    const combo = try start.checkedAddSpan(.{ .days = 1, .hours = 2 });
    defer combo.deinit();
    try testing.expectEqual(@as(u8, 11), combo.date().day);
    try testing.expectEqual(@as(u8, 3), combo.time().hour);
    try testing.expectEqual(@as(u8, 30), combo.time().minute);
    try testing.expectEqual(@as(i32, -4 * 3600), combo.offset.seconds);

    // Month-end clamps.
    const jan31: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 1, 31, 12, 0, 0, 0),
        zone,
        .compatible,
    );
    defer jan31.deinit();
    const feb = try jan31.checkedAddSpan(.{ .months = 1 });
    defer feb.deinit();
    try testing.expectEqual(@as(u8, 2), feb.date().month);
    try testing.expectEqual(@as(u8, 29), feb.date().day);
    try testing.expectEqual(@as(u8, 12), feb.time().hour);
}

test "add duration and fold arithmetic" {
    const testing = std.testing;
    const bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();
    const fold_dt: DateTime = try .init(2024, 11, 3, 1, 30, 0, 0);
    const earlier: ZonedDateTime = try .fromDateTime(fold_dt, zone, .earlier);
    defer earlier.deinit();
    try testing.expectEqual(@as(i32, -4 * 3600), earlier.offset.seconds);
    const after_hour = try earlier.checkedAddDuration(try .init(3600, 0));
    defer after_hour.deinit();
    try testing.expectEqual(@as(u8, 1), after_hour.time().hour);
    try testing.expectEqual(@as(u8, 30), after_hour.time().minute);
    try testing.expectEqual(@as(i32, -5 * 3600), after_hour.offset.seconds);
    try testing.expectEqual(
        @as(i32, -5 * 3600),
        after_hour.zone.toOffset(after_hour.timestamp).seconds,
    );

    // Calendar day on the fold date is 25 hours.
    const fold_day: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 11, 3, 1, 30, 0, 0),
        zone,
        .earlier,
    );
    defer fold_day.deinit();
    const next_day = try fold_day.checkedAddSpan(.{ .days = 1 });
    defer next_day.deinit();
    try testing.expectEqual(@as(u8, 4), next_day.date().day);
    try testing.expectEqual(@as(i32, -5 * 3600), next_day.offset.seconds);
    try testing.expectEqual(
        @as(i64, 25 * 3600),
        next_day.timestamp.seconds - fold_day.timestamp.seconds,
    );
}

test "zoned until and since" {
    const testing = std.testing;
    const bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const zone: TimeZone = try .fromTzif(testing.allocator, bytes);
    defer zone.deinit();
    const start: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 3, 10, 0, 0, 0, 0),
        zone,
        .compatible,
    );
    defer start.deinit();
    const end: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 3, 11, 0, 0, 0, 0),
        zone,
        .compatible,
    );
    defer end.deinit();

    const by_hour = try start.until(end, .hour);
    try testing.expectEqual(@as(i64, 23), by_hour.hours);
    try testing.expectEqual(@as(i64, 0), by_hour.minutes);
    const by_day = try start.until(end, .day);
    try testing.expectEqual(@as(i64, 1), by_day.days);
    try testing.expectEqual(@as(i64, 0), by_day.hours);
    const by_second = try start.until(end, .second);
    try testing.expectEqual(@as(i64, 23 * 3600), by_second.seconds);

    const reverse = try end.since(start, .day);
    try testing.expectEqual(@as(i64, 1), reverse.days);
    const negative = try start.since(end, .day);
    try testing.expectEqual(@as(i64, -1), negative.days);

    // Exact duration does not care about calendar days.
    const duration = start.durationUntil(end);
    try testing.expectEqual(@as(i64, 23 * 3600), duration.seconds);

    // Time fields balance from the largest unit down.
    const later: ZonedDateTime = .init(
        try Timestamp.fromSeconds(end.timestamp.seconds + 3663),
        zone,
    );
    defer later.deinit();
    const span = try start.until(later, .hour);
    try testing.expectEqual(@as(i64, 24), span.hours);
    try testing.expectEqual(@as(i64, 1), span.minutes);
    try testing.expectEqual(@as(i64, 3), span.seconds);

    // Adding the span back reproduces the end instant.
    const recreated = try start.checkedAddSpan(by_day);
    defer recreated.deinit();
    try testing.expectEqual(end.timestamp.seconds, recreated.timestamp.seconds);
}

test "zoned until requires equivalent zones for calendar units" {
    const testing = std.testing;
    const ny_bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const tokyo_bytes = @embedFile("fixtures/tzif/asia-tokyo.tzif");
    const ny: TimeZone = try .fromTzif(testing.allocator, ny_bytes);
    defer ny.deinit();
    const tokyo: TimeZone = try .fromTzif(testing.allocator, tokyo_bytes);
    defer tokyo.deinit();
    const a: ZonedDateTime = .init(try Timestamp.fromSeconds(1_704_067_200), ny);
    defer a.deinit();
    const b: ZonedDateTime = .init(try Timestamp.fromSeconds(1_704_067_200 + 86_400), tokyo);
    defer b.deinit();
    // Time units are exact and ignore the zone.
    const hours = try a.until(b, .hour);
    try testing.expectEqual(@as(i64, 24), hours.hours);
    // Calendar units require equivalent zones.
    try testing.expectError(error.DifferentTimeZones, a.until(b, .day));
    try testing.expectError(error.DifferentTimeZones, a.until(b, .month));
    // Same handle is equivalent.
    const a_again = a.clone();
    defer a_again.deinit();
    try testing.expectEqual(true, ny.equivalent(a_again.zone));
    const days = try a.until(a_again, .day);
    try testing.expect(days.isZero());
}

test "until matches jiff across folds, gaps, and a skipped day" {
    const testing = std.testing;
    const ny_bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif");
    const ny: TimeZone = try .fromTzif(testing.allocator, ny_bytes);
    defer ny.deinit();

    // 2024-11-01T01:50-04:00 to 2024-11-03T01:00-05:00.
    const a: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 11, 1, 1, 50, 0, 0),
        ny,
        .compatible,
    );
    defer a.deinit();
    const b: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 11, 3, 1, 0, 0, 0),
        ny,
        .later,
    );
    defer b.deinit();
    const forward = try a.until(b, .day);
    try testing.expectEqual(@as(i64, 2), forward.days);
    try testing.expectEqual(@as(i64, 0), forward.hours);
    try testing.expectEqual(@as(i64, 10), forward.minutes);
    const backward = try b.until(a, .day);
    try testing.expectEqual(@as(i64, -1), backward.days);
    try testing.expectEqual(@as(i64, -23), backward.hours);
    try testing.expectEqual(@as(i64, -10), backward.minutes);
    const recreated = try a.checkedAddSpan(forward);
    defer recreated.deinit();
    try testing.expectEqual(b.timestamp.seconds, recreated.timestamp.seconds);
    const recreated_back = try b.checkedAddSpan(backward);
    defer recreated_back.deinit();
    try testing.expectEqual(a.timestamp.seconds, recreated_back.timestamp.seconds);

    // 2024-11-03T01:50-05:00 (later fold) to 2024-11-04T01:00-05:00.
    const c: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 11, 3, 1, 50, 0, 0),
        ny,
        .later,
    );
    defer c.deinit();
    const d: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 11, 4, 1, 0, 0, 0),
        ny,
        .compatible,
    );
    defer d.deinit();
    const cd = try c.until(d, .day);
    try testing.expectEqual(@as(i64, 0), cd.days);
    try testing.expectEqual(@as(i64, 23), cd.hours);
    try testing.expectEqual(@as(i64, 10), cd.minutes);
    const dc = try d.until(c, .day);
    try testing.expectEqual(@as(i64, -23), dc.hours);
    try testing.expectEqual(@as(i64, -10), dc.minutes);
    const cd_back = try c.checkedAddSpan(cd);
    defer cd_back.deinit();
    try testing.expectEqual(d.timestamp.seconds, cd_back.timestamp.seconds);

    // Spring: 2024-03-09T02:30-05:00 to 2024-03-10T03:00-04:00.
    const e: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 3, 9, 2, 30, 0, 0),
        ny,
        .compatible,
    );
    defer e.deinit();
    const f: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2024, 3, 10, 3, 0, 0, 0),
        ny,
        .compatible,
    );
    defer f.deinit();
    const ef = try e.until(f, .day);
    try testing.expectEqual(@as(i64, 23), ef.hours);
    try testing.expectEqual(@as(i64, 30), ef.minutes);
    const fe = try f.until(e, .day);
    try testing.expectEqual(@as(i64, -1), fe.days);
    try testing.expectEqual(@as(i64, -30), fe.minutes);
    const ef_back = try e.checkedAddSpan(ef);
    defer ef_back.deinit();
    try testing.expectEqual(f.timestamp.seconds, ef_back.timestamp.seconds);
    const fe_back = try f.checkedAddSpan(fe);
    defer fe_back.deinit();
    try testing.expectEqual(e.timestamp.seconds, fe_back.timestamp.seconds);

    // Apia skipped 2011-12-30: 2011-12-28T12:00-10:00 to 2011-12-31T11:00+14:00.
    const apia_bytes = @embedFile("fixtures/tzif/pacific-apia-2026f.tzif");
    const apia: TimeZone = try .fromTzif(testing.allocator, apia_bytes);
    defer apia.deinit();
    const g: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2011, 12, 28, 12, 0, 0, 0),
        apia,
        .compatible,
    );
    defer g.deinit();
    const h: ZonedDateTime = try .fromDateTime(
        try DateTime.init(2011, 12, 31, 11, 0, 0, 0),
        apia,
        .compatible,
    );
    defer h.deinit();
    const gh = try g.until(h, .day);
    try testing.expectEqual(@as(i64, 1), gh.days);
    try testing.expectEqual(@as(i64, 23), gh.hours);
    const hg = try h.until(g, .day);
    try testing.expectEqual(@as(i64, -2), hg.days);
    try testing.expectEqual(@as(i64, -23), hg.hours);
    const gh_back = try g.checkedAddSpan(gh);
    defer gh_back.deinit();
    try testing.expectEqual(h.timestamp.seconds, gh_back.timestamp.seconds);
    const hg_back = try h.checkedAddSpan(hg);
    defer hg_back.deinit();
    try testing.expectEqual(g.timestamp.seconds, hg_back.timestamp.seconds);
}
