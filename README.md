# time

Date and time in Zig: instants, civil dates, time zones, and spans.

time keeps civil values, instants, and time zones as separate types, and makes each conversion between them explicit. Values are validated on construction, and RFC 3339 parsing and printing need no allocator.

This project is incubating. It is unstable, its API will change, and it is not ready to depend on.

## What is in it

- `civil`: validated `Date`, `Time`, `DateTime`, `Weekday`, and `IsoWeekDate` over the proleptic Gregorian calendar, with Unix epoch day conversion, day arithmetic, and ISO week dates.
- `Offset` and `Timestamp`: a fixed offset from UTC and an instant as `i64` seconds plus `i32` nanoseconds.
- `tz`: `TimeZone` over TZif v1, v2, and v3 files and POSIX TZ rules, `Database` for system zone discovery and caching, offset lookup, and `AmbiguousTimestamp` with `Disambiguation` for gaps and folds.
- `fmt.rfc3339`: strict `parseTimestamp` and `formatTimestamp` with no allocator.

Not implemented:

- `Span`, `SignedDuration`, relative calendar arithmetic, and rounding.
- `ZonedDateTime` and RFC 9557 text.
- `strftime` and RFC 2822 text.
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

MIT. See [`LICENSE`](LICENSE). [`THIRD_PARTY.md`](THIRD_PARTY.md) lists jiff, zeit, and the IANA time zone database terms.
