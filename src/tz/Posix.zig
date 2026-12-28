//! POSIX TZ rules: `std offset [dst [offset] [,start[/time],end[/time]]]`.
//!
//! RFC 8536 section 3.3.1 version 3 extensions are accepted: signed
//! transition hours up to 167, and an all-year DST rule.

const std = @import("std");

const calendar = @import("../civil/calendar.zig");
const Date = @import("../civil/Date.zig");
const DateTime = @import("../civil/DateTime.zig");
const Offset = @import("../Offset.zig");
const Timestamp = @import("../Timestamp.zig");
const Ambiguous = @import("ambiguous.zig");
const AmbiguousOffset = Ambiguous.AmbiguousOffset;

const Posix = @This();

pub const ParseError = error{InvalidPosixTz};

/// Longest accepted abbreviation, quoted or not.
pub const max_abbreviation_len = 32;

const seconds_per_day: i64 = 86_400;
const civil_min_seconds: i64 = -377_705_116_800;
const civil_max_seconds: i64 = 253_402_300_799;
const min_year: i16 = -9999;
const max_year: i16 = 9999;

const Abbreviation = struct {
    bytes: [max_abbreviation_len]u8 = undefined,
    len: u8 = 0,

    fn init(text: []const u8) ParseError!Abbreviation {
        if (text.len < 3 or text.len > max_abbreviation_len) {
            return error.InvalidPosixTz;
        }
        var abbrev: Abbreviation = .{};
        @memcpy(abbrev.bytes[0..text.len], text);
        abbrev.len = @intCast(text.len);
        return abbrev;
    }

    fn slice(self: *const Abbreviation) []const u8 {
        return self.bytes[0..self.len];
    }
};

const RuleDay = union(enum) {
    /// `Jn`, `1..=365`; February 29 is never counted.
    julian_no_leap: u16,
    /// `n`, `0..=365`; February 29 is counted.
    julian_leap: u16,
    /// `Mm.w.d`, week `1..=5` where 5 means the last occurrence.
    weekday_of_month: struct { month: u8, week: u8, weekday: u8 },
};

const Rule = struct {
    day: RuleDay,
    /// Seconds from midnight; may be negative or pass 86400.
    time: i32,
};

pub const Dst = struct {
    abbrev: Abbreviation,
    offset: Offset,
    start: Rule,
    end: Rule,
};

standard: Abbreviation,
/// UTC offset of standard time. POSIX writes the negated value.
std_offset: Offset,
dst: ?Dst,

/// Parses a complete POSIX TZ string.
pub fn parse(input: []const u8) ParseError!Posix {
    var parser: Parser = .{ .input = input };
    const tz = try parser.parsePosix();
    if (parser.pos != input.len) {
        @branchHint(.cold);
        return error.InvalidPosixTz;
    }
    return tz;
}

pub fn stdAbbreviation(self: *const Posix) []const u8 {
    return self.standard.slice();
}

pub fn dstAbbreviation(self: *const Posix) ?[]const u8 {
    if (self.dst) |*d| return d.abbrev.slice();
    return null;
}

pub fn abbreviationFor(self: *const Posix, is_dst: bool) []const u8 {
    if (!is_dst) return self.standard.slice();
    if (self.dst) |*d| return d.abbrev.slice();
    return self.standard.slice();
}

pub const OffsetResult = struct {
    offset: Offset,
    is_dst: bool,
};

/// Returns the offset in effect at the instant.
pub fn toOffset(self: *const Posix, ts: Timestamp) Offset {
    return self.toOffsetResult(ts).offset;
}

/// Returns the offset and whether DST is in effect at the instant.
pub fn toOffsetResult(self: *const Posix, ts: Timestamp) OffsetResult {
    const d = self.dst orelse {
        return .{ .offset = self.std_offset, .is_dst = false };
    };
    const info = self.dstInfoForYear(utcYearOfSeconds(ts.seconds)) orelse {
        return .{ .offset = self.std_offset, .is_dst = false };
    };
    if (self.inDstUtc(ts.seconds, info)) {
        return .{ .offset = d.offset, .is_dst = true };
    }
    return .{ .offset = self.std_offset, .is_dst = false };
}

/// Classifies a civil datetime against this rule as unambiguous, a gap, or a
/// fold.
pub fn toAmbiguousOffset(self: *const Posix, dt: DateTime) AmbiguousOffset {
    const d = self.dst orelse return .{ .unambiguous = self.std_offset };
    if (d.offset.seconds == self.std_offset.seconds) {
        return .{ .unambiguous = self.std_offset };
    }
    const local = civilToSeconds(dt);
    const std_utc = std.math.clamp(
        local - self.std_offset.seconds,
        civil_min_seconds,
        civil_max_seconds,
    );
    const dst_utc = std.math.clamp(local - d.offset.seconds, civil_min_seconds, civil_max_seconds);
    const std_year = utcYearOfSeconds(std_utc);
    const dst_year = utcYearOfSeconds(dst_utc);
    const std_info = self.dstInfoForYear(std_year) orelse {
        return .{ .unambiguous = self.std_offset };
    };
    const std_valid = !self.inDstUtc(std_utc, std_info);
    const dst_valid = if (dst_year == std_year)
        self.inDstUtc(dst_utc, std_info)
    else blk: {
        const dst_info = self.dstInfoForYear(dst_year) orelse break :blk false;
        break :blk self.inDstUtc(dst_utc, dst_info);
    };
    const std_is_low = self.std_offset.seconds <= d.offset.seconds;
    const low = if (std_is_low) self.std_offset else d.offset;
    const high = if (std_is_low) d.offset else self.std_offset;
    return switch (std_valid) {
        true => if (dst_valid)
            .{ .fold = .{ .before = high, .after = low } }
        else
            .{ .unambiguous = self.std_offset },
        false => if (dst_valid)
            .{ .unambiguous = d.offset }
        else
            .{ .gap = .{ .before = low, .after = high } },
    };
}

const Event = struct {
    at: i64,
    in_dst: bool,
};

const DstInfo = struct {
    year: i16,
    start: i64,
    end: i64,
    start_month: u8,
    end_month: u8,
    all_year: bool,
    dst_offset: Offset,

    fn inDst(self: DstInfo, utc_secs: i64) bool {
        if (self.all_year) return true;
        if (self.start <= self.end) {
            return utc_secs >= self.start and utc_secs < self.end;
        }
        return !(utc_secs >= self.end and utc_secs < self.start);
    }

    fn needsNeighborYears(self: DstInfo) bool {
        return self.start_month == 1 or self.start_month == 12 or
            self.end_month == 1 or self.end_month == 12;
    }
};

fn dstInfoForYear(self: *const Posix, year: i16) ?DstInfo {
    const d = self.dst orelse return null;
    if (year < min_year or year > max_year) return null;
    const start = self.ruleInstant(year, d.start, self.std_offset);
    const end = self.ruleInstant(year, d.end, d.offset);
    return .{
        .year = year,
        .start = start,
        .end = end,
        .start_month = utcMonthOfSeconds(start),
        .end_month = utcMonthOfSeconds(end),
        .all_year = isAllYear(d, self.std_offset),
        .dst_offset = d.offset,
    };
}

fn inDstUtc(self: *const Posix, utc_secs: i64, info: DstInfo) bool {
    if (info.all_year) return true;
    if (!info.needsNeighborYears()) {
        const months_apart = if (info.start_month > info.end_month)
            info.start_month - info.end_month
        else
            info.end_month - info.start_month;
        if (months_apart > 1 or utc_secs >= @min(info.start, info.end)) {
            return info.inDst(utc_secs);
        }
        var year: i32 = @as(i32, info.year) - 1;
        if (year < min_year) year += 400;
        const prev = self.dstInfoForYear(@intCast(year)) orelse return info.inDst(utc_secs);
        return prev.end < prev.start;
    }
    var best: ?Event = null;
    var year: i32 = @max(@as(i32, min_year), @as(i32, info.year) - 2);
    const last_year: i32 = @min(@as(i32, max_year), @as(i32, info.year) + 2);
    while (year <= last_year) : (year += 1) {
        const di = self.dstInfoForYear(@intCast(year)) orelse continue;
        updateEvent(&best, .{ .at = di.start, .in_dst = true }, utc_secs);
        updateEvent(&best, .{ .at = di.end, .in_dst = false }, utc_secs);
    }
    if (best) |b| return b.in_dst;
    return info.inDst(utc_secs);
}

fn updateEvent(best: *?Event, event: Event, limit: i64) void {
    if (event.at > limit) return;
    if (best.*) |b| {
        if (event.at >= b.at) best.* = event;
    } else {
        best.* = event;
    }
}

fn isAllYear(d: Dst, std_offset: Offset) bool {
    for ([2]bool{ false, true }) |leap| {
        const start = julianSeconds(d.start, leap, std_offset) orelse return false;
        const end = julianSeconds(d.end, leap, d.offset) orelse return false;
        const year_seconds: i64 = @as(i64, if (leap) 366 else 365) * seconds_per_day;
        if (end - start < year_seconds) return false;
    }
    return true;
}

fn julianSeconds(rule: Rule, leap: bool, offset: Offset) ?i64 {
    const day: i64 = switch (rule.day) {
        .julian_no_leap => |j| @as(i64, j) - 1 + (if (leap and j >= 60) @as(i64, 1) else 0),
        .julian_leap => |n| @as(i64, n),
        .weekday_of_month => return null,
    };
    return day * seconds_per_day + rule.time - offset.seconds;
}

fn ruleInstant(self: *const Posix, year: i16, rule: Rule, offset: Offset) i64 {
    _ = self;
    const day_epoch = ruleDayEpochDay(year, rule.day) orelse return yearEndExclusiveSeconds(year);
    const adjust: i64 = @as(i64, rule.time) - offset.seconds;
    const new_day = @as(i64, day_epoch) + @divFloor(adjust, seconds_per_day);
    if (new_day < calendar.min_epoch_day) return civil_min_seconds;
    if (new_day > calendar.max_epoch_day) return civil_max_seconds + 1;
    return new_day * seconds_per_day + @mod(adjust, seconds_per_day);
}

fn yearStartSeconds(year: i16) i64 {
    const first = Date.init(year, 1, 1) catch unreachable;
    return @as(i64, first.toUnixEpochDay()) * seconds_per_day;
}

fn yearEndExclusiveSeconds(year: i16) i64 {
    const days: i64 = if (calendar.isLeapYear(year)) 366 else 365;
    return yearStartSeconds(year) + days * seconds_per_day;
}

fn ruleDayEpochDay(year: i16, day: RuleDay) ?i32 {
    const first = Date.init(year, 1, 1) catch unreachable;
    const jan1 = first.toUnixEpochDay();
    const leap = calendar.isLeapYear(year);
    const offset: i32 = switch (day) {
        .julian_no_leap => |j| blk: {
            const base: i32 = @intCast(j - 1);
            break :blk base + (if (leap and j >= 60) @as(i32, 1) else 0);
        },
        .julian_leap => |n| blk: {
            if (n == 365 and !leap) return null;
            break :blk @intCast(n);
        },
        .weekday_of_month => |mwd| blk: {
            const before = [12]i32{ 0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334 };
            const mut_before = before[mwd.month - 1] + (if (leap and mwd.month > 2) @as(
                i32,
                1,
            ) else 0);
            const first_epoch = jan1 + mut_before;
            const first_weekday: i32 = @mod(first_epoch + 4, 7);
            const delta: i32 = @mod(@as(i32, mwd.weekday) - first_weekday + 7, 7);
            var dom: i32 = 1 + delta;
            const dim: i32 = calendar.daysInMonth(year, mwd.month);
            if (mwd.week == 5) {
                while (dom + 7 <= dim) dom += 7;
            } else {
                dom += 7 * @as(i32, mwd.week - 1);
            }
            break :blk mut_before + dom - 1;
        },
    };
    return jan1 + offset;
}

fn utcYearOfSeconds(secs: i64) i16 {
    const clamped = std.math.clamp(secs, civil_min_seconds, civil_max_seconds);
    const day: i32 = @intCast(@divFloor(clamped, seconds_per_day));
    const date = Date.fromUnixEpochDay(day) catch unreachable;
    return date.year;
}

fn utcMonthOfSeconds(secs: i64) u8 {
    const clamped = std.math.clamp(secs, civil_min_seconds, civil_max_seconds);
    const day: i32 = @intCast(@divFloor(clamped, seconds_per_day));
    const date = Date.fromUnixEpochDay(day) catch unreachable;
    return date.month;
}

fn civilToSeconds(dt: DateTime) i64 {
    return @as(i64, dt.date.toUnixEpochDay()) * seconds_per_day +
        @as(i64, dt.time.hour) * 3600 +
        @as(i64, dt.time.minute) * 60 +
        @as(i64, dt.time.second);
}

const Parser = struct {
    input: []const u8,
    pos: usize = 0,

    fn atEnd(self: *const Parser) bool {
        return self.pos == self.input.len;
    }

    fn peek(self: *const Parser) ?u8 {
        if (self.atEnd()) return null;
        return self.input[self.pos];
    }

    fn bump(self: *Parser) void {
        self.pos += 1;
    }

    fn expect(self: *Parser, byte: u8) ParseError!void {
        if (self.peek() != byte) {
            @branchHint(.cold);
            return error.InvalidPosixTz;
        }
        self.bump();
    }

    fn parsePosix(self: *Parser) ParseError!Posix {
        if (self.atEnd()) return error.InvalidPosixTz;
        const std_abbrev = try self.parseAbbreviation();
        const std_offset = try self.parseOffset();
        if (self.atEnd()) {
            return .{ .standard = std_abbrev, .std_offset = std_offset, .dst = null };
        }
        const next = self.peek() orelse return error.InvalidPosixTz;
        if (!std.ascii.isAlphabetic(next) and next != '<') return error.InvalidPosixTz;
        const dst_abbrev = try self.parseAbbreviation();
        if (self.atEnd()) {
            @branchHint(.cold);
            return error.InvalidPosixTz;
        }
        var dst_offset = Offset.init(std_offset.seconds + 3600) catch {
            return error.InvalidPosixTz;
        };
        if (self.peek() != ',') {
            dst_offset = try self.parseOffset();
            if (self.atEnd()) {
                @branchHint(.cold);
                return error.InvalidPosixTz;
            }
        }
        try self.expect(',');
        const start = try self.parseDateTime();
        try self.expect(',');
        const end = try self.parseDateTime();
        if (!self.atEnd()) return error.InvalidPosixTz;
        return .{
            .standard = std_abbrev,
            .std_offset = std_offset,
            .dst = .{
                .abbrev = dst_abbrev,
                .offset = dst_offset,
                .start = start,
                .end = end,
            },
        };
    }

    fn parseAbbreviation(self: *Parser) ParseError!Abbreviation {
        const ch = self.peek() orelse return error.InvalidPosixTz;
        if (ch == '<') {
            self.bump();
            const start = self.pos;
            while (self.peek()) |c| {
                if (c == '>') break;
                if (!std.ascii.isAlphanumeric(c) and c != '+' and c != '-') {
                    return error.InvalidPosixTz;
                }
                self.bump();
            }
            const text = self.input[start..self.pos];
            try self.expect('>');
            return Abbreviation.init(text);
        }
        const start = self.pos;
        while (self.peek()) |c| {
            if (!std.ascii.isAlphabetic(c)) break;
            self.bump();
        }
        return Abbreviation.init(self.input[start..self.pos]);
    }

    fn parseOffset(self: *Parser) ParseError!Offset {
        var sign: i32 = 1;
        switch (self.peek() orelse return error.InvalidPosixTz) {
            '-' => {
                sign = -1;
                self.bump();
            },
            '+' => {
                self.bump();
            },
            else => {},
        }
        const hour = try self.parseNumberUpTo(2, 24);
        var minute: i32 = 0;
        var second: i32 = 0;
        if (self.peek() == ':') {
            self.bump();
            minute = try self.parseNumberExactly(2, 59);
            if (self.peek() == ':') {
                self.bump();
                second = try self.parseNumberExactly(2, 59);
            }
        }
        const total = sign * (hour * 3600 + minute * 60 + second);
        return Offset.init(-total) catch return error.InvalidPosixTz;
    }

    fn parseRuleTime(self: *Parser) ParseError!i32 {
        var sign: i32 = 1;
        switch (self.peek() orelse return error.InvalidPosixTz) {
            '-' => {
                sign = -1;
                self.bump();
            },
            '+' => {
                self.bump();
            },
            else => {},
        }
        const hour = try self.parseNumberUpTo(3, 167);
        var minute: i32 = 0;
        var second: i32 = 0;
        if (self.peek() == ':') {
            self.bump();
            minute = try self.parseNumberExactly(2, 59);
            if (self.peek() == ':') {
                self.bump();
                second = try self.parseNumberExactly(2, 59);
            }
        }
        return sign * (hour * 3600 + minute * 60 + second);
    }

    fn parseDateTime(self: *Parser) ParseError!Rule {
        const day = try self.parseRuleDay();
        var time: i32 = 2 * 3600;
        if (self.peek() == '/') {
            self.bump();
            time = try self.parseRuleTime();
        }
        return .{ .day = day, .time = time };
    }

    fn parseRuleDay(self: *Parser) ParseError!RuleDay {
        const ch = self.peek() orelse return error.InvalidPosixTz;
        switch (ch) {
            'J' => {
                self.bump();
                const day = try self.parseNumberUpTo(3, 365);
                if (day < 1) return error.InvalidPosixTz;
                return .{ .julian_no_leap = @intCast(day) };
            },
            '0'...'9' => {
                const day = try self.parseNumberUpTo(3, 365);
                return .{ .julian_leap = @intCast(day) };
            },
            'M' => {
                self.bump();
                const month = try self.parseNumberUpTo(2, 12);
                if (month < 1) return error.InvalidPosixTz;
                try self.expect('.');
                const week = try self.parseNumberExactly(1, 5);
                if (week < 1) return error.InvalidPosixTz;
                try self.expect('.');
                const weekday = try self.parseNumberExactly(1, 6);
                return .{
                    .weekday_of_month = .{
                        .month = @intCast(month),
                        .week = @intCast(week),
                        .weekday = @intCast(weekday),
                    },
                };
            },
            else => return error.InvalidPosixTz,
        }
    }

    fn parseNumberUpTo(self: *Parser, max_digits: u8, max_value: i32) ParseError!i32 {
        var value: i32 = 0;
        var digits: u8 = 0;
        while (digits < max_digits) : (digits += 1) {
            const c = self.peek() orelse break;
            if (!std.ascii.isDigit(c)) break;
            value = value * 10 + @as(i32, c - '0');
            self.bump();
        }
        if (digits == 0) return error.InvalidPosixTz;
        if (value > max_value) return error.InvalidPosixTz;
        return value;
    }

    fn parseNumberExactly(self: *Parser, digits: u8, max_value: i32) ParseError!i32 {
        var value: i32 = 0;
        var i: u8 = 0;
        while (i < digits) : (i += 1) {
            const c = self.peek() orelse return error.InvalidPosixTz;
            if (!std.ascii.isDigit(c)) return error.InvalidPosixTz;
            value = value * 10 + @as(i32, c - '0');
            self.bump();
        }
        if (value > max_value) return error.InvalidPosixTz;
        return value;
    }
};

test "parse fixed rule" {
    const testing = std.testing;
    const tz: Posix = try .parse("EST5");
    try testing.expectEqualStrings("EST", tz.stdAbbreviation());
    try testing.expectEqual(@as(i32, -18_000), tz.std_offset.seconds);
    try testing.expect(tz.dst == null);
    const ts: Timestamp = try .fromSeconds(0);
    try testing.expectEqual(@as(i32, -18_000), tz.toOffset(ts).seconds);
}

test "parse dst rule" {
    const testing = std.testing;
    const tz: Posix = try .parse("EST5EDT,M3.2.0,M11.1.0");
    try testing.expectEqualStrings("EDT", tz.dstAbbreviation().?);
    const winter: Timestamp = try .fromSeconds(1_704_164_800); // 2024-01-01T00:00:00Z
    try testing.expectEqual(@as(i32, -18_000), tz.toOffset(winter).seconds);
    const summer: Timestamp = try .fromSeconds(1_720_000_000); // 2024-07-03
    try testing.expectEqual(@as(i32, -14_400), tz.toOffset(summer).seconds);
}

test "gap and fold" {
    const testing = std.testing;
    const tz: Posix = try .parse("EST5EDT,M3.2.0,M11.1.0");
    const gap_dt: DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
    const gap = tz.toAmbiguousOffset(gap_dt);
    try testing.expect(gap == .gap);
    try testing.expectEqual(@as(i32, -18_000), gap.gap.before.seconds);
    try testing.expectEqual(@as(i32, -14_400), gap.gap.after.seconds);
    const fold_dt: DateTime = try .init(2024, 11, 3, 1, 30, 0, 0);
    const fold = tz.toAmbiguousOffset(fold_dt);
    try testing.expect(fold == .fold);
    try testing.expectEqual(@as(i32, -14_400), fold.fold.before.seconds);
    try testing.expectEqual(@as(i32, -18_000), fold.fold.after.seconds);
}

test "v3 all year dst and negative hours" {
    const testing = std.testing;
    const tz: Posix = try .parse("EST5EDT,0/0,J365/25");
    const ts: Timestamp = try .fromSeconds(1_704_164_800);
    const result = tz.toOffsetResult(ts);
    try testing.expect(result.is_dst);
    try testing.expectEqual(@as(i32, -14_400), result.offset.seconds);
    const neg: Posix = try .parse("<-03>3<-02>,M3.5.0/-2,M10.5.0/-1");
    try testing.expectEqual(@as(i32, -10_800), neg.std_offset.seconds);
    try testing.expect(neg.dst != null);
}

test "invalid rules" {
    const testing = std.testing;
    try testing.expectError(error.InvalidPosixTz, Posix.parse(""));
    try testing.expectError(error.InvalidPosixTz, Posix.parse("UTC"));
    try testing.expectError(error.InvalidPosixTz, Posix.parse("EST5EDT"));
    try testing.expectError(error.InvalidPosixTz, Posix.parse("EST5EDT,M3.2.0"));
    try testing.expectError(error.InvalidPosixTz, Posix.parse("EST5EDT,M3.2.0,M11.1.0x"));
    try testing.expectError(error.InvalidPosixTz, Posix.parse("EST25"));
    try testing.expectError(error.InvalidPosixTz, Posix.parse("EST5EDT,M3.2.7,M11.1.0"));
}

test "posix tz conformance table" {
    const fixture = @embedFile("../fixtures/posix_tz.tsv");
    var lines = std.mem.splitScalar(u8, fixture, '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const spec = fields.next().?;
        const ts_text = fields.next().?;
        const offset_text = fields.next().?;
        const abbrev = fields.next().?;
        const is_dst_text = fields.next().?;
        try std.testing.expect(fields.next() == null);
        const p: Posix = try .parse(spec);
        const seconds = try std.fmt.parseInt(i64, ts_text, 10);
        const expected_offset = try std.fmt.parseInt(i32, offset_text, 10);
        const ts: Timestamp = try .fromSeconds(seconds);
        const result = p.toOffsetResult(ts);
        try std.testing.expectEqual(expected_offset, result.offset.seconds);
        try std.testing.expectEqual(expected_offset, p.toOffset(ts).seconds);
        try std.testing.expectEqual(is_dst_text[0] == '1', result.is_dst);
        try std.testing.expectEqualStrings(abbrev, p.abbreviationFor(result.is_dst));
        count += 1;
    }
    try std.testing.expect(count >= 100);
}

test "posix year boundary and all-year rules" {
    const all_year = [_][]const u8{
        "XXX3EDT4,0/0,J365/23",
        "XXX-2<+01>-1,0/0,J365/23",
        "WART4WARST,J1/-4,J365/21",
        "EST5EDT,0/0,J365/25",
        "XXX3EDT4,J1/0,365/23",
        "XXX3EDT4,J2/-24,J365/23",
        "XXX3EDT4,J1/-167:59:59,J365/167:59:59",
    };
    for (all_year) |spec| {
        const p: Posix = try .parse(spec);
        const dst_offset = p.dst.?.offset.seconds;
        for ([_]i16{ -9998, -1, 0, 1, 2024, 2030, 9998 }) |year| {
            const dates = [_]DateTime{
                try .init(year, 1, 1, 0, 0, 0, 0),
                try .init(year, 1, 1, 2, 0, 0, 0),
                try .init(year, 7, 1, 0, 0, 0, 0),
                try .init(year, 12, 31, 23, 59, 59, 0),
            };
            for (dates) |dt| {
                const ts: Timestamp = try .fromDateTime(dt, Offset.utc);
                const result = p.toOffsetResult(ts);
                try std.testing.expect(result.is_dst);
                try std.testing.expectEqual(dst_offset, result.offset.seconds);
                const ambiguous = p.toAmbiguousOffset(dt);
                try std.testing.expect(ambiguous == .unambiguous);
                try std.testing.expectEqual(dst_offset, ambiguous.unambiguous.seconds);
            }
        }
    }

    // Near misses: DST covers all but one second of the year.
    const near1: Posix = try .parse("XXX3EDT4,0/0,J365/22:59:59");
    const std1: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 1, 1, 2, 59, 59, 0),
        Offset.utc,
    );
    const dst1: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 1, 1, 3, 0, 0, 0),
        Offset.utc,
    );
    try std.testing.expect(!near1.toOffsetResult(std1).is_dst);
    try std.testing.expect(near1.toOffsetResult(dst1).is_dst);
    const near2: Posix = try .parse("XXX3EDT4,0/0:00:01,J365/23");
    const std2: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 1, 1, 3, 0, 0, 0),
        Offset.utc,
    );
    const dst2: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 1, 1, 3, 0, 1, 0),
        Offset.utc,
    );
    try std.testing.expect(!near2.toOffsetResult(std2).is_dst);
    try std.testing.expect(near2.toOffsetResult(dst2).is_dst);
    const near3: Posix = try .parse("XXX3EDT4,0/0,364/23");
    const dst3: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 12, 31, 2, 59, 59, 0),
        Offset.utc,
    );
    const std3: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 12, 31, 3, 0, 0, 0),
        Offset.utc,
    );
    const dst3b: Timestamp = try .fromDateTime(
        try DateTime.init(2025, 1, 1, 3, 0, 0, 0),
        Offset.utc,
    );
    try std.testing.expect(near3.toOffsetResult(dst3).is_dst);
    try std.testing.expect(!near3.toOffsetResult(std3).is_dst);
    try std.testing.expect(near3.toOffsetResult(dst3b).is_dst);

    // Fold across the year boundary: EST1EDT,M10.1.0,0/0.
    const tz: Posix = try .parse("EST1EDT,M10.1.0,0/0");
    const fold_dt: DateTime = try .init(2021, 12, 31, 23, 30, 0, 0);
    const amb = tz.toAmbiguousOffset(fold_dt);
    try std.testing.expect(amb == .fold);
    try std.testing.expectEqual(@as(i32, 0), amb.fold.before.seconds);
    try std.testing.expectEqual(@as(i32, -3600), amb.fold.after.seconds);
    const earlier: Timestamp = try .fromDateTime(fold_dt, amb.fold.before);
    const later: Timestamp = try .fromDateTime(fold_dt, amb.fold.after);
    try std.testing.expectEqual(@as(i64, 1640993400), earlier.seconds);
    try std.testing.expectEqual(@as(i64, 1640997000), later.seconds);
    try std.testing.expectEqual(@as(i32, 0), tz.toOffset(earlier).seconds);
    try std.testing.expectEqual(@as(i32, -3600), tz.toOffset(later).seconds);

    // Julian 0-based day 365 in a non-leap year is the end of the year.
    const nonleap: Posix = try .parse("XXX3EDT4,0/0,365");
    const before_end: Timestamp = try .fromDateTime(
        try DateTime.init(2023, 12, 31, 23, 59, 59, 0),
        Offset.utc,
    );
    try std.testing.expect(nonleap.toOffsetResult(before_end).is_dst);
    const after_end: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 1, 1, 0, 0, 0, 0),
        Offset.utc,
    );
    try std.testing.expect(!nonleap.toOffsetResult(after_end).is_dst);
    const leap_before: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 12, 31, 5, 59, 59, 0),
        Offset.utc,
    );
    try std.testing.expect(nonleap.toOffsetResult(leap_before).is_dst);
    const leap_after: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 12, 31, 6, 0, 0, 0),
        Offset.utc,
    );
    try std.testing.expect(!nonleap.toOffsetResult(leap_after).is_dst);
}
