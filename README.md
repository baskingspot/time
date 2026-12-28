# time

Date and time in Zig: instants, civil dates, time zones, and spans.

time keeps civil values, instants, durations, and time zones as separate types, and makes each conversion between them explicit. Values are validated on construction, and RFC 3339 and RFC 9557 parsing and printing need no allocator.

This project is incubating. It is unstable, its API will change, and it is not ready to depend on.

## What is in it

- `civil`: validated `Date`, `Time`, `DateTime`, `Weekday`, and `IsoWeekDate` over the proleptic Gregorian calendar, with Unix epoch day conversion, ISO week dates, and span and duration arithmetic through `checkedAdd` and `until`.
- `Offset`, `Timestamp`, `SignedDuration`, `Span`, `Unit`, and `RoundMode`: a fixed offset from UTC, an instant as `i64` seconds plus `i32` nanoseconds, an exact signed duration, and a calendar span over ten units with `total` and nine rounding modes; `until`/`since` return spans from civil and zoned datetimes.
- `tz`: `TimeZone` over TZif v1, v2, and v3 files and POSIX TZ rules, `Database` for system zone discovery and caching, offset lookup, `AmbiguousTimestamp` with `Disambiguation` for gaps and folds, and `ZonedDateTime` with an owned zone handle, DST-aware arithmetic, and `until`/`since`.
- `fmt.rfc3339`: strict `parseTimestamp` and `formatTimestamp` with no allocator.
- `fmt.rfc9557`: `parseZonedDateTime` and `printZonedDateTime` for offset plus `[Zone]` text, with gap/fold disambiguation and jiff's offset-conflict policies.

Not implemented:

- `Span.total` and `Span.round` relative to a `ZonedDateTime`, and `ZonedDateTime.round`.
- `strftime`, RFC 2822, and ISO 8601 duration text.
- Recurrence and series iteration.
- Bundled time zone data, the Windows registry lookup, and the Android concatenated database.

## Install

There are no releases yet. Fetch the main branch:

```sh
zig fetch --save git+https://github.com/baskingspot/time
```

Add the module in `build.zig`:

```zig
const time = b.dependency("time", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("time", time.module("time"));
```

`time` builds with Zig 0.17.1 and imports only `std`.

## Use

```zig
const std = @import("std");
const time = @import("time");

fn example() !void {
    const date: time.civil.Date = try .init(2024, 3, 10);
    const ts: time.Timestamp = try time.fmt.rfc3339.parseTimestamp("2024-03-10T07:30:00Z");
    var buf: [32]u8 = undefined;
    const text = try time.fmt.rfc3339.formatTimestamp(ts, &buf);
    std.debug.assert(std.mem.eql(u8, text, "2024-03-10T07:30:00Z"));
    _ = date;
}
```

## Work on it

Direnv loads the dev shell, and `just ci` runs what CI runs: tests, `bench-smoke`, and lint. `just fuzz` runs each fuzz target once, and `just fuzz --fuzz=10000` searches for failures.

## License

MIT. See [`LICENSE`](LICENSE). [`THIRD_PARTY.md`](THIRD_PARTY.md) lists jiff, zeit, Ben Joffe, and the IANA time zone database terms.
