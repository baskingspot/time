<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/static/logo-dark.svg">
    <img src="docs/static/logo.svg" alt="time" height="48">
  </picture>
</h1>

Date and time in Zig: instants, civil dates, time zones, and spans.

Zig's standard library has a timestamp and a calendar, not a civil date model or a time zone database. time keeps civil values, instants, durations, and time zones as separate types, and makes each conversion between them explicit. Values are validated on construction, the module imports only `std`, and RFC 3339 text needs no allocator.

```zig
const time = @import("time");

const ts = try time.fmt.rfc3339.parseTimestamp("2024-03-10T07:30:00Z");
var buf: [32]u8 = undefined;
const text = try time.fmt.rfc3339.formatTimestamp(ts, &buf);
std.debug.assert(std.mem.eql(u8, text, "2024-03-10T07:30:00Z"));
```

## What is in it

- [Civil values](https://baskingspot.dev/time/#civil-values): validated `Date`, `Time`, `DateTime`, `Weekday`, and `IsoWeekDate` over the proleptic Gregorian calendar, with epoch day conversion and ISO week dates.
- [Instants and offsets](https://baskingspot.dev/time/#instants-and-offsets): `Offset` and `Timestamp`, an instant as `i64` seconds plus `i32` nanoseconds, with checked conversions to and from civil time.
- [Durations and spans](https://baskingspot.dev/time/#durations-and-spans): `SignedDuration` as exact seconds and nanoseconds, `Span` over ten units with `total` and `round`, and nine `RoundMode` values.
- [Time zones](https://baskingspot.dev/time/#time-zones): `TimeZone` over TZif v1, v2, and v3 files and POSIX rules, `Database` for system zone files, and `AmbiguousTimestamp` for gaps and folds.
- [Zoned datetimes](https://baskingspot.dev/time/#zoned-datetimes): `ZonedDateTime` with an owned zone handle, DST-aware span arithmetic, and `until` and `since`.
- [Text formats](https://baskingspot.dev/time/#text-formats): `fmt.rfc3339` and `fmt.rfc9557` parse and print offsets, zones, and gap and fold resolution into caller buffers.

Not implemented:

- `Span.total` and `Span.round` relative to a `ZonedDateTime`, and `ZonedDateTime.round`.
- `strftime`, RFC 2822, and ISO 8601 duration text.
- Recurrence and series iteration.
- Leap seconds: second 60 is rejected, and TZif leap-second records are ignored.
- Bundled time zone data, the Windows registry lookup, and the Android concatenated database.

## Install

```sh
zig fetch --save https://baskingspot.dev/time/v0.1.0.tar.gz
```

Add the module to your build:

```zig
const time = b.dependency("time", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("time", time.module("time"));
```

time builds with Zig 0.17.1 or later in the 0.17 series.

## Documentation

- The [guide](https://baskingspot.dev/time/) covers civil values, instants, durations, time zones, zoned datetimes, text formats, and the limits.
- The [API reference](https://baskingspot.dev/time/api/) documents every public symbol.
- [`docs/examples/`](docs/examples/) exercises the guide's examples. `just test` compiles and runs them with the module's own tests.

## Work on it

```sh
just ci
```

Direnv loads the dev shell from `.envrc`, which provides the toolchain and the site tools. `just` lists the recipes, and `just ci` runs what CI runs: the tests, benchmarks, lint, and the site build. `just guide` serves the guide with live reload, and `just doc` builds the whole site into `zig-out/site/time/`.

`just fuzz` runs each fuzz target once, and `just fuzz --fuzz=10000` searches for failures. `just bench` runs the benchmarks, and `just bench-smoke` runs every row once.

## License

MIT. See [`LICENSE`](LICENSE). [`THIRD_PARTY.md`](THIRD_PARTY.md) lists jiff, zeit, Ben Joffe, and the IANA time zone database terms. The logo files in `docs/static/` are baskingspot marks and are not covered by it. See [`docs/static/LICENSE`](docs/static/LICENSE).

## How it's made

Built with LLM assistance. [How, in detail](https://github.com/baskingspot/.github/blob/main/docs/AI.md).

<a href="https://github.com/baskingspot"><img src="https://raw.githubusercontent.com/baskingspot/.github/main/brand/assets/badge.svg" alt="baskingspot" height="24"></a>
