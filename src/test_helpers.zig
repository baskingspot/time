//! Shared fixture parsers and embedded TZif tables for tests and fuzz targets.

const std = @import("std");
const fmt = std.fmt;
const mem = std.mem;
const meta = std.meta;

const Date = @import("civil/Date.zig");
const DateTime = @import("civil/DateTime.zig");
const RoundMode = @import("round_mode.zig").RoundMode;
const SignedDuration = @import("SignedDuration.zig");
const Span = @import("Span.zig");
const Unit = @import("unit.zig").Unit;

pub const TzifFixture = struct {
    name: []const u8,
    bytes: []const u8,
};

pub const tzif_fixtures = [_]TzifFixture{
    .{
        .name = "America/New_York",
        .bytes = @embedFile("fixtures/tzif/america-new-york-2026f.tzif"),
    },
    .{
        .name = "Australia/Lord_Howe",
        .bytes = @embedFile("fixtures/tzif/australia-lord-howe-2026f.tzif"),
    },
    .{
        .name = "Pacific/Apia",
        .bytes = @embedFile("fixtures/tzif/pacific-apia-2026f.tzif"),
    },
    .{
        .name = "Europe/Dublin",
        .bytes = @embedFile("fixtures/tzif/europe-dublin.tzif"),
    },
    .{
        .name = "Asia/Kathmandu",
        .bytes = @embedFile("fixtures/tzif/asia-kathmandu-2026f.tzif"),
    },
    .{
        .name = "Asia/Jerusalem",
        .bytes = @embedFile("fixtures/tzif/asia-jerusalem-2026f.tzif"),
    },
    .{
        .name = "America/New_York_v1",
        .bytes = @embedFile("fixtures/tzif/america-new-york-v1.tzif"),
    },
    .{ .name = "Test/Slim", .bytes = @embedFile("fixtures/tzif/test-slim.tzif") },
    .{ .name = "Test/Fat", .bytes = @embedFile("fixtures/tzif/test-fat.tzif") },
    .{
        .name = "right/America/New_York",
        .bytes = @embedFile("fixtures/tzif/right-america-new-york.tzif"),
    },
    .{
        .name = "America/St_Johns",
        .bytes = @embedFile("fixtures/tzif/america-st-johns.tzif"),
    },
    .{
        .name = "Antarctica/Troll",
        .bytes = @embedFile("fixtures/tzif/antarctica-troll.tzif"),
    },
    .{ .name = "Asia/Tokyo", .bytes = @embedFile("fixtures/tzif/asia-tokyo.tzif") },
    .{
        .name = "Pacific/Honolulu",
        .bytes = @embedFile("fixtures/tzif/pacific-honolulu.tzif"),
    },
    .{
        .name = "Australia/Sydney_RHEL8",
        .bytes = @embedFile("fixtures/tzif/australia-sydney-rhel8.tzif"),
    },
    .{
        .name = "America/Boa_Vista",
        .bytes = @embedFile("fixtures/tzif/america-boa-vista.tzif"),
    },
    .{
        .name = "America/Sao_Paulo",
        .bytes = @embedFile("fixtures/tzif/america-sao-paulo.tzif"),
    },
    .{
        .name = "America/Sitka",
        .bytes = @embedFile("fixtures/tzif/america-sitka.tzif"),
    },
    .{
        .name = "Australia/Tasmania",
        .bytes = @embedFile("fixtures/tzif/australia-tasmania.tzif"),
    },
    .{ .name = "Etc/UTC", .bytes = @embedFile("fixtures/tzif/utc.tzif") },
    .{
        .name = "America/New_York_2024a",
        .bytes = @embedFile("fixtures/tzif/america-new-york.tzif"),
    },
};

pub const all_tzif_bytes = blk: {
    var out: [tzif_fixtures.len][]const u8 = undefined;
    for (tzif_fixtures, 0..) |f, i| out[i] = f.bytes;
    break :blk out;
};

pub fn tzifFixtureBytes(name: []const u8) ![]const u8 {
    for (tzif_fixtures) |fixture| {
        if (mem.eql(u8, fixture.name, name)) return fixture.bytes;
    }
    return error.UnknownFixture;
}

pub fn nextField(fields: anytype) ![]const u8 {
    return fields.next() orelse return error.BadFixture;
}

pub fn parseNumber(comptime T: type, text: []const u8) !T {
    return fmt.parseInt(T, text, 10);
}

pub fn parseUnit(text: []const u8) !Unit {
    return meta.stringToEnum(Unit, text) orelse error.BadFixture;
}

pub fn parseRoundMode(text: []const u8) !RoundMode {
    return meta.stringToEnum(RoundMode, text) orelse error.BadFixture;
}

pub fn parseDateText(text: []const u8) !Date {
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

pub fn parseDateTimeText(text: []const u8) !DateTime {
    const date_len: usize = if (text[0] == '-') 11 else 10;
    const date = try parseDateText(text[0..date_len]);
    const hour = try parseNumber(u8, text[date_len + 1 .. date_len + 3]);
    const minute = try parseNumber(u8, text[date_len + 4 .. date_len + 6]);
    const second = try parseNumber(u8, text[date_len + 7 .. date_len + 9]);
    const nanosecond = try parseNumber(u32, text[date_len + 10 .. date_len + 19]);
    return DateTime.init(date.year, date.month, date.day, hour, minute, second, nanosecond);
}

pub fn parseSpanText(text: []const u8) !Span {
    var values: [10]i64 = undefined;
    var fields = mem.splitScalar(u8, text, ',');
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

pub fn parseDurationText(text: []const u8) !SignedDuration {
    const colon = mem.findScalar(u8, text, ':') orelse return error.BadFixture;
    return .{
        .seconds = try parseNumber(i64, text[0..colon]),
        .nanoseconds = try parseNumber(i32, text[colon + 1 ..]),
    };
}
