//! SignedDuration and Span conformance tests driven by the checked-in TSV
//! tables. Expectations come from Python oracles for fixed-unit arithmetic
//! and from jiff's TC39/Temporal test cases for calendar units.
//!
//! The oracle code is in `scripts/gen_fixtures.py`.

const std = @import("std");
const testing = std.testing;

const Date = @import("civil/Date.zig");
const DateTime = @import("civil/DateTime.zig");
const RoundMode = @import("round_mode.zig").RoundMode;
const SignedDuration = @import("SignedDuration.zig");
const Span = @import("Span.zig");
const Unit = @import("unit.zig").Unit;

const signed_duration_fixture = @embedFile("fixtures/signed_duration.tsv");
const span_fixture = @embedFile("fixtures/span.tsv");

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

fn parseRoundMode(text: []const u8) !RoundMode {
    if (std.mem.eql(u8, text, "ceil")) return .ceil;
    if (std.mem.eql(u8, text, "floor")) return .floor;
    if (std.mem.eql(u8, text, "expand")) return .expand;
    if (std.mem.eql(u8, text, "trunc")) return .trunc;
    if (std.mem.eql(u8, text, "halfCeil")) return .halfCeil;
    if (std.mem.eql(u8, text, "halfFloor")) return .halfFloor;
    if (std.mem.eql(u8, text, "halfExpand")) return .halfExpand;
    if (std.mem.eql(u8, text, "halfTrunc")) return .halfTrunc;
    if (std.mem.eql(u8, text, "halfEven")) return .halfEven;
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

fn parseRelative(text: []const u8) !?Span.Relative {
    if (std.mem.eql(u8, text, "none")) return null;
    if (std.mem.eql(u8, text, "day24")) return .days_are_24_hours;
    if (std.mem.startsWith(u8, text, "date:")) {
        const date = try parseDateText(text[5..]);
        return .{ .date = date };
    }
    if (std.mem.startsWith(u8, text, "dt:")) {
        const dt = try parseDateTimeText(text[3..]);
        return .{ .datetime = dt };
    }
    return error.BadFixture;
}

fn parseDurationText(text: []const u8) !SignedDuration {
    const colon = std.mem.findScalar(u8, text, ':') orelse return error.BadFixture;
    const seconds = try parseNumber(i64, text[0..colon]);
    const nanos = try parseNumber(i32, text[colon + 1 ..]);
    const duration: SignedDuration = .{ .seconds = seconds, .nanoseconds = nanos };
    return duration;
}

fn parseSignedDurationOperand(text: []const u8) !SignedDuration {
    const colon = std.mem.findScalar(u8, text, ':') orelse return error.BadFixture;
    const seconds = try parseNumber(i64, text[0..colon]);
    const nanos = try parseNumber(i32, text[colon + 1 ..]);
    return .{ .seconds = seconds, .nanoseconds = nanos };
}

fn parseDurationError(name: []const u8) anyerror {
    if (std.mem.eql(u8, name, "OutOfRange")) return error.OutOfRange;
    if (std.mem.eql(u8, name, "DivisionByZero")) return error.DivisionByZero;
    if (std.mem.eql(u8, name, "InvalidUnit")) return error.InvalidUnit;
    if (std.mem.eql(u8, name, "InvalidIncrement")) return error.InvalidIncrement;
    if (std.mem.eql(u8, name, "InvalidSpan")) return error.InvalidSpan;
    if (std.mem.eql(u8, name, "RelativeRequired")) return error.RelativeRequired;
    return error.BadFixture;
}

fn expectDurationFields(
    exp_seconds: []const u8,
    exp_nanos: []const u8,
    got: SignedDuration,
) !void {
    try testing.expectEqual(try parseNumber(i64, exp_seconds), got.seconds);
    try testing.expectEqual(try parseNumber(i32, exp_nanos), got.nanoseconds);
}

fn expectDuration(
    expected_error: []const u8,
    exp_seconds: []const u8,
    exp_nanos: []const u8,
    actual: anytype,
) !void {
    if (!std.mem.eql(u8, expected_error, "-")) {
        try testing.expectError(parseDurationError(expected_error), actual);
        return;
    }
    const got = try actual;
    try testing.expectEqual(try parseNumber(i64, exp_seconds), got.seconds);
    try testing.expectEqual(try parseNumber(i32, exp_nanos), got.nanoseconds);
}

test "SignedDuration conformance vectors" {
    var lines = std.mem.splitScalar(u8, signed_duration_fixture, '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const kind = try nextField(&fields);
        const op = try nextField(&fields);
        const a_seconds_text = try nextField(&fields);
        const a_nanos_text = try nextField(&fields);
        const b_text = try nextField(&fields);
        const c_text = try nextField(&fields);
        const expected_error = try nextField(&fields);
        const exp_seconds = try nextField(&fields);
        const exp_nanos = try nextField(&fields);
        const exp_text = try nextField(&fields);
        try testing.expect(fields.next() == null);
        const expected_kind = if (std.mem.eql(u8, expected_error, "-")) "ok" else "err";
        try testing.expectEqualStrings(expected_kind, kind);

        if (std.mem.eql(u8, op, "init")) {
            const seconds = try parseNumber(i64, a_seconds_text);
            const nanos = try parseNumber(i32, a_nanos_text);
            const result = SignedDuration.init(seconds, nanos);
            try expectDuration(expected_error, exp_seconds, exp_nanos, result);
        } else if (std.mem.eql(u8, op, "from_ms")) {
            const input = try parseNumber(i64, a_seconds_text);
            try testing.expectEqualStrings("-", expected_error);
            const got: SignedDuration = .fromMilliseconds(input);
            try expectDurationFields(exp_seconds, exp_nanos, got);
        } else if (std.mem.eql(u8, op, "from_us")) {
            const input = try parseNumber(i64, a_seconds_text);
            try testing.expectEqualStrings("-", expected_error);
            const got: SignedDuration = .fromMicroseconds(input);
            try expectDurationFields(exp_seconds, exp_nanos, got);
        } else if (std.mem.eql(u8, op, "from_ns")) {
            const input = try parseNumber(i64, a_seconds_text);
            try testing.expectEqualStrings("-", expected_error);
            const got: SignedDuration = .fromNanoseconds(input);
            try expectDurationFields(exp_seconds, exp_nanos, got);
        } else if (std.mem.eql(u8, op, "from_sec")) {
            const input = try parseNumber(i64, a_seconds_text);
            try testing.expectEqualStrings("-", expected_error);
            const got: SignedDuration = .fromSeconds(input);
            try expectDurationFields(exp_seconds, exp_nanos, got);
        } else if (std.mem.eql(u8, op, "from_minutes")) {
            const input = try parseNumber(i64, a_seconds_text);
            try expectDuration(
                expected_error,
                exp_seconds,
                exp_nanos,
                SignedDuration.fromMinutes(input),
            );
        } else if (std.mem.eql(u8, op, "from_hours")) {
            const input = try parseNumber(i64, a_seconds_text);
            try expectDuration(
                expected_error,
                exp_seconds,
                exp_nanos,
                SignedDuration.fromHours(input),
            );
        } else if (std.mem.eql(u8, op, "from_ns128")) {
            const input = try parseNumber(i128, a_seconds_text);
            try expectDuration(
                expected_error,
                exp_seconds,
                exp_nanos,
                SignedDuration.fromNanosecondsI128(input),
            );
        } else {
            const nanosecond_text = if (a_nanos_text.len == 0) "0" else a_nanos_text;
            const a: SignedDuration = .{
                .seconds = try parseNumber(i64, a_seconds_text),
                .nanoseconds = try parseNumber(i32, nanosecond_text),
            };
            if (std.mem.eql(u8, op, "neg")) {
                try expectDuration(expected_error, exp_seconds, exp_nanos, a.checkedNeg());
            } else if (std.mem.eql(u8, op, "add")) {
                const b = try parseSignedDurationOperand(b_text);
                try expectDuration(expected_error, exp_seconds, exp_nanos, a.checkedAdd(b));
            } else if (std.mem.eql(u8, op, "sub")) {
                const b = try parseSignedDurationOperand(b_text);
                try expectDuration(expected_error, exp_seconds, exp_nanos, a.checkedSub(b));
            } else if (std.mem.eql(u8, op, "mul")) {
                const factor = try parseNumber(i32, b_text);
                try expectDuration(expected_error, exp_seconds, exp_nanos, a.checkedMul(factor));
            } else if (std.mem.eql(u8, op, "div")) {
                const divisor = try parseNumber(i32, b_text);
                try expectDuration(expected_error, exp_seconds, exp_nanos, a.checkedDiv(divisor));
            } else if (std.mem.eql(u8, op, "round")) {
                const unit = try parseUnit(b_text);
                const comma = std.mem.findScalar(u8, c_text, ',') orelse return error.BadFixture;
                const increment = try parseNumber(i64, c_text[0..comma]);
                const mode = try parseRoundMode(c_text[comma + 1 ..]);
                try expectDuration(
                    expected_error,
                    exp_seconds,
                    exp_nanos,
                    a.round(unit, increment, mode),
                );
            } else if (std.mem.eql(u8, op, "as_ns")) {
                try testing.expectEqual(try parseNumber(i128, exp_text), a.asNanoseconds());
            } else if (std.mem.eql(u8, op, "as_ms")) {
                try testing.expectEqual(try parseNumber(i128, exp_text), a.asMilliseconds());
            } else if (std.mem.eql(u8, op, "as_us")) {
                try testing.expectEqual(try parseNumber(i128, exp_text), a.asMicroseconds());
            } else if (std.mem.eql(u8, op, "as_sec")) {
                try testing.expectEqual(try parseNumber(i64, exp_text), a.asSeconds());
            } else if (std.mem.eql(u8, op, "subsec")) {
                try testing.expectEqual(try parseNumber(i32, exp_text), a.subsecNanoseconds());
            } else if (std.mem.eql(u8, op, "signum")) {
                try testing.expectEqual(try parseNumber(i8, exp_text), a.signum());
            } else {
                return error.BadFixture;
            }
        }
        count += 1;
    }
    try testing.expect(count >= 1200);
}

fn expectSpan(expected_error: []const u8, result_text: []const u8, actual: anytype) !void {
    if (!std.mem.eql(u8, expected_error, "-")) {
        try testing.expectError(parseDurationError(expected_error), actual);
        return;
    }
    const got = try actual;
    try testing.expectEqual(try parseSpanText(result_text), got);
}

test "Span conformance vectors" {
    var lines = std.mem.splitScalar(u8, span_fixture, '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const kind = try nextField(&fields);
        const op = try nextField(&fields);
        const span_a_text = try nextField(&fields);
        const span_b_text = try nextField(&fields);
        const option = try nextField(&fields);
        const expected_error = try nextField(&fields);
        const result_text = try nextField(&fields);
        try testing.expect(fields.next() == null);
        const expected_kind = if (std.mem.eql(u8, expected_error, "-")) "ok" else "err";
        try testing.expectEqualStrings(expected_kind, kind);

        const a = try parseSpanText(span_a_text);
        if (std.mem.eql(u8, op, "add") or std.mem.eql(u8, op, "sub")) {
            const b = try parseSpanText(span_b_text);
            const relative = try parseRelative(option);
            const options: Span.AddOptions = .{ .relative = relative };
            if (std.mem.eql(u8, op, "add")) {
                try expectSpan(expected_error, result_text, a.checkedAdd(b, options));
            } else {
                try expectSpan(expected_error, result_text, a.checkedSub(b, options));
            }
        } else if (std.mem.eql(u8, op, "neg")) {
            try expectSpan(expected_error, result_text, a.checkedNeg());
        } else if (std.mem.eql(u8, op, "mul")) {
            const factor = try parseNumber(i64, span_b_text);
            try expectSpan(expected_error, result_text, a.checkedMul(factor));
        } else if (std.mem.eql(u8, op, "to_duration")) {
            const relative = try parseRelative(option);
            const result = a.toDuration(.{ .relative = relative });
            if (!std.mem.eql(u8, expected_error, "-")) {
                try testing.expectError(parseDurationError(expected_error), result);
            } else {
                const got = try result;
                const expected = try parseDurationText(result_text);
                try testing.expectEqual(expected.seconds, got.seconds);
                try testing.expectEqual(expected.nanoseconds, got.nanoseconds);
            }
        } else if (std.mem.eql(u8, op, "total")) {
            const bar = std.mem.findScalar(u8, option, '|') orelse return error.BadFixture;
            const unit = try parseUnit(option[0..bar]);
            const relative = try parseRelative(option[bar + 1 ..]);
            const result = a.total(unit, .{ .relative = relative });
            if (!std.mem.eql(u8, expected_error, "-")) {
                try testing.expectError(parseDurationError(expected_error), result);
            } else {
                const got = try result;
                const expected = try std.fmt.parseFloat(f64, result_text);
                const tolerance = @max(1e-12, @abs(expected) * 1e-12);
                try testing.expectApproxEqAbs(expected, got, tolerance);
            }
        } else if (std.mem.eql(u8, op, "round")) {
            const bar = std.mem.findScalar(u8, option, '|') orelse return error.BadFixture;
            var pieces = std.mem.splitScalar(u8, option[0..bar], ',');
            const largest_text = try nextField(&pieces);
            const smallest_text = try nextField(&pieces);
            const mode_text = try nextField(&pieces);
            const increment_text = try nextField(&pieces);
            try testing.expect(pieces.next() == null);
            const largest: ?Unit = if (std.mem.eql(u8, largest_text, "-"))
                null
            else
                try parseUnit(largest_text);
            const options: Span.RoundOptions = .{
                .largest = largest,
                .smallest = try parseUnit(smallest_text),
                .mode = try parseRoundMode(mode_text),
                .increment = try parseNumber(i64, increment_text),
                .relative = try parseRelative(option[bar + 1 ..]),
            };
            try expectSpan(expected_error, result_text, a.round(options));
        } else {
            return error.BadFixture;
        }
        count += 1;
    }
    try testing.expect(count >= 200);
}
