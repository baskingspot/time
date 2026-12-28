//! Shared formatting and parsing primitives for RFC 3339 and RFC 9557.

const std = @import("std");
const ascii = std.ascii;
const time = std.time;

const DateTime = @import("../civil/DateTime.zig");
const Offset = @import("../Offset.zig");

pub const RawOffset = struct {
    sign: u8,
    hour: u32,
    minute: u32,

    pub inline fn toOffset(self: RawOffset) !Offset {
        if (self.hour > 23 or self.minute > 59) return error.InvalidOffset;
        const magnitude: i32 = @as(i32, @intCast(self.hour)) * time.s_per_hour +
            @as(i32, @intCast(self.minute)) * time.s_per_min;
        const seconds: i32 = if (self.sign == '-') -magnitude else magnitude;
        return Offset.init(seconds);
    }
};

/// Parse `[+-]HH:MM` grammar without range-checking hour/minute.
pub inline fn parseColonOffsetRaw(bytes: []const u8) !RawOffset {
    if (bytes.len != 6) return error.InvalidFormat;
    const sign = bytes[0];
    if (sign != '+' and sign != '-') return error.InvalidFormat;
    if (bytes[3] != ':') return error.InvalidFormat;
    return .{
        .sign = sign,
        .hour = try parseDigits(bytes[1..3]),
        .minute = try parseDigits(bytes[4..6]),
    };
}

/// Parse a non-empty slice of ASCII decimal digits.
pub inline fn parseDigits(bytes: []const u8) !u32 {
    var value: u32 = 0;
    for (bytes) |byte| {
        if (!ascii.isDigit(byte)) return error.InvalidFormat;
        value = value * 10 + (byte - '0');
    }
    return value;
}

/// Number of fractional digits needed to print `nanos` with trailing zeros
/// trimmed (`0..=9`).
pub inline fn fractionLen(nanos: u32) usize {
    if (nanos == 0) return 0;
    var len: usize = 9;
    var value = nanos;
    while (value % 10 == 0) : (value /= 10) {
        len -= 1;
    }
    return len;
}

/// Write `YYYY-MM-DDTHH:MM:SS[.fraction]` into `buf`, returning the bytes
/// written. Caller must ensure `dt.date.year` is in `0..=9999` and `buf` has
/// at least `19 + (if (fraction_len == 0) 0 else 1 + fraction_len)` bytes.
pub inline fn writeDateTime(buf: []u8, dt: DateTime, fraction_len: usize) usize {
    writeFour(buf[0..4], @intCast(dt.date.year));
    buf[4] = '-';
    writeTwo(buf[5..7], dt.date.month);
    buf[7] = '-';
    writeTwo(buf[8..10], dt.date.day);
    buf[10] = 'T';
    writeTwo(buf[11..13], dt.time.hour);
    buf[13] = ':';
    writeTwo(buf[14..16], dt.time.minute);
    buf[16] = ':';
    writeTwo(buf[17..19], dt.time.second);
    var index: usize = 19;
    if (fraction_len > 0) {
        buf[index] = '.';
        index += 1;
        var divisor: u32 = 100_000_000;
        var digit: usize = 0;
        while (digit < fraction_len) : (digit += 1) {
            buf[index] = '0' + @as(u8, @intCast((dt.time.nanosecond / divisor) % 10));
            index += 1;
            divisor /= 10;
        }
    }
    return index;
}

pub inline fn writeTwo(dest: *[2]u8, value: u8) void {
    dest[0] = '0' + value / 10;
    dest[1] = '0' + value % 10;
}

pub inline fn writeFour(dest: *[4]u8, value: u16) void {
    dest[0] = '0' + @as(u8, @intCast(value / 1000));
    dest[1] = '0' + @as(u8, @intCast((value / 100) % 10));
    dest[2] = '0' + @as(u8, @intCast((value / 10) % 10));
    dest[3] = '0' + @as(u8, @intCast(value % 10));
}
