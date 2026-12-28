//! ZonedDateTime arithmetic conformance tests: span and duration addition
//! across DST gaps, folds, and skipped days; until/since spans and durations;
//! start/end of day at a midnight gap.
//!
//! Expectations come from Python zoneinfo over the same fixture TZif bytes
//! (`scripts/gen_fixtures.py`).

const std = @import("std");
const mem = std.mem;
const testing = std.testing;

const DateTime = @import("civil/DateTime.zig");
const test_helpers = @import("test_helpers.zig");
const nextField = test_helpers.nextField;
const parseDateTimeText = test_helpers.parseDateTimeText;
const parseDurationText = test_helpers.parseDurationText;
const parseNumber = test_helpers.parseNumber;
const parseSpanText = test_helpers.parseSpanText;
const parseUnit = test_helpers.parseUnit;
const Database = @import("tz/Database.zig");
const ZonedDateTime = @import("ZonedDateTime.zig");

const zdt_fixture = @embedFile("fixtures/zdt_arith.tsv");

fn parseError(name: []const u8) anyerror {
    if (mem.eql(u8, name, "OutOfRange")) return error.OutOfRange;
    if (mem.eql(u8, name, "InvalidSpan")) return error.InvalidSpan;
    if (mem.eql(u8, name, "InvalidUnit")) return error.InvalidUnit;
    if (mem.eql(u8, name, "DifferentTimeZones")) return error.DifferentTimeZones;
    return error.BadFixture;
}

fn loadZdt(db: *Database, text: []const u8) !ZonedDateTime {
    const at = mem.findScalar(u8, text, '@') orelse return error.BadFixture;
    const dt = try parseDateTimeText(text[0..at]);
    const zone_name = text[at + 1 ..];
    const zone = try db.get(testing.allocator, testing.io, zone_name);
    defer zone.deinit(testing.allocator);
    return ZonedDateTime.fromDateTime(dt, zone, .compatible);
}

test "ZonedDateTime arithmetic vectors" {
    var db: Database = try .init(testing.allocator, testing.io, .{
        .dir = "src/fixtures/zoneinfo",
    });
    defer db.deinit(testing.allocator);

    var lines = mem.splitScalar(u8, zdt_fixture, '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = mem.splitScalar(u8, line, '\t');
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
        const expected_kind = if (mem.eql(u8, expected_error, "-")) "ok" else "err";
        try testing.expectEqualStrings(expected_kind, kind);

        var input = try loadZdt(&db, input_text);
        defer input.deinit(testing.allocator);

        if (mem.eql(u8, op, "add_span") or mem.eql(u8, op, "sub_span")) {
            const span = try parseSpanText(operand);
            const result = if (mem.eql(u8, op, "add_span"))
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
        } else if (mem.eql(u8, op, "add_duration") or mem.eql(u8, op, "sub_duration")) {
            const duration = try parseDurationText(operand);
            const result = if (mem.eql(u8, op, "add_duration"))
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
        } else if (mem.eql(u8, op, "until") or mem.eql(u8, op, "since")) {
            var other = try loadZdt(&db, operand);
            defer other.deinit(testing.allocator);
            const largest = try parseUnit(largest_text);
            const result = if (mem.eql(u8, op, "until"))
                input.until(other, largest)
            else
                input.since(other, largest);
            if (!mem.eql(u8, expected_error, "-")) {
                try testing.expectError(parseError(expected_error), result);
            } else {
                try testing.expectEqual(try parseSpanText(exp_span), try result);
            }
        } else if (mem.eql(u8, op, "duration_until") or mem.eql(u8, op, "duration_since")) {
            var other = try loadZdt(&db, operand);
            defer other.deinit(testing.allocator);
            const result = if (mem.eql(u8, op, "duration_until"))
                input.durationUntil(other)
            else
                input.durationSince(other);
            const expected = try parseDurationText(exp_duration);
            try testing.expectEqual(expected.seconds, result.seconds);
            try testing.expectEqual(expected.nanoseconds, result.nanoseconds);
        } else if (mem.eql(u8, op, "start_of_day") or mem.eql(u8, op, "end_of_day")) {
            const result = if (mem.eql(u8, op, "start_of_day"))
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
    if (!mem.eql(u8, expected_error, "-")) {
        try testing.expectError(parseError(expected_error), result);
        return;
    }
    var got = try result;
    defer got.deinit(testing.allocator);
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
