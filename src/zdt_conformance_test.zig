//! ZonedDateTime arithmetic conformance tests: span and duration addition
//! across DST gaps, folds, and skipped days; until/since spans and durations;
//! start/end of day at a midnight gap.
//!
//! Expectations come from Python zoneinfo over the same fixture TZif bytes
//! (`scripts/gen_fixtures.py`).

const std = @import("std");
const testing = std.testing;

const DateTime = @import("civil/DateTime.zig");
const SignedDuration = @import("SignedDuration.zig");
const Span = @import("Span.zig");
const Database = @import("tz/Database.zig");
const Unit = @import("unit.zig").Unit;
const ZonedDateTime = @import("ZonedDateTime.zig");

const zdt_fixture = @embedFile("fixtures/zdt_arith.tsv");

fn nextField(fields: anytype) ![]const u8 {
    return fields.next() orelse return error.BadFixture;
}

fn parseNumber(comptime T: type, text: []const u8) !T {
    return std.fmt.parseInt(T, text, 10);
}

fn parseUnit(text: []const u8) !Unit {
    if (std.mem.eql(u8, text, "year")) return .year;
    if (std.mem.eql(u8, text, "month")) return .month;
    if (std.mem.eql(u8, text, "week")) return .week;
    if (std.mem.eql(u8, text, "day")) return .day;
    if (std.mem.eql(u8, text, "hour")) return .hour;
    if (std.mem.eql(u8, text, "minute")) return .minute;
    if (std.mem.eql(u8, text, "second")) return .second;
    if (std.mem.eql(u8, text, "millisecond")) return .millisecond;
    if (std.mem.eql(u8, text, "microsecond")) return .microsecond;
    if (std.mem.eql(u8, text, "nanosecond")) return .nanosecond;
    return error.BadFixture;
}

fn parseDateTimeText(text: []const u8) !DateTime {
    var index: usize = 0;
    var negative = false;
    if (text[0] == '-') {
        negative = true;
        index = 1;
    }
    const year_value = try parseNumber(i16, text[index .. index + 4]);
    const year: i16 = if (negative) -year_value else year_value;
    const month = try parseNumber(u8, text[index + 5 .. index + 7]);
    const day = try parseNumber(u8, text[index + 8 .. index + 10]);
    const hour = try parseNumber(u8, text[index + 11 .. index + 13]);
    const minute = try parseNumber(u8, text[index + 14 .. index + 16]);
    const second = try parseNumber(u8, text[index + 17 .. index + 19]);
    const nanosecond = try parseNumber(u32, text[index + 20 .. index + 29]);
    return DateTime.init(year, month, day, hour, minute, second, nanosecond);
}

fn parseSpanText(text: []const u8) !Span {
    var values: [10]i64 = undefined;
    var fields = std.mem.splitScalar(u8, text, ',');
    for (&values) |*value| {
        value.* = try parseNumber(i64, try nextField(&fields));
    }
    if (fields.next() != null) return error.BadFixture;
    return .{
        .years = values[0],
        .months = values[1],
        .weeks = values[2],
        .days = values[3],
        .hours = values[4],
        .minutes = values[5],
        .seconds = values[6],
        .milliseconds = values[7],
        .microseconds = values[8],
        .nanoseconds = values[9],
    };
}

fn parseDurationText(text: []const u8) !SignedDuration {
    const colon = std.mem.findScalar(u8, text, ':') orelse return error.BadFixture;
    const duration: SignedDuration = .{
        .seconds = try parseNumber(i64, text[0..colon]),
        .nanoseconds = try parseNumber(i32, text[colon + 1 ..]),
    };
    return duration;
}

fn parseError(name: []const u8) anyerror {
    if (std.mem.eql(u8, name, "OutOfRange")) return error.OutOfRange;
    if (std.mem.eql(u8, name, "InvalidSpan")) return error.InvalidSpan;
    if (std.mem.eql(u8, name, "InvalidUnit")) return error.InvalidUnit;
    if (std.mem.eql(u8, name, "DifferentTimeZones")) return error.DifferentTimeZones;
    return error.BadFixture;
}

fn loadZdt(db: *Database, text: []const u8) !ZonedDateTime {
    const at = std.mem.findScalar(u8, text, '@') orelse return error.BadFixture;
    const dt = try parseDateTimeText(text[0..at]);
    const zone_name = text[at + 1 ..];
    const zone = try db.get(zone_name);
    defer zone.deinit();
    return ZonedDateTime.fromDateTime(dt, zone, .compatible);
}

test "ZonedDateTime arithmetic vectors" {
    var db: Database = try .init(testing.allocator, testing.io, .{
        .dir = "src/fixtures/zoneinfo",
    });
    defer db.deinit();

    var lines = std.mem.splitScalar(u8, zdt_fixture, '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const kind = try nextField(&fields);
        const op = try nextField(&fields);
        const input_text = try nextField(&fields);
        const operand = try nextField(&fields);
        const largest_text = try nextField(&fields);
        const expected_error = try nextField(&fields);
        const exp_seconds = try nextField(&fields);
        const exp_nanos = try nextField(&fields);
        const exp_offset = try nextField(&fields);
        const exp_datetime = try nextField(&fields);
        const exp_span = try nextField(&fields);
        const exp_duration = try nextField(&fields);
        try testing.expect(fields.next() == null);
        const expected_kind = if (std.mem.eql(u8, expected_error, "-")) "ok" else "err";
        try testing.expectEqualStrings(expected_kind, kind);

        var input = try loadZdt(&db, input_text);
        defer input.deinit();

        if (std.mem.eql(u8, op, "add_span") or std.mem.eql(u8, op, "sub_span")) {
            const span = try parseSpanText(operand);
            const result = if (std.mem.eql(u8, op, "add_span"))
                input.checkedAddSpan(span)
            else
                input.checkedSubSpan(span);
            try expectZdt(
                result,
                expected_error,
                exp_seconds,
                exp_nanos,
                exp_offset,
                exp_datetime,
            );
        } else if (std.mem.eql(u8, op, "add_duration") or std.mem.eql(u8, op, "sub_duration")) {
            const duration = try parseDurationText(operand);
            const result = if (std.mem.eql(u8, op, "add_duration"))
                input.checkedAddDuration(duration)
            else
                input.checkedSubDuration(duration);
            try expectZdt(
                result,
                expected_error,
                exp_seconds,
                exp_nanos,
                exp_offset,
                exp_datetime,
            );
        } else if (std.mem.eql(u8, op, "until") or std.mem.eql(u8, op, "since")) {
            var other = try loadZdt(&db, operand);
            defer other.deinit();
            const largest = try parseUnit(largest_text);
            const result = if (std.mem.eql(u8, op, "until"))
                input.until(other, largest)
            else
                input.since(other, largest);
            if (!std.mem.eql(u8, expected_error, "-")) {
                try testing.expectError(parseError(expected_error), result);
            } else {
                try testing.expectEqual(try parseSpanText(exp_span), try result);
            }
        } else if (std.mem.eql(u8, op, "duration_until") or std.mem.eql(u8, op, "duration_since")) {
            var other = try loadZdt(&db, operand);
            defer other.deinit();
            const result = if (std.mem.eql(u8, op, "duration_until"))
                input.durationUntil(other)
            else
                input.durationSince(other);
            const expected = try parseDurationText(exp_duration);
            try testing.expectEqual(expected.seconds, result.seconds);
            try testing.expectEqual(expected.nanoseconds, result.nanoseconds);
        } else if (std.mem.eql(u8, op, "start_of_day") or std.mem.eql(u8, op, "end_of_day")) {
            const result = if (std.mem.eql(u8, op, "start_of_day"))
                input.startOfDay()
            else
                input.endOfDay();
            try expectZdt(
                result,
                expected_error,
                exp_seconds,
                exp_nanos,
                exp_offset,
                exp_datetime,
            );
        } else {
            return error.BadFixture;
        }
        count += 1;
    }
    try testing.expect(count >= 260);
}

fn expectZdt(
    result: anytype,
    expected_error: []const u8,
    exp_seconds: []const u8,
    exp_nanos: []const u8,
    exp_offset: []const u8,
    exp_datetime: []const u8,
) !void {
    if (!std.mem.eql(u8, expected_error, "-")) {
        try testing.expectError(parseError(expected_error), result);
        return;
    }
    var got = try result;
    defer got.deinit();
    try testing.expectEqual(try parseNumber(i64, exp_seconds), got.timestamp.seconds);
    try testing.expectEqual(try parseNumber(i32, exp_nanos), got.timestamp.nanoseconds);
    try testing.expectEqual(try parseNumber(i32, exp_offset), got.offset.seconds);
    try testing.expectEqual(try parseDateTimeText(exp_datetime), got.datetime);
    // Structural invariants of ZonedDateTime.
    const zone_offset = got.zone.toOffset(got.timestamp);
    try testing.expectEqual(got.offset.seconds, zone_offset.seconds);
    const derived: DateTime = got.timestamp.toDateTime(got.offset);
    try testing.expectEqual(got.datetime, derived);
}
