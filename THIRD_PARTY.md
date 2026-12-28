# Third-party material

`time` is MIT licensed. See `LICENSE`.

## BurntSushi/jiff

`BurntSushi/jiff` at commit `91ca39debc3e9715aa52ae8d2e84f7e4fbd698ad` (v1.1.1), copyright Andrew Gallant, is dual-licensed under the Unlicense or the MIT license. The design of the civil, timestamp, and time zone types follows jiff. The TZif fixtures and test vectors under `src/fixtures/` derive from jiff's test data and documentation.

## rockorager/zeit

`rockorager/zeit` at commit `af441f53fabb348009d304ebd61d2b871c1d0269` (v0.10.0), copyright Tim Culverhouse, is MIT licensed. Its TZif and POSIX time zone parsing and its map of IANA names to Windows zone names were studied for structure and edge cases. No API was copied.

## Ben Joffe

Ben Joffe's date and time articles at https://www.benjoffe.com/fast-date, https://www.benjoffe.com/fast-date-64, https://www.benjoffe.com/fast-leap-year, https://www.benjoffe.com/fast-day-of-week, https://www.benjoffe.com/fast-time-of-day, https://www.benjoffe.com/fast-iso-week-date, and https://www.benjoffe.com/fast-floordiv describe the algorithms and constants used in `src/civil/` and `Timestamp`. Copyright Ben Joffe. The fast-day-of-week and fast-iso-week-date articles carry an MIT license notice; the fast-date-64 reference implementation is BSL-1.0. The Zig code is implemented from the article descriptions.

## IANA time zone database

The tests use zone files and expectations derived from IANA tzdata 2026f. The IANA time zone database is in the public domain.
