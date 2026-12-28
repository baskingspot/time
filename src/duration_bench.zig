//! Span and SignedDuration benchmarks: fixed-unit totals, rounding, calendar
//! round/add, and duration rounding.

const testingx = @import("testingx");
const time = @import("time");
const Date = time.civil.Date;
const DateTime = time.civil.DateTime;
const Span = time.Span;

pub fn benchmarkSpanTotalFixed(b: *testingx.B) !void {
    const span: Span = .{ .hours = 1, .minutes = 30, .seconds = 15, .milliseconds = 250 };
    var sink: f64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const sample = b.blackBox(&span);
        sink += try sample.total(.second, .{});
    }
}

pub fn benchmarkSpanRoundFixed(b: *testingx.B) !void {
    const span: Span = .{ .hours = 1, .minutes = 59, .seconds = 59, .milliseconds = 900 };
    const options: Span.RoundOptions = .{ .smallest = .second, .mode = .halfExpand };
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const sample = b.blackBox(&span);
        const rounded = try sample.round(options);
        sink +%= rounded.hours + rounded.minutes + rounded.seconds;
    }
}

pub fn benchmarkSpanRoundCalendar(b: *testingx.B) !void {
    const span: Span = .{ .years = 1, .months = 11, .days = 24 };
    const options: Span.RoundOptions = .{
        .largest = .year,
        .smallest = .month,
        .mode = .expand,
        .relative = .{ .date = try .init(2022, 1, 1) },
    };
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const sample = b.blackBox(&span);
        const rounded = try sample.round(options);
        sink +%= rounded.years * 12 + rounded.months;
    }
}

pub fn benchmarkSpanAddRelative(b: *testingx.B) !void {
    const first: Span = .{ .months = 1 };
    const second: Span = .{ .days = 1 };
    const options: Span.AddOptions = .{
        .relative = .{ .date = try .init(2024, 1, 31) },
    };
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const a = b.blackBox(&first);
        const added = try a.checkedAdd(b.blackBox(&second).*, options);
        sink +%= added.months * 31 + added.days;
    }
}

pub fn benchmarkSignedDurationRound(b: *testingx.B) !void {
    const duration: time.SignedDuration = try .init(5400, 123_456_789);
    const sample = b.blackBox(&duration);
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const rounded = try sample.round(.second, 15, .halfExpand);
        sink +%= rounded.seconds;
    }
}

pub fn benchmarkSignedDurationAdd(b: *testingx.B) !void {
    const first: time.SignedDuration = try .init(5400, 123_456_789);
    const second: time.SignedDuration = try .init(-1800, -987_654_321);
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const a = b.blackBox(&first);
        const sum = try a.checkedAdd(b.blackBox(&second).*);
        sink +%= sum.seconds +% sum.nanoseconds;
    }
}

pub fn benchmarkDateTimeAddSpan(b: *testingx.B) !void {
    const dt: DateTime = try .init(2024, 2, 29, 12, 34, 56, 123_456_789);
    const span: Span = .{ .years = 1, .months = 1, .days = 2, .hours = 3, .minutes = 4 };
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const sample = b.blackBox(&dt);
        const added = try sample.checkedAdd(b.blackBox(&span).*);
        sink +%= @as(i64, added.date.year);
        sink +%= added.time.hour;
        sink +%= added.time.nanosecond;
    }
}

pub fn benchmarkDateTimeUntil(b: *testingx.B) !void {
    const first: DateTime = try .init(2024, 1, 31, 12, 34, 56, 789);
    const second: DateTime = try .init(2025, 3, 15, 6, 7, 8, 9);
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const sample = b.blackBox(&first);
        const span = try sample.until(b.blackBox(&second).*, .month);
        sink +%= span.months * 31 + span.days + span.hours;
    }
}
