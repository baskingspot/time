//! The civil module's benchmarks: epoch-day conversion, weekday, day
//! arithmetic, ISO week dates, and datetime validation.

const testingx = @import("testingx");
const time = @import("time");
const Date = time.civil.Date;
const DateTime = time.civil.DateTime;
const IsoWeekDate = time.civil.IsoWeekDate;

const count = 64;

fn makeDate(index: u32) Date {
    return .{
        .year = @intCast(1900 + (index * 13) % 200),
        .month = @intCast(1 + index % 12),
        .day = @intCast(1 + index % 28),
    };
}

fn makeDates() [count]Date {
    var dates: [count]Date = undefined;
    for (&dates, 0..) |*date, index| {
        date.* = makeDate(@intCast(index));
    }
    return dates;
}

fn makeIsoWeekDates() [count]IsoWeekDate {
    var weekdates: [count]IsoWeekDate = undefined;
    for (&weekdates, 0..) |*weekdate, index| {
        weekdate.* = makeDate(@intCast(index)).toIsoWeekDate();
    }
    return weekdates;
}

fn makeYears() [count]i16 {
    var years: [count]i16 = undefined;
    for (&years, 0..) |*year, index| {
        year.* = @intCast(-9999 + @as(i32, @intCast(index)) * 313);
    }
    return years;
}

pub fn benchmarkDateToUnixEpochDay(b: *testingx.B) !void {
    const dates = makeDates();
    var sink: i32 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const date = b.blackBox(&dates[@intCast(i & (count - 1))]);
        sink +%= date.toUnixEpochDay();
    }
}

pub fn benchmarkDateFromUnixEpochDay(b: *testingx.B) !void {
    var sink: i32 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const day = @as(i32, @intCast((i * 137_000) % 4_000_000)) - 2_000_000;
        const date: Date = try .fromUnixEpochDay(b.blackBox(&day).*);
        sink +%= date.year;
    }
}

pub fn benchmarkDateWeekday(b: *testingx.B) !void {
    const dates = makeDates();
    var sink: u8 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const date = b.blackBox(&dates[@intCast(i & (count - 1))]);
        sink +%= date.weekday().toMondayZeroOffset();
    }
}

pub fn benchmarkDateAddDays(b: *testingx.B) !void {
    const dates = makeDates();
    var sink: i32 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const date = b.blackBox(&dates[@intCast(i & (count - 1))]);
        const days: i32 = @as(i32, @intCast(i & 255)) - 128;
        const shifted: Date = date.checkedAddDays(days) catch unreachable;
        sink +%= shifted.toUnixEpochDay();
    }
}

pub fn benchmarkDateToIsoWeekDate(b: *testingx.B) !void {
    const dates = makeDates();
    var sink: i32 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const date = b.blackBox(&dates[@intCast(i & (count - 1))]);
        const iso = date.toIsoWeekDate();
        sink +%= @as(i32, iso.year) + iso.week;
    }
}

pub fn benchmarkIsoWeekDateToDate(b: *testingx.B) !void {
    const weekdates = makeIsoWeekDates();
    var sink: i32 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const weekdate = b.blackBox(&weekdates[@intCast(i & (count - 1))]);
        const date = weekdate.toDate();
        sink +%= @as(i32, date.year) + date.month + date.day;
    }
}

pub fn benchmarkIsLongIsoWeekYear(b: *testingx.B) !void {
    const years = makeYears();
    var sink: u8 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const year = b.blackBox(&years[@intCast(i & (count - 1))]);
        sink +%= @intFromBool(IsoWeekDate.isLongIsoWeekYear(year.*));
    }
}

pub fn benchmarkDateTimeInit(b: *testingx.B) !void {
    var sink: i32 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const k = b.blackBox(&i).*;
        const dt: DateTime = try .init(
            2024,
            @intCast(1 + k % 12),
            @intCast(1 + k % 28),
            @intCast(k % 24),
            @intCast(k % 60),
            @intCast(k % 60),
            k % 1_000_000_000,
        );
        sink +%= @as(i32, dt.date.month) + dt.time.hour;
    }
}
