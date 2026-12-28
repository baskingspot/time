//! RFC 3339 parse and format benchmarks.

const testingx = @import("testingx");
const time = @import("time");
const rfc3339 = time.fmt.rfc3339;
const Timestamp = time.Timestamp;

const count = 64;

const sample_strings = [_][]const u8{
    "2024-06-15T12:34:56Z",
    "2024-06-15T12:34:56.123456789Z",
    "1969-12-31T23:59:59.999999999Z",
    "2024-06-15T12:34:56+05:30",
    "2024-06-15T12:34:56-08:00",
    "2024-02-29T12:00:00.5+23:59",
    "2000-01-01T00:00:00.000001Z",
    "9999-12-30T21:59:59.9-00:00",
};

fn makeStamps() [count]Timestamp {
    var stamps: [count]Timestamp = undefined;
    for (&stamps, 0..) |*stamp, index| {
        const i: i64 = @intCast(index);
        stamp.* = .{
            .seconds = 1_700_000_000 + i * 937_301 - 400_000_000,
            .nanoseconds = @intCast((@as(u64, index) * 123_456_789) % 1_000_000_000),
        };
    }
    return stamps;
}

pub fn benchmarkRfc3339Parse(b: *testingx.B) !void {
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const text = b.blackBox(&sample_strings[i % sample_strings.len]);
        const ts = try rfc3339.parseTimestamp(text.*);
        sink +%= ts.seconds +% ts.nanoseconds;
    }
}

pub fn benchmarkRfc3339Format(b: *testingx.B) !void {
    const stamps = makeStamps();
    var buffer: [64]u8 = undefined;
    var sink: u32 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const stamp = b.blackBox(&stamps[@intCast(i & (count - 1))]);
        const printed = try rfc3339.formatTimestamp(stamp.*, &buffer);
        sink +%= @as(u32, @intCast(printed.len)) +% printed[0];
    }
}
