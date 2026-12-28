//! RFC 9557 parse and print benchmarks.

const testingx = @import("testingx");
const time = @import("time");
const rfc9557 = time.fmt.rfc9557;
const Database = time.tz.Database;

const sample_inputs = [_][]const u8{
    "2024-06-15T12:34:56-04:00[America/New_York]",
    "2024-01-15T12:34:56-05:00[America/New_York]",
    "2024-06-15T16:34:56Z[America/New_York]",
    "2024-06-15T12:34:56+01:00[Europe/Dublin]",
    "2024-06-15T12:34:56+05:30[+05:30]",
    "2024-06-15T12:34:56.123456789Z[Asia/Tokyo]",
    "2024-06-15T12:34:56Z[America/New_York][u-ca=iso8601]",
    "2024-01-15T12:34:56-03:30[America/St_Johns]",
};

pub fn benchmarkRfc9557Parse(b: *testingx.B) !void {
    var db: Database = try .init(b.allocator, b.io, .{
        .dir = "src/fixtures/zoneinfo",
    });
    defer db.deinit(b.allocator);
    // Warm the zone cache so the measured loop excludes the first TZif load
    // for every sample zone.
    for (sample_inputs) |sample| {
        var warm = try rfc9557.parseZonedDateTime(&db, b.allocator, b.io, sample, .{});
        warm.deinit(b.allocator);
    }
    var sink: i64 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const text = b.blackBox(&sample_inputs[i % sample_inputs.len]);
        var zdt = try rfc9557.parseZonedDateTime(&db, b.allocator, b.io, text.*, .{});
        defer zdt.deinit(b.allocator);
        sink +%= zdt.timestamp.seconds +% zdt.offset.seconds;
    }
}

pub fn benchmarkRfc9557Print(b: *testingx.B) !void {
    var db: Database = try .init(b.allocator, b.io, .{
        .dir = "src/fixtures/zoneinfo",
    });
    defer db.deinit(b.allocator);
    var zdt = try rfc9557.parseZonedDateTime(
        &db,
        b.allocator,
        b.io,
        "2024-06-15T12:34:56.123456789-04:00[America/New_York]",
        .{},
    );
    defer zdt.deinit(b.allocator);
    var buffer: [128]u8 = undefined;
    var sink: u32 = 0;
    defer b.keepAlive(sink);
    var i: u32 = 0;
    while (try b.loop()) : (i +%= 1) {
        const printed = try rfc9557.printZonedDateTime(zdt, &buffer);
        sink +%= @as(u32, @intCast(printed.len)) +% printed[0];
    }
}
