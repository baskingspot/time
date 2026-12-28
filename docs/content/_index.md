+++
title = "time"
+++

Date and time in Zig: instants, civil dates, time zones, and spans.

Zig's standard library has a timestamp and a calendar, not a civil date model or a time zone database. time keeps civil values, instants, durations, and time zones as separate types, and makes each conversion between them explicit. Values are validated on construction, the module imports only `std`, and RFC 3339 text needs no allocator.

- [Civil values](#civil-values): validated `Date`, `Time`, `DateTime`, `Weekday`, and `IsoWeekDate` over the proleptic Gregorian calendar, with epoch day conversion and ISO week dates.
- [Instants and offsets](#instants-and-offsets): `Offset` and `Timestamp`, an instant as `i64` seconds plus `i32` nanoseconds, with checked conversions to and from civil time.
- [Durations and spans](#durations-and-spans): `SignedDuration` as exact seconds and nanoseconds, `Span` over ten units with `total` and `round`, and nine `RoundMode` values.
- [Time zones](#time-zones): `TimeZone` over TZif v1, v2, and v3 files and POSIX rules, `Database` for system zone files, and `AmbiguousTimestamp` for gaps and folds.
- [Zoned datetimes](#zoned-datetimes): `ZonedDateTime` with an owned zone handle, DST-aware span arithmetic, and `until` and `since`.
- [Text formats](#text-formats): `fmt.rfc3339` and `fmt.rfc9557` parse and print offsets, zones, and gap and fold resolution into caller buffers.
- [Limits](#limits): what time does not implement and where it returns an error.

The [API reference](api/) documents every public symbol.

# Getting started

## Install

Add the package to `build.zig.zon`:

```sh
zig fetch --save https://baskingspot.dev/time/v0.1.0.tar.gz
```

Then wire the module in `build.zig`:

```zig
const time = b.dependency("time", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("time", time.module("time"));
```

time builds with Zig 0.17.1 or later in the 0.17 series.

## Import it

```zig
const time = @import("time");
```

`std` has no top-level `time` namespace, so the import name does not collide.

## Read the examples

`docs/examples/root.zig` exercises every example in this guide. `just test` compiles and runs it with the module's own tests.

# Civil values

A civil value has no time zone and no offset. It is a validated field set, and reading a field cannot fail.

## Validate civil fields

`civil.Date` has public `year`, `month`, and `day` fields. `Date.init` returns `error.InvalidYear`, `error.InvalidMonth`, or `error.InvalidDay`.

`civil.Time` has public `hour`, `minute`, `second`, and `nanosecond` fields. `nanosecond` is the total nanoseconds within the second, `0..=999_999_999`, not the last three digits. `Time.init` returns `error.InvalidHour`, `error.InvalidMinute`, `error.InvalidSecond`, or `error.InvalidNanosecond`. Second 60 is rejected with `error.InvalidSecond`.

`civil.DateTime` pairs a `Date` and a `Time`. `DateTime.fromParts` takes an already validated pair.

`civil.Weekday` is Monday through Sunday, with Monday-zero and Sunday-zero offset conversions, `next`, `previous`, `since`, and `until`.

`civil.IsoWeekDate` holds an ISO week-numbering year, a week in `1..=53`, and a weekday. `Date.toIsoWeekDate` and `IsoWeekDate.toDate` convert. `IsoWeekDate.init` returns `error.InvalidWeek` for week 53 in a short year, and `error.InvalidWeekday` for a weekday past `Date.max`.

The calendar is proleptic Gregorian, year 0 included, and spans `Date.min` (`-9999-01-01`) to `Date.max` (`9999-12-31`).

## Convert calendar values

`Date.toUnixEpochDay` and `Date.fromUnixEpochDay` convert through 1970-01-01. `dayOfYear`, `daysInMonth`, `daysInYear`, `inLeapYear`, `firstOfMonth`, and `lastOfMonth` report the calendar fields.

`Date.checkedAddDays` and `checkedSubDays` take `i32` days. `tomorrow` and `yesterday` add or subtract one. `Date.checkedAdd` and `checkedSub` apply a `Span` with month-end clamping, then weeks, then days. `Date.until` and `since` return signed days as `i32`. `untilSpan` and `sinceSpan` return a `Span` in units from day through year.

Every arithmetic overflow returns `error.OutOfRange` and is checked in all build modes.

```zig
const date: time.civil.Date = try .init(2024, 2, 29);
try std.testing.expectEqual(time.civil.Weekday.thursday, date.weekday());
const next = try date.tomorrow();
try std.testing.expectEqual(time.civil.Weekday.friday, next.weekday());
const week: time.civil.IsoWeekDate = date.toIsoWeekDate();
try std.testing.expectEqual(@as(u8, 9), week.week);
```

# Instants and offsets

An `Offset` is a fixed offset from UTC in seconds. A `Timestamp` is an instant.

## Offset

`Offset.init` validates a fixed offset from UTC in seconds, from `Offset.min` (-25:59:59) to `Offset.max` (+25:59:59). Outside that range it returns `error.InvalidOffset`. `Offset.utc` is zero. Positive offsets are east of the prime meridian, and the relation is `civil_time = utc + offset`.

## Timestamp

`Timestamp` stores `seconds: i64` since the Unix epoch plus `nanoseconds: i32` in `0..=999_999_999`. `Timestamp.init` balances a negative nanosecond part into the preceding second: `(2, -999_999_999)` becomes `(1, 1)`. A nanosecond part of one second or more returns `error.InvalidNanosecond`. The bounds are `Timestamp.min` and `Timestamp.max`, chosen so every `Timestamp` with every legal `Offset` lands on a valid `DateTime`.

`Timestamp.fromSeconds`, `fromMilliseconds`, `fromMicroseconds`, and `fromNanoseconds` return `error.OutOfRange` outside the range. `toNanoseconds` returns `i128`. `order` and `eql` compare instants.

## Convert between civil time and an instant

`Timestamp.toDateTime(offset)` is infallible. `Timestamp.fromDateTime(dt, offset)` and `Offset.toTimestamp(dt)` return `error.OutOfRange` when the instant is outside `Timestamp.min..Timestamp.max`.

`Timestamp.checkedAddDuration` and `checkedSubDuration` add an exact `SignedDuration`. `Timestamp.until` and `since` return a `SignedDuration`.

```zig
const dt: time.civil.DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
const offset: time.Offset = try .init(-5 * 3600);
const ts: time.Timestamp = try .fromDateTime(dt, offset);
try std.testing.expectEqual(@as(i64, 1_710_055_800), ts.seconds);
try std.testing.expectEqual(dt, ts.toDateTime(offset));
```

# Durations and spans

## SignedDuration

`SignedDuration` stores `seconds: i64` and `nanoseconds: i32`, with the nanosecond part truncated toward zero and carrying the same sign as `seconds`. `SignedDuration.init(12, -1)` is `(11, 999_999_999)`. `asNanoseconds` returns `i128`; `asMilliseconds` and `asMicroseconds` also return `i128`.

`SignedDuration.round(unit, increment, mode)` accepts units from hour through nanosecond and increments in `1..=1_000_000_000`. Checked addition, subtraction, multiplication, division, and negation return errors rather than wrapping.

## Span

`Span` has ten public `i64` fields with zero defaults: `years`, `months`, `weeks`, `days`, `hours`, `minutes`, `seconds`, `milliseconds`, `microseconds`, and `nanoseconds`. All nonzero fields must share one sign. `Span.validate` and every operation return `error.InvalidSpan` for mixed signs.

`Unit` orders nanosecond through year, so `.year > .hour` and `Unit.next` moves toward years. `Unit.isCalendar` is true for day and above. `RoundMode` has nine values: `ceil`, `floor`, `expand`, `trunc`, `halfCeil`, `halfFloor`, `halfExpand`, `halfTrunc`, and `halfEven`.

## Relative values

Calendar units depend on a reference date or clock. Pass one in `Span.Relative`: `.date`, `.datetime`, or `.days_are_24_hours`. `total`, `round`, `toDuration`, `checkedAdd`, and `checkedSub` return `error.RelativeRequired` when a calendar unit has no relative value. `.days_are_24_hours` covers day and week, not month or year.

`Span.total(unit, options)` returns `f64`. For month and year it takes the fraction from the calendar length at the reference. `Span.round(options)` uses `largest`, `smallest` (default nanosecond), `mode` (default `halfExpand`), `increment`, and `relative`.

`Span.checkedAdd` adds the first span to the relative value, adds the second, and returns the difference with the largest unit, so month-end clamping applies once for each add. `Date.untilSpan`, `DateTime.until`, and `ZonedDateTime.until` produce spans.

```zig
const jan: time.civil.Date = try .init(2024, 1, 1);
const month: time.Span = .{ .months = 1 };
const days = try month.total(.day, .{ .relative = .{ .date = jan } });
try std.testing.expectEqual(@as(f64, 31.0), days);

const wait: time.Span = .{ .hours = 5, .minutes = 30 };
const rounded = try wait.round(.{ .smallest = .hour, .mode = .halfExpand });
try std.testing.expectEqual(@as(i64, 6), rounded.hours);
```

# Time zones

## TimeZone

`tz.TimeZone` is an owned, reference-counted handle. `TimeZone.utc()` and `TimeZone.fixed(offset)` are inline values that never allocate; TZif and POSIX zones share heap data. `clone()` adds an owner and `deinit(gpa)` drops one. Copying a handle without `clone()` leaves two owners for one reference count.

`TimeZone.fromTzif(gpa, bytes)` copies what it needs and accepts TZif v1, v2, and v3 per RFC 8536. Trailing bytes or structural violations return `error.InvalidTzif`, an unknown version returns `error.UnsupportedTzifVersion`, a bad footer returns `error.InvalidFooter`, and a bad rule returns `error.InvalidPosixTz`. Leap-second records are validated and ignored for all time arithmetic. `TimeZone.fromPosix(gpa, rule)` accepts POSIX TZ rules including the version 3 extensions: signed transition hours up to ±167 and an all-year DST rule.

`toOffset(ts)` returns the `Offset` in effect. `toOffsetInfo(ts)` adds `Dst` (`.standard` or `.daylight`) and the zone's abbreviation. `toDateTime(ts)` returns local civil time. Before the first transition the lookup uses local time type 0. At or after the last transition it uses the footer TZ rule when present, otherwise the last local time type.

## Database

`tz.Database` reads zoneinfo files through `std.Io`. It holds no allocator and no `Io`; every method takes them as arguments. `Database.Options` sets `dir` (the zoneinfo root), `tz` (the `TZ` value used by `getLocal`), and `tzdir`. With no root, it looks in `/usr/share/zoneinfo` and then `/etc/zoneinfo`.

`Database.get(gpa, io, name)` rejects absolute paths and `..` components, reads `<root>/<name>`, caches the parsed handle, and returns an owned clone with `name()` set. `getLocal(gpa, io)` strips a leading `:` from `TZ`, reads an absolute path directly, loads a name under the root, or parses any other value as a POSIX rule. With no `TZ`, it reads `/etc/localtime`. A missing zone path returns `error.ZoneNotFound`; any other I/O error returns `error.ZoneUnreadable`.

```zig
var db: time.tz.Database = try .init(gpa, io, .{ .tz = "America/New_York" });
defer db.deinit(gpa);
const zone = try db.getLocal(gpa, io);
defer zone.deinit(gpa);
```

## Gaps and folds

`TimeZone.toAmbiguousTimestamp(dt)` pairs a civil datetime with its offset ambiguity. `AmbiguousOffset` is `.unambiguous`, `.gap{before, after}`, or `.fold{before, after}`. `AmbiguousTimestamp.resolve(disambiguation)` chooses an instant; `TimeZone.toTimestamp(dt, disambiguation)` does the same in one step.

| Case        | `compatible` | `earlier` | `later`  | `reject`              |
| ----------- | ------------ | --------- | -------- | --------------------- |
| unambiguous | the offset   | same      | same     | same                  |
| gap         | `before`     | `after`   | `before` | `error.AmbiguousGap`  |
| fold        | `before`     | `before`  | `after`  | `error.AmbiguousFold` |

In a gap, `compatible` uses the `before` offset, which lands on the civil time after the gap. In a fold, `compatible` uses the earlier occurrence. `reject` returns `error.AmbiguousGap` or `error.AmbiguousFold`. `resolve` can also return `error.OutOfRange` near `DateTime.min` or `DateTime.max`.

For example, `2024-03-10T02:30` in `America/New_York` resolves with `compatible` to `07:30Z`. In the fold at `2024-11-03T01:30`, `earlier` gives `05:30Z` and `later` gives `06:30Z`.

```zig
const gap_dt: time.civil.DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
const amb = zone.toAmbiguousTimestamp(gap_dt);
try std.testing.expectEqual(@as(i64, 1_710_055_800), (try amb.resolve(.compatible)).seconds);
try std.testing.expectError(error.AmbiguousGap, amb.resolve(.reject));
```

# Zoned datetimes

## Fields and ownership

`ZonedDateTime` pairs the instant, the offset in effect, and the civil time with the zone. Its public fields are `timestamp`, `offset`, `datetime`, and `zone`. `init(timestamp, zone)` derives the offset and civil time and clones the zone. `fromDateTime(dt, zone, disambiguation)` resolves civil time through the zone. `withTimeZone(zone)` keeps the instant and recomputes the rest.

Every `TimeZone` argument is borrowed: the callee clones it into the returned `ZonedDateTime`, and the caller still owns and deinits the handle it passed. `clone()` adds an owner, and `deinit(gpa)` drops one.

`date`, `time`, `weekday`, and `timeZone` read the fields. `startOfDay`, `endOfDay`, `tomorrow`, `yesterday`, `firstOfMonth`, and `lastOfMonth` resolve the civil result with `compatible` disambiguation, so a midnight gap picks the first valid instant of the day.

## DST-aware arithmetic

`checkedAddSpan` applies the calendar part to the civil datetime, resolves it with `compatible` disambiguation, then adds any time part to the instant. A span of only time units adds to the instant directly. `checkedSubSpan` negates the span.

`checkedAddDuration` and `checkedSubDuration` add or subtract an exact `SignedDuration` on the instant and recompute the offset and civil time. Adding `.days = 1` across a spring-forward transition keeps the local clock time and adds 23 elapsed hours in `America/New_York`. Adding `.hours = 24` adds 24 elapsed hours and lands one hour later on the clock.

## Differences

`durationUntil` and `durationSince` return an exact `SignedDuration`. `until(other, largest)` and `since(other, largest)` return a `Span`. With `largest` at hour or smaller, the span comes from the exact instant difference.

Calendar units require equivalent zones: both named with the same name, the same handle, or the same fixed offset. Different zones return `error.DifferentTimeZones`. Around gaps and folds, the calendar difference borrows a day so the returned span adds back to the end instant.

```zig
const start: time.ZonedDateTime = try .fromDateTime(
    try time.civil.DateTime.init(2024, 3, 9, 12, 0, 0, 0),
    zone,
    .compatible,
);
defer start.deinit(gpa);
const next = try start.checkedAddSpan(.{ .days = 1 });
defer next.deinit(gpa);
try std.testing.expectEqual(@as(i32, -4 * 3600), next.offset.seconds);
try std.testing.expectEqual(@as(i64, 23 * 3600), start.durationUntil(next).seconds);
const day = try start.until(next, .day);
try std.testing.expectEqual(@as(i64, 1), day.days);
```

# Text formats

## RFC 3339

`fmt.rfc3339.parseTimestamp(input)` accepts exactly the date-time grammar of RFC 3339 section 5.6 over the whole input: `YYYY-MM-DD[Tt]HH:MM:SS[.fraction](Z|z|+HH:MM|-HH:MM)`. `T` and `t` are accepted, and so are `Z` and `z`. A space separator is rejected. Offsets require a colon, with hours `00..=23` and minutes `00..=59`. `-00:00` is accepted as offset zero.

`parseDateTimeParts` returns the civil fields, the offset, and an `offset_unknown` marker without range-checking the instant. Fractions have one to nine digits and pad on the right; an empty fraction or ten or more digits returns `error.InvalidFraction`. Second 60 returns `error.InvalidTime`. Other parse errors are `error.InvalidFormat`, `error.InvalidDate`, `error.InvalidOffset`, and `error.OutOfRange`.

`formatTimestamp(ts, buf)` prints UTC into a caller buffer: `YYYY-MM-DDTHH:MM:SS[.fraction]Z`, with trailing zeros removed and no fraction when nanoseconds are zero. A year outside `0000..=9999` returns `error.OutOfRange`. A short buffer returns `error.NoSpaceLeft`. Neither function allocates or does I/O.

```zig
const ts = try time.fmt.rfc3339.parseTimestamp("2024-06-15T12:34:56.1234Z");
var buf: [32]u8 = undefined;
const text = try time.fmt.rfc3339.formatTimestamp(ts, &buf);
try std.testing.expectEqualStrings("2024-06-15T12:34:56.1234Z", text);
```

## RFC 9557

`fmt.rfc9557.parseZonedDateTime(db, gpa, io, input, options)` parses strict RFC 9557 section 4.1: an RFC 3339 date-time, a required annotation `[Zone]` or `[±HH:MM]`, and zero or more suffix tags. A critical `!` is accepted. Temporal-only forms such as offset-less time, date-only text, a space separator, and compact fields return `error.InvalidFormat`. Unknown elective suffix tags are ignored. An unknown critical tag or a critical `u-ca` returns `error.UnsupportedAnnotation`. A missing annotation returns `error.MissingTimeZoneAnnotation`. A zone name is looked up in `db`; a numeric annotation builds a fixed zone.

`ParseOptions` sets `disambiguation` and `offset_conflict`. `Z` and `-00:00` assert the UTC instant and leave the local offset to the zone. A numeric offset asserts the local offset, and a disagreement with the zone is resolved by `OffsetConflict`:

- `reject` (the default) returns `error.OffsetConflict`.
- `always_offset` keeps the instant from the parsed offset.
- `always_time_zone` ignores the numeric offset and resolves civil time through the zone.
- `prefer_offset` uses the parsed offset when it is valid for the zone, and otherwise resolves through the zone.

Offset matching compares the zone offset rounded to the nearest minute with the parsed minute offset, so printed historical LMT values round-trip.

`printZonedDateTime(zdt, buf)` writes the civil time at the zoned offset, a numeric offset as `±HH:MM` (`+00:00` for zero), a trimmed fraction, and the annotation: `[name()]` for a named zone, or `[±HH:MM]` otherwise. A sub-minute offset rounds to the nearest minute on print. A year outside `0000..=9999` or an offset beyond `23:59` returns `error.OutOfRange`. A short buffer returns `error.NoSpaceLeft`.

```zig
var zdt = try time.fmt.rfc9557.parseZonedDateTime(
    &db,
    gpa,
    io,
    "2024-06-15T12:34:56.123-04:00[America/New_York]",
    .{},
);
defer zdt.deinit(gpa);
var buf: [64]u8 = undefined;
const text = try time.fmt.rfc9557.printZonedDateTime(zdt, &buf);
try std.testing.expectEqualStrings(
    "2024-06-15T12:34:56.123-04:00[America/New_York]",
    text,
);
```

# Limits

time leaves out the following forms and operations. Each one returns an error or has no symbol.

- `Span.total` and `Span.round` take a civil `Date` or `DateTime` relative, not a `ZonedDateTime`. `ZonedDateTime.round` does not exist. Use `ZonedDateTime.until` and `ZonedDateTime.durationUntil` for zoned differences.
- `strftime`, RFC 2822, and ISO 8601 duration text are not implemented. `fmt` holds only RFC 3339 and RFC 9557.
- Recurrence and series iteration are not implemented.
- Time zone data is not bundled. `tz.Database` reads host zoneinfo files. The Windows registry lookup and the Android concatenated database are not implemented.
- Leap seconds are rejected or ignored. `Time.init` rejects second 60 with `error.InvalidSecond`, and RFC 3339 parsing rejects it with `error.InvalidTime`. TZif leap-second records are validated and ignored; there is no leap-second table and no TAI scale.
- RFC 3339 printing always emits UTC with `Z` and a four-digit year. Expanded years are not implemented, and `formatTimestamp` rejects years outside `0000..=9999` with `error.OutOfRange`.
- `Timestamp` and `DateTime` cover years `-9999..=9999` with offset room, and `Date` arithmetic returns `error.OutOfRange` outside `Date.min..Date.max`. Every overflow is checked in all build modes.
- `Span` has no zoned relative mode. DST-aware differences come from `ZonedDateTime.until`, and `Span` rounding uses a civil relative value.
