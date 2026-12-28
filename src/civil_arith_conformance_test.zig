//! Civil arithmetic conformance tests: Date and DateTime checkedAdd/checkedSub
//! with Span and SignedDuration, and Date/DateTime until with largest units.

const std = @import("std");
const testing = std.testing;

const Date = @import("civil/Date.zig");
const DateTime = @import("civil/DateTime.zig");
const SignedDuration = @import("SignedDuration.zig");
const Span = @import("Span.zig");
const Unit = @import("unit.zig").Unit;

const civil_add_fixture = @embedFile("fixtures/civil_add.tsv");
const civil_until_fixture = @embedFile("fixtures/civil_until.tsv");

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

fn parseError(name: []const u8) anyerror {
    if (std.mem.eql(u8, name, "OutOfRange")) return error.OutOfRange;
    if (std.mem.eql(u8, name, "InvalidSpan")) return error.InvalidSpan;
    if (std.mem.eql(u8, name, "InvalidUnit")) return error.InvalidUnit;
    return error.BadFixture;
}

fn parseDateText(text: []const u8) !Date {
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
    return Date.init(year, month, day);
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

test "Date and DateTime arithmetic vectors" {
    var lines = std.mem.splitScalar(u8, civil_add_fixture, '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const kind = try nextField(&fields);
        const op = try nextField(&fields);
        const input_text = try nextField(&fields);
        const span_text = try nextField(&fields);
        const expected_error = try nextField(&fields);
        const expected_span = try nextField(&fields);
        const expected_text = try nextField(&fields);
        try testing.expect(fields.next() == null);
        const expected_kind = if (std.mem.eql(u8, expected_error, "-")) "ok" else "err";
        try testing.expectEqualStrings(expected_kind, kind);
        _ = expected_span;

        const is_date = std.mem.startsWith(u8, op, "date_");
        if (is_date) {
            const input = try parseDateText(input_text);
            if (std.mem.eql(u8, op, "date_add_span") or std.mem.eql(u8, op, "date_sub_span")) {
                const span = try parseSpanText(span_text);
                const result = if (std.mem.eql(u8, op, "date_add_span"))
                    input.checkedAdd(span)
                else
                    input.checkedSub(span);
                if (std.mem.eql(u8, expected_error, "-")) {
                    try testing.expectEqual(try parseDateText(expected_text), try result);
                } else {
                    try testing.expectError(parseError(expected_error), result);
                }
            } else if (std.mem.eql(u8, op, "date_add_duration")) {
                const duration = try parseDurationText(span_text);
                const result = input.checkedAddDuration(duration);
                if (std.mem.eql(u8, expected_error, "-")) {
                    try testing.expectEqual(try parseDateText(expected_text), try result);
                } else {
                    try testing.expectError(parseError(expected_error), result);
                }
            } else {
                return error.BadFixture;
            }
        } else {
            const input = try parseDateTimeText(input_text);
            if (std.mem.eql(u8, op, "dt_add_span") or std.mem.eql(u8, op, "dt_sub_span")) {
                const span = try parseSpanText(span_text);
                const result = if (std.mem.eql(u8, op, "dt_add_span"))
                    input.checkedAdd(span)
                else
                    input.checkedSub(span);
                if (std.mem.eql(u8, expected_error, "-")) {
                    try testing.expectEqual(try parseDateTimeText(expected_text), try result);
                } else {
                    try testing.expectError(parseError(expected_error), result);
                }
            } else if (std.mem.eql(u8, op, "dt_add_duration")) {
                const duration = try parseDurationText(span_text);
                const result = input.checkedAddDuration(duration);
                if (std.mem.eql(u8, expected_error, "-")) {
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
    var lines = std.mem.splitScalar(u8, civil_until_fixture, '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const kind = try nextField(&fields);
        const op = try nextField(&fields);
        const input_text = try nextField(&fields);
        const other_text = try nextField(&fields);
        const largest_text = try nextField(&fields);
        const expected_error = try nextField(&fields);
        const expected_span = try nextField(&fields);
        try testing.expect(fields.next() == null);
        const expected_kind = if (std.mem.eql(u8, expected_error, "-")) "ok" else "err";
        try testing.expectEqualStrings(expected_kind, kind);

        const largest = try parseUnit(largest_text);
        if (std.mem.eql(u8, op, "date_until")) {
            const d1 = try parseDateText(input_text);
            const d2 = try parseDateText(other_text);
            const result = d1.untilSpan(d2, largest);
            if (std.mem.eql(u8, expected_error, "-")) {
                try testing.expectEqual(try parseSpanText(expected_span), try result);
                const reverse = d2.untilSpan(d1, largest);
                const got_reverse = try reverse;
                try testing.expectEqual(@as(i64, -(try result).years), got_reverse.years);
            } else {
                try testing.expectError(parseError(expected_error), result);
            }
        } else if (std.mem.eql(u8, op, "dt_until")) {
            const d1 = try parseDateTimeText(input_text);
            const d2 = try parseDateTimeText(other_text);
            const result = d1.until(d2, largest);
            if (std.mem.eql(u8, expected_error, "-")) {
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
