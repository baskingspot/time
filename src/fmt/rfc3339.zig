//! Strict RFC 3339 timestamps.
//!
//! `parseTimestamp` accepts exactly the date-time grammar in RFC 3339 section
//! 5.6 and nothing else. `formatTimestamp` prints UTC with a `Z` suffix into a
//! caller buffer. Neither allocates, does IO, or panics on any input.

const std = @import("std");
const testing = std.testing;

const Date = @import("../civil/Date.zig");
const DateTime = @import("../civil/DateTime.zig");
const Time = @import("../civil/Time.zig");
const Offset = @import("../Offset.zig");
const Timestamp = @import("../Timestamp.zig");

pub const Error = error{
    InvalidFormat,
    InvalidDate,
    InvalidTime,
    InvalidFraction,
    InvalidOffset,
    OutOfRange,
};

/// The civil fields, offset, and offset-unknown marker of an RFC 3339
/// date-time. `offset_unknown` is true for `Z`/`z` and `-00:00`, whose local
/// offset is unknown per RFC 3339 section 4.3 as updated by RFC 9557.
pub const Parts = struct {
    datetime: DateTime,
    offset: Offset,
    offset_unknown: bool,
};

/// Parse a strict RFC 3339 date-time into its civil fields and offset.
///
/// The grammar is `YYYY-MM-DD[Tt]HH:MM:SS[.fraction](Z|z|+HH:MM|-HH:MM)` over
/// the whole input. A fraction has one to nine digits. Second 60 is rejected.
/// This does not range-check the instant against `Timestamp`.
pub fn parseDateTimeParts(input: []const u8) Error!Parts {
    // The shortest valid timestamp is `YYYY-MM-DDTHH:MM:SSZ`, 20 bytes. Every
    // separator before the fraction is at a fixed offset, so grammar errors
    // are found before any semantic validation.
    if (input.len < 20) return error.InvalidFormat;
    if (input[4] != '-' or input[7] != '-') return error.InvalidFormat;
    if (input[10] != 'T' and input[10] != 't') return error.InvalidFormat;
    if (input[13] != ':' or input[16] != ':') return error.InvalidFormat;

    const year = parseDigits(input[0..4]) catch return error.InvalidFormat;
    const month = parseDigits(input[5..7]) catch return error.InvalidFormat;
    const day = parseDigits(input[8..10]) catch return error.InvalidFormat;
    const hour = parseDigits(input[11..13]) catch return error.InvalidFormat;
    const minute = parseDigits(input[14..16]) catch return error.InvalidFormat;
    const second = parseDigits(input[17..19]) catch return error.InvalidFormat;

    var index: usize = 19;
    var fraction: []const u8 = "";
    var fraction_bad = false;
    if (index < input.len and input[index] == '.') {
        index += 1;
        const start = index;
        while (index < input.len and isDigit(input[index])) : (index += 1) {}
        fraction = input[start..index];
        fraction_bad = fraction.len == 0 or fraction.len > 9;
    }

    if (index >= input.len) return error.InvalidFormat;
    const sign_byte = input[index];
    var offset_hour: u32 = 0;
    var offset_minute: u32 = 0;
    var offset_seconds: i32 = 0;
    if (sign_byte == 'Z' or sign_byte == 'z') {
        index += 1;
    } else if (sign_byte == '+' or sign_byte == '-') {
        if (input.len - index != 6) return error.InvalidFormat;
        if (input[index + 3] != ':') return error.InvalidFormat;
        offset_hour = parseDigits(input[index + 1 .. index + 3]) catch {
            return error.InvalidFormat;
        };
        offset_minute = parseDigits(input[index + 4 .. index + 6]) catch {
            return error.InvalidFormat;
        };
        index += 6;
    } else {
        return error.InvalidFormat;
    }
    if (index != input.len) return error.InvalidFormat;

    if (fraction_bad) return error.InvalidFraction;
    if (offset_hour > 23 or offset_minute > 59) return error.InvalidOffset;
    if (sign_byte == '+' or sign_byte == '-') {
        const magnitude: i32 = @as(i32, @intCast(offset_hour)) * 3600 +
            @as(i32, @intCast(offset_minute)) * 60;
        offset_seconds = if (sign_byte == '-') -magnitude else magnitude;
    }

    const date: Date = Date.init(@intCast(year), @intCast(month), @intCast(day)) catch {
        return error.InvalidDate;
    };
    const time: Time = Time.init(
        @intCast(hour),
        @intCast(minute),
        @intCast(second),
        nanosFromFraction(fraction),
    ) catch {
        return error.InvalidTime;
    };
    const offset: Offset = Offset.init(offset_seconds) catch return error.InvalidOffset;
    const offset_unknown = sign_byte == 'Z' or sign_byte == 'z' or
        (sign_byte == '-' and offset_seconds == 0);
    return .{
        .datetime = .fromParts(date, time),
        .offset = offset,
        .offset_unknown = offset_unknown,
    };
}

/// Parse a strict RFC 3339 timestamp into an instant.
///
/// The grammar is `YYYY-MM-DD[Tt]HH:MM:SS[.fraction](Z|z|+HH:MM|-HH:MM)` over
/// the whole input. A fraction has one to nine digits. Second 60 is rejected.
pub fn parseTimestamp(input: []const u8) Error!Timestamp {
    const parts = try parseDateTimeParts(input);
    return Timestamp.fromDateTime(parts.datetime, parts.offset) catch |err| switch (err) {
        error.OutOfRange => return error.OutOfRange,
    };
}

/// Format an instant as strict RFC 3339 in UTC.
///
/// The output is `YYYY-MM-DDTHH:MM:SS[.fraction]Z` with trailing zeros trimmed
/// from the fraction and no fraction when nanoseconds are zero. A timestamp
/// whose UTC year is outside 0000..9999 returns `error.OutOfRange`.
pub fn formatTimestamp(
    ts: Timestamp,
    buf: []u8,
) error{ NoSpaceLeft, OutOfRange }![]const u8 {
    if (ts.nanoseconds < 0 or ts.nanoseconds > 999_999_999) return error.OutOfRange;
    if (ts.seconds < Timestamp.min.seconds or ts.seconds > Timestamp.max.seconds) {
        return error.OutOfRange;
    }
    const datetime: DateTime = ts.toDateTime(Offset.utc);
    const year: i16 = datetime.date.year;
    if (year < 0 or year > 9999) return error.OutOfRange;

    var fraction_len: usize = 0;
    if (ts.nanoseconds != 0) {
        fraction_len = 9;
        var value: u32 = @intCast(ts.nanoseconds);
        while (value % 10 == 0) : (value /= 10) {
            fraction_len -= 1;
        }
    }
    const needed: usize = 20 + if (fraction_len == 0) 0 else 1 + fraction_len;
    if (buf.len < needed) return error.NoSpaceLeft;

    writeFour(buf[0..4], @intCast(year));
    buf[4] = '-';
    writeTwo(buf[5..7], datetime.date.month);
    buf[7] = '-';
    writeTwo(buf[8..10], datetime.date.day);
    buf[10] = 'T';
    writeTwo(buf[11..13], datetime.time.hour);
    buf[13] = ':';
    writeTwo(buf[14..16], datetime.time.minute);
    buf[16] = ':';
    writeTwo(buf[17..19], datetime.time.second);
    var index: usize = 19;
    if (fraction_len > 0) {
        buf[index] = '.';
        index += 1;
        var divisor: u32 = 100_000_000;
        var digit: usize = 0;
        while (digit < fraction_len) : (digit += 1) {
            const value: u32 = @intCast(ts.nanoseconds);
            buf[index] = '0' + @as(u8, @intCast((value / divisor) % 10));
            index += 1;
            divisor /= 10;
        }
    }
    buf[index] = 'Z';
    index += 1;
    return buf[0..index];
}

fn isDigit(byte: u8) bool {
    return byte >= '0' and byte <= '9';
}

fn parseDigits(bytes: []const u8) error{InvalidFormat}!u32 {
    var value: u32 = 0;
    for (bytes) |byte| {
        if (!isDigit(byte)) return error.InvalidFormat;
        value = value * 10 + (byte - '0');
    }
    return value;
}

fn nanosFromFraction(fraction: []const u8) u32 {
    var value: u32 = 0;
    for (fraction) |byte| value = value * 10 + (byte - '0');
    var digits: usize = fraction.len;
    while (digits < 9) : (digits += 1) value *= 10;
    return value;
}

fn writeTwo(dest: []u8, value: u8) void {
    dest[0] = '0' + value / 10;
    dest[1] = '0' + value % 10;
}

fn writeFour(dest: []u8, value: u16) void {
    dest[0] = '0' + @as(u8, @intCast(value / 1000));
    dest[1] = '0' + @as(u8, @intCast((value / 100) % 10));
    dest[2] = '0' + @as(u8, @intCast((value / 10) % 10));
    dest[3] = '0' + @as(u8, @intCast(value % 10));
}

fn errorFromName(name: []const u8) Error {
    if (std.mem.eql(u8, name, "InvalidFormat")) return error.InvalidFormat;
    if (std.mem.eql(u8, name, "InvalidDate")) return error.InvalidDate;
    if (std.mem.eql(u8, name, "InvalidTime")) return error.InvalidTime;
    if (std.mem.eql(u8, name, "InvalidFraction")) return error.InvalidFraction;
    if (std.mem.eql(u8, name, "InvalidOffset")) return error.InvalidOffset;
    if (std.mem.eql(u8, name, "OutOfRange")) return error.OutOfRange;
    unreachable;
}

const vector_fixture = @embedFile("../fixtures/rfc3339.tsv");

test "RFC 3339 conformance vectors" {
    var lines = std.mem.splitScalar(u8, vector_fixture, '\n');
    var ok_count: usize = 0;
    var error_count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const kind = fields.next() orelse return error.BadFixture;
        const expected_error = fields.next() orelse return error.BadFixture;
        const seconds_text = fields.next() orelse return error.BadFixture;
        const nanos_text = fields.next() orelse return error.BadFixture;
        const canonical = fields.next() orelse return error.BadFixture;
        const input = fields.next() orelse return error.BadFixture;
        try testing.expect(fields.next() == null);

        if (std.mem.eql(u8, kind, "ok")) {
            const ts: Timestamp = try parseTimestamp(input);
            const seconds = try std.fmt.parseInt(i64, seconds_text, 10);
            const nanos = try std.fmt.parseInt(i32, nanos_text, 10);
            try testing.expectEqual(seconds, ts.seconds);
            try testing.expectEqual(nanos, ts.nanoseconds);
            var buf: [64]u8 = undefined;
            if (std.mem.eql(u8, canonical, "-")) {
                try testing.expectError(error.OutOfRange, formatTimestamp(ts, &buf));
            } else {
                const printed = try formatTimestamp(ts, &buf);
                try testing.expectEqualStrings(canonical, printed);
                const reparsed: Timestamp = try parseTimestamp(printed);
                try testing.expectEqual(ts.seconds, reparsed.seconds);
                try testing.expectEqual(ts.nanoseconds, reparsed.nanoseconds);
            }
            ok_count += 1;
        } else {
            const expected = errorFromName(expected_error);
            try testing.expectError(expected, parseTimestamp(input));
            error_count += 1;
        }
    }
    try testing.expect(ok_count >= 30);
    try testing.expect(error_count >= 50);
}

test "format needs exactly the advertised buffer" {
    const ts: Timestamp = try .init(1718454896, 123_400_000);
    var big: [64]u8 = undefined;
    const printed = try formatTimestamp(ts, &big);
    try testing.expectEqualStrings("2024-06-15T12:34:56.1234Z", printed);
    try testing.expectEqual(@as(usize, 25), printed.len);

    var exact: [25]u8 = undefined;
    const exact_print = try formatTimestamp(ts, &exact);
    try testing.expectEqualStrings(printed, exact_print);

    var small: [24]u8 = undefined;
    try testing.expectError(error.NoSpaceLeft, formatTimestamp(ts, &small));
}

test "format rejects years outside RFC 3339" {
    var buf: [64]u8 = undefined;
    const max_print = try formatTimestamp(Timestamp.max, &buf);
    try testing.expectEqualStrings("9999-12-30T22:00:00.999999999Z", max_print);
    // Timestamp.min is in year -9999, below RFC 3339's four-digit year.
    try testing.expectError(error.OutOfRange, formatTimestamp(Timestamp.min, &buf));
}

test "format rejects unnormalized timestamps" {
    var buf: [64]u8 = undefined;
    const negative_nanos: Timestamp = .{ .seconds = 0, .nanoseconds = -1 };
    try testing.expectError(error.OutOfRange, formatTimestamp(negative_nanos, &buf));
    const big_nanos: Timestamp = .{ .seconds = 0, .nanoseconds = 1_000_000_000 };
    try testing.expectError(error.OutOfRange, formatTimestamp(big_nanos, &buf));
    const out_of_range: Timestamp = .{ .seconds = Timestamp.max.seconds + 1, .nanoseconds = 0 };
    try testing.expectError(error.OutOfRange, formatTimestamp(out_of_range, &buf));
}

test "embedded control bytes are rejected" {
    try testing.expectError(error.InvalidFormat, parseTimestamp("2024-06-15T12:34:56Z\x00"));
    try testing.expectError(error.InvalidFormat, parseTimestamp("2024-06-15T12:34:56Z\r"));
    try testing.expectError(error.InvalidFormat, parseTimestamp("2024-06-15T12:34:56\tZ"));
    try testing.expectError(error.InvalidFormat, parseTimestamp("2024-06-15T12:34:\x0056Z"));
}
