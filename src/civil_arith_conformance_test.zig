//! Civil arithmetic conformance tests: Date and DateTime checkedAdd/checkedSub
//! with Span and SignedDuration, and Date/DateTime until with largest units.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;

const test_helpers = @import("test_helpers.zig");
const nextField = test_helpers.nextField;
const parseDateText = test_helpers.parseDateText;
const parseDateTimeText = test_helpers.parseDateTimeText;
const parseDurationText = test_helpers.parseDurationText;
const parseSpanText = test_helpers.parseSpanText;
const parseUnit = test_helpers.parseUnit;

const civil_add_fixture = @embedFile("fixtures/civil_add.tsv");
const civil_until_fixture = @embedFile("fixtures/civil_until.tsv");

fn parseError(name: []const u8) anyerror {
    if (mem.eql(u8, name, "OutOfRange")) return error.OutOfRange;
    if (mem.eql(u8, name, "InvalidSpan")) return error.InvalidSpan;
    if (mem.eql(u8, name, "InvalidUnit")) return error.InvalidUnit;
    return error.BadFixture;
}

test "Date and DateTime arithmetic vectors" {
    var lines = mem.splitScalar(u8, civil_add_fixture, '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = mem.splitScalar(u8, line, '\t');
        const kind = try nextField(&fields);
        const op = try nextField(&fields);
        const input_text = try nextField(&fields);
        const span_text = try nextField(&fields);
        const expected_error = try nextField(&fields);
        const expected_span = try nextField(&fields);
        const expected_text = try nextField(&fields);
        try testing.expect(fields.next() == null);
        const expected_kind = if (mem.eql(u8, expected_error, "-")) "ok" else "err";
        try testing.expectEqualStrings(expected_kind, kind);
        _ = expected_span;

        const is_date = mem.startsWith(u8, op, "date_");
        if (is_date) {
            const input = try parseDateText(input_text);
            if (mem.eql(u8, op, "date_add_span") or mem.eql(u8, op, "date_sub_span")) {
                const span = try parseSpanText(span_text);
                const result = if (mem.eql(u8, op, "date_add_span"))
                    input.checkedAdd(span)
                else
                    input.checkedSub(span);
                if (mem.eql(u8, expected_error, "-")) {
                    try testing.expectEqual(try parseDateText(expected_text), try result);
                } else {
                    try testing.expectError(parseError(expected_error), result);
                }
            } else if (mem.eql(u8, op, "date_add_duration")) {
                const duration = try parseDurationText(span_text);
                const result = input.checkedAddDuration(duration);
                if (mem.eql(u8, expected_error, "-")) {
                    try testing.expectEqual(try parseDateText(expected_text), try result);
                } else {
                    try testing.expectError(parseError(expected_error), result);
                }
            } else {
                return error.BadFixture;
            }
        } else {
            const input = try parseDateTimeText(input_text);
            if (mem.eql(u8, op, "dt_add_span") or mem.eql(u8, op, "dt_sub_span")) {
                const span = try parseSpanText(span_text);
                const result = if (mem.eql(u8, op, "dt_add_span"))
                    input.checkedAdd(span)
                else
                    input.checkedSub(span);
                if (mem.eql(u8, expected_error, "-")) {
                    try testing.expectEqual(try parseDateTimeText(expected_text), try result);
                } else {
                    try testing.expectError(parseError(expected_error), result);
                }
            } else if (mem.eql(u8, op, "dt_add_duration")) {
                const duration = try parseDurationText(span_text);
                const result = input.checkedAddDuration(duration);
                if (mem.eql(u8, expected_error, "-")) {
                    try testing.expectEqual(try parseDateTimeText(expected_text), try result);
                } else {
                    try testing.expectError(parseError(expected_error), result);
                }
            } else {
                return error.BadFixture;
            }
        }
        count += 1;
    }
    try testing.expect(count >= 600);
}

test "Date and DateTime until vectors" {
    var lines = mem.splitScalar(u8, civil_until_fixture, '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = mem.splitScalar(u8, line, '\t');
        const kind = try nextField(&fields);
        const op = try nextField(&fields);
        const input_text = try nextField(&fields);
        const other_text = try nextField(&fields);
        const largest_text = try nextField(&fields);
        const expected_error = try nextField(&fields);
        const expected_span = try nextField(&fields);
        try testing.expect(fields.next() == null);
        const expected_kind = if (mem.eql(u8, expected_error, "-")) "ok" else "err";
        try testing.expectEqualStrings(expected_kind, kind);

        const largest = try parseUnit(largest_text);
        if (mem.eql(u8, op, "date_until")) {
            const d1 = try parseDateText(input_text);
            const d2 = try parseDateText(other_text);
            const result = d1.untilSpan(d2, largest);
            if (mem.eql(u8, expected_error, "-")) {
                try testing.expectEqual(try parseSpanText(expected_span), try result);
                const reverse = d2.untilSpan(d1, largest);
                const got_reverse = try reverse;
                try testing.expectEqual(@as(i64, -(try result).years), got_reverse.years);
            } else {
                try testing.expectError(parseError(expected_error), result);
            }
        } else if (mem.eql(u8, op, "dt_until")) {
            const d1 = try parseDateTimeText(input_text);
            const d2 = try parseDateTimeText(other_text);
            const result = d1.until(d2, largest);
            if (mem.eql(u8, expected_error, "-")) {
                try testing.expectEqual(try parseSpanText(expected_span), try result);
            } else {
                try testing.expectError(parseError(expected_error), result);
            }
        } else {
            return error.BadFixture;
        }
        count += 1;
    }
    try testing.expect(count >= 250);
}
