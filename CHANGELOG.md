# Changelog

All notable changes to time are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [0.1.0] - 2026-12-28

### Added

- `civil.Date`, `civil.Time`, `civil.DateTime`, `civil.Weekday`, and `civil.IsoWeekDate` validate proleptic Gregorian fields, convert to and from Unix epoch days, add and subtract days, and convert ISO week dates.
- `Offset` validates a fixed offset from UTC in seconds, and `Timestamp` represents an instant as `i64` seconds plus `i32` nanoseconds in `Timestamp.min..Timestamp.max`.
- `tz.TimeZone` loads TZif v1, v2, and v3 data and POSIX TZ rules, looks up offsets and civil time, and resolves gaps and folds through `AmbiguousTimestamp` and `Disambiguation` with explicit errors.
- `tz.Database` discovers and caches system zones under an explicit root directory and environment, with no global state.
- `fmt.rfc3339.parseTimestamp` and `fmt.rfc3339.formatTimestamp` parse and print strict RFC 3339 text into a caller buffer; second 60 is rejected and fractions are limited to nine digits.
- `SignedDuration` represents an exact signed duration as `i64` seconds plus `i32` nanoseconds, with arithmetic, conversions, and rounding through `Unit` and `RoundMode`.
- `Span`, `Unit`, and `RoundMode` add calendar and clock spans over ten units, `checkedAdd`, `checkedSub`, `toDuration`, `total`, and `round`, with nine rounding modes and civil relative dates.
- `Date`, `DateTime`, and `Timestamp` add span and duration arithmetic, `until`/`since` differences, and `Date.untilSpan`/`sinceSpan` for calendar units.
- `ZonedDateTime` carries an owned `TimeZone` handle with civil and instant accessors, DST-aware `checkedAddSpan`/`checkedSubSpan`, exact duration arithmetic, `until`/`since` spans, and `TimeZone.toZonedDateTime`.
- `fmt.rfc9557.parseZonedDateTime` and `printZonedDateTime` parse and print strict RFC 9557 offset plus `[Zone]` text with disambiguation and offset-conflict policies.

### Changed

- Civil date, weekday, leap-year, ISO week date, and timestamp time-of-day conversions use Ben Joffe's algorithms with the same public API and results.
- Fallible functions infer their error sets, and the per-module error aliases are removed.
- `tz.Database` is unmanaged and does not store an allocator or `Io`; its methods take them as arguments, and `fmt.rfc9557.parseZonedDateTime` takes them with the database.
- `tz.TimeZone` and `ZonedDateTime` are unmanaged handles: `deinit` takes the allocator, and `TimeZone.utc` and `TimeZone.fixed` no longer take one.

### Fixed

- The package includes `LICENSE` and `THIRD_PARTY.md`, so a program that depends on it can ship them.
