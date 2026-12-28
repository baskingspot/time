# time design: milestone 1

Date: 2026-12-28. Status: milestones 1 and 2 implemented. The API below matches
`src/`; see `CHANGELOG.md` for the landed surface. Sources: `research/zeit-vs-jiff.md`, `baskingspot/ideas#31`,
jiff `91ca39d` (`DESIGN.md` and `crates/jiff/src`), Ben Joffe's
date and time articles at https://www.benjoffe.com/ (fast-date, fast-date-64,
fast-leap-year, fast-day-of-week, fast-time-of-day, fast-iso-week-date, and
fast-floordiv), RFC 3339, RFC 8536, and IANA tzdata 2026f on this host
(`/etc/zoneinfo`).

## Scope

Milestone 1 ships:

- civil layer: validated `Date`, `Time`, `DateTime`, `Weekday`, `IsoWeekDate`,
  day arithmetic, ISO week conversion;
- `Offset` (validated seconds east of UTC) and `Timestamp` (`i64` seconds plus
  `i32` nanoseconds, normalized);
- `TimeZone`: TZif v1, v2, v3 parse, POSIX TZ rules, system discovery, offset
  lookup, `AmbiguousTimestamp` with `Disambiguation`;
- strict RFC 3339 parse and UTC print into a caller buffer;
- tests, fixtures, fuzz targets, and bench rows for the above.

Not in milestone 1: `Span`, `SignedDuration`, relative/calendar arithmetic,
rounding, `ZonedDateTime`, RFC 9557, strftime, RFC 2822, bundled tzdata,
Windows registry lookup, parsing bare ISO 8601 dates or times. The API leaves
room for all of them.

## Layers and files

Dependency direction is one way. A lower layer never imports a higher one.

```
src/civil/{Date,Time,DateTime,IsoWeekDate}.zig, weekday.zig, calendar.zig
                                                        imports std, civil only
src/Offset.zig                                          imports std only
src/Timestamp.zig                                       imports std, civil, Offset
src/tz/{ZoneInfo,Tzif,Posix,Ambiguous,TimeZone,Database}.zig
                                                        imports std, civil, Offset, Timestamp
src/fmt/rfc3339.zig                                     imports std, civil, Timestamp
src/root.zig                                            re-exports everything
```

`Offset` is a leaf beside civil, not a tz type: `Timestamp.toDateTime` takes a
validated `Offset`, which keeps civil -> instant conversion on the higher side
of the layering and makes `Timestamp.toDateTime` infallible.

`root.zig` is written by time-lead only. Public shape:

```zig
pub const civil = @import("civil.zig");   // Date, Time, DateTime, Weekday, IsoWeekDate
pub const Offset = @import("Offset.zig");
pub const Timestamp = @import("Timestamp.zig");
pub const tz = @import("tz.zig");         // TimeZone, Database, AmbiguousOffset,
                                          // AmbiguousTimestamp, Disambiguation,
                                          // OffsetInfo, Dst
pub const fmt = @import("fmt.zig");       // rfc3339
```

Internal files (`Tzif`, `Posix`, `ZoneInfo`) are not re-exported; tests import
them relatively. Lower layers import relative paths
(`@import("../civil/Date.zig")`), not `root.zig`.

## Civil layer

`src/civil/Date.zig`:

```zig
pub const Date = struct {
    year: i16, // -9999..=9999
    month: u8, // 1..=12
    day: u8,   // 1..=daysInMonth
    pub const min: Date = .{ .year = -9999, .month = 1, .day = 1 };
    pub const max: Date = .{ .year = 9999, .month = 12, .day = 31 };
    pub fn init(year: i16, month: u8, day: u8) Error!Date;
    pub fn fromUnixEpochDay(days: i32) Error!Date;
    pub fn toUnixEpochDay(self: Date) i32;
    pub fn weekday(self: Date) Weekday;
    pub fn dayOfYear(self: Date) u16;      // 1..=366
    pub fn daysInMonth(self: Date) u8;
    pub fn daysInYear(self: Date) u16;
    pub fn inLeapYear(self: Date) bool;
    pub fn firstOfMonth(self: Date) Date;
    pub fn lastOfMonth(self: Date) Date;
    pub fn checkedAddDays(self: Date, days: i32) Error!Date;
    pub fn checkedSubDays(self: Date, days: i32) Error!Date;
    pub fn tomorrow(self: Date) Error!Date;
    pub fn yesterday(self: Date) Error!Date;
    pub fn until(self: Date, other: Date) i32;  // other - self
    pub fn since(self: Date, other: Date) i32;  // self - other
    pub fn toIsoWeekDate(self: Date) IsoWeekDate;
    pub fn fromIsoWeekDate(w: IsoWeekDate) Date;
};
```

`src/civil/calendar.zig` holds the pure calendar math (`isLeapYear`,
`daysInMonth`, `daysFromCivil`, `civilFromDays`, `weekdayIndex`,
`isLongIsoWeekYear`). `civil.zig` re-exports `civil.isLeapYear` and
`civil.daysInMonth`; `Date.isLongIsoWeekYear` is not a method. `weekday.zig`
holds the `Weekday` enum and its methods, lowercase because the file has no
top-level fields (ziglint Z040).

The proleptic Gregorian calendar includes year `0`. Conversion to and from
Unix epoch days, leap years, weekdays, time of day, and ISO week dates use
Ben Joffe's algorithms: fast-date-64 for `civilFromDays` (with the article's
ARM and x64 scales), the fast-date inverse for `daysFromCivil`, fast-leap-year
for `isLeapYear`, fast-day-of-week for `weekdayIndex`, fast-time-of-day for
`Timestamp` clock parts, fast-iso-week-date for `Date.toIsoWeekDate` and
`IsoWeekDate.toDate`, and the Robison `/100` floor division from fast-floordiv
for the ISO week algorithms. Howard Hinnant's days-from-civil and
civil-from-days functions remain as test-only references, alongside the
day-of-year reference for ISO week conversion. The epoch day range is
-4,371,587..=2,932,896 (`Date.min..Date.max`, 7,304,483 days). Weekday derives
from epoch day with 1970-01-01 = Thursday (`-9999-01-01` is Monday,
`9999-12-31` is Friday).

`src/civil/Time.zig`:

```zig
pub const Time = struct {
    hour: u8,       // 0..=23
    minute: u8,     // 0..=59
    second: u8,     // 0..=59 (60 rejected)
    nanosecond: u32, // total subsecond, 0..=999_999_999
    pub const min: Time = .{ .hour = 0, .minute = 0, .second = 0, .nanosecond = 0 };
    pub const max: Time = .{ .hour = 23, .minute = 59, .second = 59, .nanosecond = 999_999_999 };
    pub fn init(hour: u8, minute: u8, second: u8, nanosecond: u32) Error!Time;
};
```

`nanosecond` is the total nanosecond within the second, not the last three
digits (jiff's `nanosecond()` is 0..=999 and `subsec_nanosecond()` is the
total; we keep one field, the total).

`src/civil/DateTime.zig`:

```zig
pub const DateTime = struct {
    date: Date,
    time: Time,
    pub const min: DateTime = .{ .date = Date.min, .time = Time.min };
    pub const max: DateTime = .{ .date = Date.max, .time = Time.max };
    pub fn init(year: i16, month: u8, day: u8,
                hour: u8, minute: u8, second: u8, nanosecond: u32) Error!DateTime;
    pub fn fromParts(date: Date, time: Time) DateTime;
    pub fn weekday(self: DateTime) Weekday;
    pub fn startOfDay(self: DateTime) DateTime;
    pub fn endOfDay(self: DateTime) DateTime;
    pub fn checkedAddDays(self: DateTime, days: i32) Error!DateTime;
    pub fn checkedSubDays(self: DateTime, days: i32) Error!DateTime;
};
```

`src/civil/weekday.zig`:

```zig
pub const Weekday = enum(u8) {
    monday, tuesday, wednesday, thursday, friday, saturday, sunday,
    pub fn toMondayZeroOffset(self: Weekday) u8;
    pub fn fromMondayZeroOffset(offset: u8) Error!Weekday;
    pub fn toSundayZeroOffset(self: Weekday) u8;
    pub fn fromSundayZeroOffset(offset: u8) Error!Weekday;
    pub fn next(self: Weekday) Weekday;
    pub fn previous(self: Weekday) Weekday;
    pub fn since(self: Weekday, other: Weekday) i8;   // 0..=6
    pub fn until(self: Weekday, other: Weekday) i8;   // 0..=6
};
```

`src/civil/IsoWeekDate.zig`:

```zig
pub const IsoWeekDate = struct {
    year: i16,       // -9999..=9999
    week: u8,        // 1..=53, 53 only in a long year
    weekday: Weekday,
    pub const min: IsoWeekDate = .{ .year = -9999, .week = 1, .weekday = .monday };
    pub const max: IsoWeekDate = .{ .year = 9999, .week = 52, .weekday = .friday };
    pub fn init(year: i16, week: u8, weekday: Weekday) Error!IsoWeekDate;
    pub fn fromDate(date: Date) IsoWeekDate;
    pub fn toDate(self: IsoWeekDate) Date;
    pub fn weeksInYear(self: IsoWeekDate) u8;
};
pub fn isLongIsoWeekYear(year: i16) bool;
```

`IsoWeekDate.init` rejects week 53 in a short year and rejects week 52
Saturday/Sunday in year 9999, so `toDate` is infallible and stays inside
`Date.min..Date.max`. `Date.min` is `-9999-W01-1`. Long years follow the
400-year cycle (a year is long when it ends on Thursday, or ends on Friday in
a leap year).

Civil fields are public and validated by `init`; Zig has no private fields.
Read them directly (`.year`, `.hour`). Every arithmetic overflow is
`error.OutOfRange`, checked in all build modes, never wrapping.

## Offset and Timestamp

`src/Offset.zig`:

```zig
pub const Offset = struct {
    seconds: i32, // -93599..=93599 (25:59:59 west .. 25:59:59 east)
    pub const min: Offset = .{ .seconds = -93599 };
    pub const max: Offset = .{ .seconds = 93599 };
    pub const utc: Offset = .{ .seconds = 0 };
    pub fn init(seconds: i32) Error!Offset; // error.InvalidOffset
    pub fn toDateTime(self: Offset, ts: Timestamp) DateTime;
    pub fn toTimestamp(self: Offset, dt: DateTime) Error!Timestamp;
};
```

The range matches jiff's `OffsetTotalSeconds` and covers every historical
Zolotoy/IANA local offset (the RFC 8536 SHOULD range is -89999..=93599; we
accept up to ±93599 and reject TZif `utoff` outside it). `Offset.toTimestamp`
returns the same errors as `Timestamp.fromDateTime`.

`src/Timestamp.zig`:

```zig
pub const Timestamp = struct {
    seconds: i64,
    nanoseconds: i32, // normalized: always 0..=999_999_999
    pub const min: Timestamp = .{ .seconds = -377705023201, .nanoseconds = 0 };
    pub const max: Timestamp = .{ .seconds = 253402207200, .nanoseconds = 999_999_999 };
    pub const unix_epoch: Timestamp = .{ .seconds = 0, .nanoseconds = 0 };
    pub fn init(seconds: i64, nanoseconds: i32) Error!Timestamp;
    pub fn fromSeconds(seconds: i64) Error!Timestamp;
    pub fn fromMilliseconds(milliseconds: i64) Error!Timestamp;
    pub fn fromMicroseconds(microseconds: i64) Error!Timestamp;
    pub fn fromNanoseconds(nanoseconds: i128) Error!Timestamp;
    pub fn toNanoseconds(self: Timestamp) i128;
    pub fn toDateTime(self: Timestamp, offset: Offset) DateTime;
    pub fn fromDateTime(dt: DateTime, offset: Offset) Error!Timestamp;
    pub fn order(self: Timestamp, other: Timestamp) std.math.Order;
    pub fn eql(self: Timestamp, other: Timestamp) bool;
};
```

Representation is the jiff model: `value = seconds + nanoseconds` with
`nanoseconds` in `0..=999_999_999`, so field order gives correct comparison
(`a.seconds < b.seconds` or equal seconds and `a.nanoseconds < b.nanoseconds`).
`Timestamp.init` accepts `nanoseconds` in `-999_999_999..=999_999_999` and
normalizes with floor division: `seconds += floorDiv(nanoseconds, 1_000_000_000)`
and `nanoseconds = mod(nanoseconds, 1_000_000_000)`. So `(2, -999_999_999)`
becomes `(1, 1)`, `(-2, 999_999_999)` stays `(-2, 999_999_999)` (it is
-1.000000001 s), and `(2, 1_500_000_000)` is rejected with
`error.InvalidNanosecond` (more than 1 s is not a fractional part).

`min`/`max` are the jiff bounds chosen so that any `Timestamp` combined with
any legal `Offset` yields a civil `DateTime` in range:
`min = -377705116800 - (-93599)` and `max = 253402300799 - 93599`. As a
consequence `Timestamp.toDateTime(offset)` is infallible for every validated
`Offset`. The reverse direction can fail near the civil limits:
`9999-12-31T23:59:59.999999999` with offset `+25:59:59` is outside the
`Timestamp` range and returns `error.OutOfRange`, matching jiff
(`crates/jiff/src/timestamp.rs::new` docs and `crates/jiff-core/src/bounds.rs`).

`Timestamp.toDateTime(offset)` computes `local_seconds = seconds + offset.seconds`
(floor) and splits into epoch day and second of day; `fromDateTime` computes
`seconds = local_epoch_seconds - offset.seconds` and checks `min..=max`.
No civil type imports `Timestamp` or `Offset`.

## Time zone layer

### Types and ownership

`TimeZone` is an owned handle. Fixed-offset and UTC zones are inline values
that never allocate; TZif and POSIX zones are reference-counted heap handles
that store the caller's `gpa` and free their arrays when the last owner goes.
`clone()` returns a new owner (atomic increment); `deinit()` drops one owner.
Copying a zone pointer without `clone()` is a bug. `Database` caches handles
and returns clones; `Database.deinit()` drops its references.

```zig
pub const Dst = enum { standard, daylight };
pub const OffsetInfo = struct {
    offset: Offset,
    dst: Dst,
    abbreviation: []const u8, // borrowed from the zone; valid while the zone lives
};

pub const TimeZone = struct {
    pub fn utc(gpa: Allocator) TimeZone;
    pub fn fixed(gpa: Allocator, offset: Offset) TimeZone;
    pub fn fromPosix(gpa: Allocator, rule: []const u8) Error!TimeZone;
    pub fn fromTzif(gpa: Allocator, bytes: []const u8) Error!TimeZone;
    pub fn clone(self: TimeZone) TimeZone;
    pub fn deinit(self: TimeZone) void;
    pub fn name(self: TimeZone) ?[]const u8; // IANA name when known
    pub fn toOffset(self: TimeZone, ts: Timestamp) Offset;
    pub fn toOffsetInfo(self: TimeZone, ts: Timestamp) OffsetInfo;
    pub fn toDateTime(self: TimeZone, ts: Timestamp) DateTime;
    pub fn toAmbiguousTimestamp(self: TimeZone, dt: DateTime) AmbiguousTimestamp;
    pub fn toTimestamp(self: TimeZone, dt: DateTime, d: Disambiguation) Error!Timestamp;
};
```

`fromTzif` copies everything it needs; the caller's bytes are dead after it
returns. `name()` is null for fixed/posix/unnamed-TZif zones and set by
`Database.get` (and later RFC 9557).

### Ambiguity

```zig
pub const Disambiguation = enum { compatible, earlier, later, reject };
pub const AmbiguousOffset = union(enum) {
    unambiguous: Offset,
    gap: struct { before: Offset, after: Offset },
    fold: struct { before: Offset, after: Offset },
};
pub const AmbiguousTimestamp = struct {
    datetime: DateTime,
    offset: AmbiguousOffset,
    pub fn resolve(self: AmbiguousTimestamp, d: Disambiguation) Error!Timestamp;
};
```

For a chosen offset `o`, the candidate instant is
`local_epoch_seconds - o.seconds`. `before` is the offset in effect immediately
before the transition; `after` is the offset in effect at and after the
transition. Policies:

| Case        | compatible                          | earlier                    | later                    | reject                |
| ----------- | ----------------------------------- | -------------------------- | ------------------------ | --------------------- |
| unambiguous | the offset                          | same                       | same                     | same                  |
| gap         | `before` (civil time after the gap) | `after` (earlier instant)  | `before` (later instant) | `error.AmbiguousGap`  |
| fold        | `before` (earlier occurrence)       | `before` (earlier instant) | `after` (later instant)  | `error.AmbiguousFold` |

This is jiff's table (`crates/jiff/src/tz/ambiguous.rs:486-780`): on a gap
`2024-03-10T02:30` in `America/New_York`, compatible resolves to
`07:30Z` (which is `03:30-04:00`, the civil time after the gap); earlier to
`06:30Z`; later to `07:30Z`. On a fold `2024-11-03T01:30`, compatible and
earlier give `05:30Z` (`-04:00`), later gives `06:30Z` (`-05:00`).
`resolve` can also return `error.OutOfRange` near `DateTime.min/max`.

### TZif rules

Parsing is pure over `[]const u8`. Version `NUL` (v1, 32-bit block only),
`'2'`, and `'3'` are accepted; any other version byte is
`error.UnsupportedTzifVersion`. For v2/v3, the v1 header and its block are
validated structurally and skipped, then the v2+ header/block (64-bit times)
and footer are parsed. Input must be consumed exactly; trailing bytes are
`error.InvalidTzif`.

RFC 8536 MUSTs enforced as `error.InvalidTzif` (v1/v2 difference in time width
noted):

- header magic `TZif`; version 0, '2', or '3'; both headers agree in v2/v3;
- `typecnt != 0`, `charcnt != 0`; `isstdcnt` and `isutcnt` are 0 or `typecnt`;
- section lengths fit in the input with no overflow (counts are u32; do all
  arithmetic in u64 and check before slicing);
- transition times strictly ascending; each transition type index `< typecnt`;
- each local time type: `utoff != -2^31`, `|utoff| <= 93599` (our `Offset`
  range; RFC SHOULD is -89999..=93599), dst flag 0 or 1, designation index
  `< charcnt` with a NUL at or after it;
- designations end in NUL; designation length is not capped (RFC 8536 says
  SHOULD 3..6, not MUST);
- leap-second records: `occur >= 0`, later occurrences at least 2,419,199 s
  apart, first `corr` is ±1, adjacent corrections differ by exactly 1; parse
  and validate them, then ignore them for all time arithmetic;
- indicators are 0 or 1; UT/local = 1 requires standard/wall = 1;
- footer in v2/v3: starts and ends with `\n`, no NUL inside; an empty TZ
  string is valid; a nonempty one must parse as a POSIX TZ string
  (`error.InvalidPosixTz`); missing newline is `error.InvalidFooter`.

Offset lookup semantics (RFC 8536 §3.2): for timestamp `t` strictly before the
first transition, use local time type 0 (in real tzdata that is LMT, so
`America/New_York` at 1850-01-01 is -17762 s, `1849-12-31T19:03:58` local);
for `t` at or after the last transition, use the footer TZ string when
nonempty, otherwise the last transition's type; with no transitions, evaluate
the footer when present, else type 0. Lookup binary-searches transition times.
Files with leap-second records (e.g. `right/America/New_York`) follow the same
rules with their transition times read as POSIX time; no leap correction is
applied.

The POSIX TZ parser supports std offset (sign inverted per POSIX), optional
DST name and offset (default 1 h less than std), `start[/time],end[/time]`
rules `Jn`, `n`, `M.m.w.d` with `w` 1..5 (5 = last), times `[+-]hh[:mm[:ss]]`,
quoted `<...>` names, and RFC 8536 §3.3.1 v3 extensions (signed hours up to
±167, and the all-year DST rule). `fromPosix` accepts the same grammar.

### Database and system discovery

Disk access uses `std.Io`, passed explicitly. The environment is passed
explicitly too (Zig 0.17 has no global `getenv`); the library never reads
process globals or keeps a global cache.

```zig
pub const Database = struct {
    pub const Options = struct {
        dir: ?[]const u8 = null, // zoneinfo root; null = default system dirs
        tz: ?[]const u8 = null,  // TZ value for getLocal
        tzdir: ?[]const u8 = null, // TZDIR value
    };
    pub fn init(gpa: Allocator, io: Io, options: Options) !Database;
    pub fn deinit(self: *Database) void;
    pub fn get(self: *Database, name: []const u8) Error!TimeZone;
    pub fn getLocal(self: *Database) Error!TimeZone;
};
```

`get(name)` rejects absolute paths and `..` components, reads
`<root>/<name>` (using `dir` or the discovered root), parses via `fromTzif`,
caches by name, and returns an owned clone with `name()` set. `getLocal`
resolves `options.tz`: a leading `:` is stripped; an absolute path is loaded
directly; a name containing `/` or matching a zone file under the root is
loaded from the root; anything else is parsed as a POSIX TZ rule. If `tz` is
null, read `/etc/localtime` as a TZif file. Default roots in order:
`/usr/share/zoneinfo`, `/etc/zoneinfo` (this host has `/etc/zoneinfo ->
/etc/static/zoneinfo` with tzdata 2026f in `tzdata.zi`). File open/read
errors map to `error.ZoneNotFound` (missing path) or `error.ZoneUnreadable`
(any other I/O failure). No Android concatenated database, Windows, or wasm in
milestone 1.

## Text layer: RFC 3339

`src/fmt/rfc3339.zig`, pure `[]const u8` parsing and caller-buffer printing,
no allocator:

```zig
pub const Error = error{
    InvalidFormat,
    InvalidDate,
    InvalidTime,
    InvalidFraction,
    InvalidOffset,
    OutOfRange,
};
pub fn parseTimestamp(input: []const u8) Error!Timestamp;
pub fn formatTimestamp(ts: Timestamp, buf: []u8) error{ NoSpaceLeft, OutOfRange }![]const u8;
```

Grammar is RFC 3339 §5.6: `YYYY-MM-DD[Tt]HH:MM:SS[.fraction]([Zz]|±HH:MM)`,
exactly the whole input. ABNF literals are case-insensitive, so `T`/`t` and
`Z`/`z` are accepted; a space separator is rejected (not in the ABNF).
`-00:00` is accepted as offset 0 (RFC 3339 §4.3 marks it unknown local
offset; the instant is UTC) and `+00:00` likewise. Offsets require the colon
and range `00..=23` hours and `00..=59` minutes; seconds in an offset are not
in the grammar. Fraction: one to nine digits, right-padded to nanoseconds;
empty fraction or ten or more digits is `error.InvalidFraction` (RFC 3339
allows arbitrary digits; the nanosecond profile rejects more than nine, as
jiff does at `crates/jiff/src/fmt/util.rs:760-765`). Second `60` is rejected
with `error.InvalidTime` (next section). Invalid calendar dates are
`error.InvalidDate`; hour 24, minute/second out of range are `error.InvalidTime`;
an offset outside ranges is `error.InvalidOffset`; wrong separators, missing
fields, signs or five-digit years, and trailing bytes are `error.InvalidFormat`.
A syntactically valid timestamp whose instant falls outside `Timestamp.min..Timestamp.max`
(e.g. `9999-12-31T23:59:59-23:59`) is `error.OutOfRange`.

`formatTimestamp` prints UTC: four-digit year `0000`..`9999`, zero-padded
fields, `T`, `SS`, fraction only when nanoseconds are nonzero and with
trailing zeros trimmed, then `Z`. A `Timestamp` whose UTC year is outside
`0000..9999` returns `error.OutOfRange` (expanded-year printing waits for
RFC 9557/Temporal text). Buffer too small is `error.NoSpaceLeft`.
`formatTimestamp` also returns `error.OutOfRange` for a hand-built
`Timestamp` whose `nanoseconds` is outside `0..=999_999_999` or whose
`seconds` is outside `Timestamp.min..Timestamp.max`.

## Leap-second policy

One rule everywhere: second `60` is rejected (`error.InvalidSecond` in
`Time.init`, `error.InvalidTime` in RFC 3339 parse). RFC 3339 §5.6 permits
second 60 at leap-second points; jiff's Temporal parser clamps 60 to 59
(`crates/jiff/src/fmt/temporal/parser.rs:826-830`), which silently changes an
instant. Rejecting is the strict choice and matches the direction.
TZif leap-second records are validated per RFC 8536 and ignored; there is no
leap-second table and no TAI scale in milestone 1.

## Error model

Plain Zig error unions with named tags; no diagnostics struct in milestone 1.

| Layer                                                                                 | Error set                                                                                                                                          |
| ------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- |
| civil constructors                                                                    | `InvalidYear`, `InvalidMonth`, `InvalidDay`, `InvalidHour`, `InvalidMinute`, `InvalidSecond`, `InvalidNanosecond`, `InvalidWeek`, `InvalidWeekday` |
| civil arithmetic / conversions                                                        | `OutOfRange`                                                                                                                                       |
| `Offset.init`                                                                         | `InvalidOffset`                                                                                                                                    |
| `Timestamp.init`                                                                      | `InvalidNanosecond`, `OutOfRange`                                                                                                                  |
| `Timestamp.fromSeconds` / `fromMilliseconds` / `fromMicroseconds` / `fromNanoseconds` | `OutOfRange`                                                                                                                                       |
| `Timestamp.fromDateTime`                                                              | `OutOfRange`                                                                                                                                       |
| TZif parse                                                                            | `InvalidTzif`, `UnsupportedTzifVersion`, `InvalidFooter`, `InvalidPosixTz`                                                                         |
| `fromPosix`                                                                           | `InvalidPosixTz`                                                                                                                                   |
| `Database`                                                                            | `ZoneNotFound`, `ZoneUnreadable`, plus TZif/Posix parse errors and `OutOfMemory`                                                                   |
| `AmbiguousTimestamp.resolve` / `toTimestamp`                                          | `AmbiguousGap`, `AmbiguousFold`, `OutOfRange`                                                                                                      |
| RFC 3339 parse                                                                        | `InvalidFormat`, `InvalidDate`, `InvalidTime`, `InvalidFraction`, `InvalidOffset`, `OutOfRange`                                                    |
| RFC 3339 print                                                                        | `NoSpaceLeft`, `OutOfRange`                                                                                                                        |

Every allocating constructor can also return `error.OutOfMemory`.

`error.OutOfRange` is the one tag for a numeric result outside the
representable range; constructor tags name the offending field. All arithmetic
is checked in every build mode; no input can panic or trap.

## Verification

Fixtures live under `src/fixtures/` so `@embedFile` works and the tarball ships
them. Attribution goes in `THIRD_PARTY.md`: BurntSushi/jiff at `91ca39d`
(Unlicense OR MIT) for TZif fixtures and civil/Temporal vectors; rockorager/zeit
at `af441f5` (MIT) for TZif/POSIX ideas only; IANA tzdata 2026f (public domain)
for system zone files.

Caution: none of jiff's testdata files is actually TZif v1 (all start `TZif2`);
jiff's v1 test is the same bytes with byte 4 forced to 0. We ship a real v1
file (v1 block only, version byte 0) plus the byte-4-forced case.

Sources of truth: RFC 3339 §5.6 ABNF, RFC 8536, jiff `DESIGN.md` and parser,
Python 3 `zoneinfo`/`datetime`, libc `TZ`, tzdata 2026f. No oracle runs in CI;
`scripts/gen_fixtures.py` regenerates checked-in vectors and tests read only the
committed data.

Coverage:

- RFC 3339: valid/invalid table with exact `(seconds, nanoseconds)`
  expectations, boundary dates (0000, 9999, leap years 2000/2024 vs 1900/2023),
  offsets ±23:59, `-00:00`, lowercase `t`/`z`, fractions 1..9 digits, 10+
  rejected, second 60 rejected, space/short-offset rejected. Print round-trips
  and buffer-too-small.
- Civil: every month length and leap rule, weekday over a range of epoch days,
  ISO week dates incl. 53-week years and year boundaries, day arithmetic
  across negative epoch, exhaustive epoch-day round-trip over
  `Date.min..Date.max`, Joffe-vs-Hinnant equivalence over every day for 800
  years plus random and extreme dates across the range, and extreme fixture
  rows in `src/fixtures/civil_extremes.tsv`.
- Timestamp: min/max, normalization of mixed signs, `from*`/`toNanoseconds`
  boundaries, `toDateTime`/`fromDateTime` at civil and offset limits.
- TZif: v1, v2 fat, v2 slim, v3 (Asia/Jerusalem footer hour 26), jiff's 13
  fixtures incl. `australia-sydney-rhel8` and `right-america-new-york`,
  system 2026f files (America/New_York, Australia/Lord_Howe, Pacific/Apia,
  Europe/Dublin, Asia/Kathmandu). Malformed mutations inline: bad magic,
  version 4, truncated sections, count overflow, bad type/char index, missing
  NUL, bad footer, non-ascending transitions, bad leap records.
- Zone lookup: timestamps around each transition (t-1, t, t+1),
  pre-first-transition LMT, far future via POSIX footer, fixed/no-transition
  zones, LMT edges.
- Gap/fold: NY (1 h), Lord_Howe (30 m), Apia (24 h skip 2011-12-30), Dublin
  (negative DST), Jerusalem (v3 rules): classification, before/after offsets,
  resolved instants for compatible/earlier/later, reject errors.
- POSIX TZ: `M.m.w.d`, `Jn`, `n`, negative DST, `<...>` names, no-DST, v3
  `/26`; expectations from libc `TZ`/`tzset`.
- Fuzz: one target each for RFC 3339 parse, TZif parse, POSIX TZ parse. Random
  bytes return a value or an error, never trap. Fuzz steps use the built-in
  runner, separate from testingx (zig-017).
- Benches: parse RFC 3339, format RFC 3339, Timestamp to civil UTC, Timestamp
  to civil NY TZif, civil to instant NY (gap/fold path), TZif offset lookup,
  POSIX rule offset. Rows in `src/fmt/rfc3339_bench.zig`, `src/tz_bench.zig`
  and `src/civil_bench.zig`, registered in `src/bench.zig`; `just bench-smoke`
  gates CI.

## House lint conventions

`ziglint` is the gate. Constants are snake_case (`Date.min`, `Date.max`,
`Timestamp.unix_epoch`, `Offset.utc`), not SCREAMING_CASE (Z006). Acronyms use
standard casing (`IsoWeekDate`, `Tzif`, `Rfc3339` only in prose; identifiers
`parseTimestamp`) (Z032). A file with no top-level fields is lowercase
(`weekday.zig` holding the `Weekday` enum). A type-named constructor call in a
declaration uses an annotation and an anonymous call: `const d: Date = try
.init(...)` (Z038). Lines stay at 100 bytes or fewer (Z024).

## Work split and rules

- time-lead: `src/civil/*`, `docs/slop/design.md`, `src/root.zig`,
  README/CHANGELOG/THIRD_PARTY.md, review of both diffs.
- time-core: `src/Offset.zig`, `src/Timestamp.zig`, `src/tz/*`.
- time-verify: `src/fmt/rfc3339.zig`, `src/fixtures/`, fuzz targets,
  `*_bench.zig` and `src/bench.zig`, `scripts/gen_fixtures.py`, independent
  oracle checks.
- No one edits another's files; `src/root.zig` is time-lead's. Worktrees are
  `~/code/.worktrees/time/<name>` off `origin/main`; rebase before push;
  signed one-line commits; private Zig cache directories; report results from
  a clean tree. `just ci` must exit 0, including `bench-smoke`.
- Dependencies are fetched lazily; `build.zig` uses `dependencyLazy` and all
  use of its value sits inside `if (dep) |d| { ... }`.

## Milestone 2: durations, zoned datetimes, and RFC 9557

Date: 2026-12-28. Status: implemented; matches `src/`.

### Layers

```
src/unit.zig, src/round_mode.zig           lower-case enums, std only
src/SignedDuration.zig                     std only
src/Span.zig                               std, civil only (relative is Date/DateTime)
src/Timestamp.zig                          imports civil, Offset, SignedDuration, Span
src/civil/*                                imports Span/SignedDuration for arithmetic
src/ZonedDateTime.zig                      tz layer; imports Span, SignedDuration, DateTime, TimeZone
src/fmt/rfc9557.zig                        text layer; imports ZonedDateTime, Database, rfc3339
```

`Span` and `SignedDuration` live in the instant/duration layer above civil
values and below zones. Civil `Date` and `DateTime` import them for
`checkedAdd`/`until`; the dependency is a type-level cycle inside the same
layer (Zig resolves file cycles that define no comptime state), and neither
imports `Timezone`, `ZonedDateTime`, or `fmt`. `ZonedDateTime` owns a cloned
`TimeZone` handle. `Span` has no zoned-relative mode: DST-aware differences
come from `ZonedDateTime.until`, and rounding is civil/exact only.

### Unit, RoundMode, SignedDuration, Span

- `Unit = enum(u8) { nanosecond=0, microsecond, millisecond, second, minute,
  hour, day, week, month, year }`. Order is ascending duration, so `.year >
  .hour` and `Unit.next()` moves toward years.
- `RoundMode = enum { ceil, floor, expand, trunc, halfCeil, halfFloor,
  halfExpand, halfTrunc, halfEven }`, with the jiff/Temporal meanings
  (`RoundMode::round_by_i128` at `crates/jiff/src/util/round.rs:295`).
- `SignedDuration` stores `seconds: i64` and `nanoseconds: i32` with the
  nanosecond part truncated toward zero and carrying the same sign as seconds
  (jiff's representation: `init(12, -1)` is `(11, 999_999_999)`).
  `asNanoseconds()` returns `i128`. `round(unit, increment, mode)` accepts
  units hour through nanosecond and increments `1..=1_000_000_000`.
- `Span` has ten public `i64` fields with default zero: `years`, `months`,
  `weeks`, `days`, `hours`, `minutes`, `seconds`, `milliseconds`,
  `microseconds`, `nanoseconds`. All nonzero units must share one sign;
  operations on mixed-sign spans return `error.InvalidSpan`. `Relative` is
  `union(enum) { date: Date, datetime: DateTime, days_are_24_hours: void }`.
  Calendar units (day and above) require a relative value unless
  `days_are_24_hours` covers day/week; month/year always need a civil
  reference. `total(unit, TotalOptions)` returns `f64`; `round(RoundOptions)`
  balances and rounds with `largest`, `smallest`, `mode`, `increment`, and
  `relative`; `toDuration(DurationOptions)` converts to a `SignedDuration`.
  `checkedAdd`/`checkedSub` with a relative follow jiff: add the first span to
  the relative value, add the second, then take `until` with the largest
  unit (`crates/jiff/src/span.rs:1780`).

### Civil and instant arithmetic

- `Date.checkedAdd(span)` / `checkedSub(span)`: years and months apply with
  month-end clamping, then weeks, then days, then the time-only portion
  truncated to whole civil days (`23h` adds 0 days, `28h` adds 1, as jiff's
  `Date::checked_add`). `Date.checkedAddDuration` truncates the duration to
  civil days. `Date.untilSpan(other, largest)` supports day through year and
  returns `error.InvalidUnit` for smaller units; the existing `until` returns
  days as `i32`.
- `DateTime.checkedAdd(span)`: calendar units apply to the date with
  clamping, time units add to the time and carry leftover days into the date.
  `until(other, largest)` matches jiff's `until_with_largest_unit`
  (`crates/jiff/src/civil/datetime.rs:3331`): units day and below use exact
  civil nanoseconds and balance from `largest`; year/month/week/day compute a
  date difference and a remainder time under 24h, borrowing a day when the
  clock times point the other way.
- `Timestamp.checkedAddDuration`/`checkedSubDuration` add exact time;
  `Timestamp.until(other)` returns `SignedDuration` (`other - self`), `since`
  returns `self - other`. `Timestamp` is exact and never consults a zone.

### ZonedDateTime

Public fields: `timestamp: Timestamp`, `offset: Offset`, `datetime:
DateTime`, `zone: TimeZone`. Every `TimeZone` argument is borrowed: the
callee clones it into any returned `ZonedDateTime`, so the caller still owns
and deinits its handle. `init(timestamp, zone)` derives the offset and civil
datetime from the zone. `clone()` clones the handle; `deinit()` drops it.
`withTimeZone(zone)` keeps the instant and recomputes offset and civil time.

- `TimeZone.toZonedDateTime(ts)` returns an owned `ZonedDateTime`.
- `ZonedDateTime.fromDateTime(dt, zone, disambiguation)` resolves the civil
  time through the zone with the given policy.
- `startOfDay`/`endOfDay` resolve midnight or the last nanosecond through the
  zone with compatible disambiguation, so a midnight gap picks the first
  valid instant of the day.
- `checkedAddSpan` follows jiff's `checked_add_span`
  (`crates/jiff/src/zoned.rs:2328`): if the span has only time units, add them
  to the timestamp; otherwise apply the calendar part to the civil datetime,
  resolve with compatible disambiguation, then add the time part to the
  timestamp. `checkedSubSpan` negates the span. `checkedAddDuration` adds to
  the timestamp and recomputes offset and civil time.
- `durationUntil(other)`/`durationSince(other)` return exact
  `SignedDuration`; `until(other, largest)`/`since(other, largest)` return a
  `Span`. With `largest <= hour`, the span comes from the exact instant
  difference. Calendar units require equivalent zones (same name when both
  named, else same handle) and otherwise return `error.DifferentTimeZones`;
  the calendar difference follows jiff's `until_with_largest_unit`
  (`crates/jiff/src/zoned.rs:4686`), borrowing calendar days around folds and
  gaps so the returned span adds back to the end instant.
- No `ZonedDateTime.round` in milestone 2.

### RFC 9557

`fmt.rfc9557` parses and prints strict RFC 9557 section 4.1 text: an RFC 3339
date-time, a required time-zone annotation `[Zone]` or `[±HH:MM]` (critical
`!` accepted), and zero or more suffix tags. Temporal-only forms (offset-less
time, date-only, space separator, compact fields) are rejected. Unknown
elective suffix tags are ignored; unknown critical tags and critical `u-ca`
return `error.UnsupportedAnnotation`. Missing annotation is
`error.MissingTimeZoneAnnotation`.

```zig
pub const OffsetConflict = enum { reject, always_offset, always_time_zone, prefer_offset };
pub const ParseOptions = struct {
    disambiguation: Disambiguation = .compatible,
    offset_conflict: OffsetConflict = .reject,
};
pub fn parseZonedDateTime(db: *Database, input: []const u8, options: ParseOptions) Error!ZonedDateTime;
pub fn printZonedDateTime(zdt: ZonedDateTime, buf: []u8) error{ NoSpaceLeft, OutOfRange }![]const u8;
```

`Z` and `-00:00` assert the UTC instant while leaving the local offset
unknown; with a zone annotation the instant comes from the civil time at
offset 0 and the zone supplies the local offset. A numeric offset asserts the
local offset; if `zone.toOffset(instant)` disagrees, the offset-conflict
policy decides: `reject` returns `error.OffsetConflict` (default),
`always_offset` keeps the instant from the parsed offset and attaches the
zone's offset at that instant, `always_time_zone` ignores the numeric offset
and resolves civil time through the zone with `disambiguation`, and
`prefer_offset` uses the offset when it is valid for the zone and otherwise
falls back to `always_time_zone`. Offset matching compares the zone's offset
rounded to the nearest minute with the parsed minute offset, matching jiff's
`OffsetConflict::resolve_with`, so printed historical LMT values round-trip
even though the zone keeps its second-precision offset. This matches jiff's
`OffsetConflict` (`crates/jiff/src/tz/offset.rs:1788`). A `[±HH:MM]` annotation builds a
fixed-offset zone with `TimeZone.fixed(db.gpa, offset)`.

Print emits the civil datetime at the zoned value's offset, a numeric offset
`±HH:MM` (zero is `+00:00`), fraction trimmed as in RFC 3339, then the
annotation: `[name()]` when the zone has an IANA name, else `[±HH:MM]` of the
offset. Sub-minute offsets (historical LMT) round to the nearest minute on
print, matching jiff's `round_to_nearest_minute`. Years must be `0000..=9999`
or print returns `error.OutOfRange`.
