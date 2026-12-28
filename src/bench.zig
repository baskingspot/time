//! Placeholder benchmark suite. Replace these rows with benchmarks for this
//! package's hot paths, one `*_bench.zig` file per area. `just bench-smoke`
//! runs every row in CI so the suite cannot rot.

const testingx = @import("testingx");
const time = @import("time");

pub fn benchmarkMain(b: *testingx.B) !void {
    try b.add("Placeholder/Add", benchmarkAdd);
}

fn benchmarkAdd(b: *testingx.B) !void {
    var sum: i32 = 0;
    defer b.keepAlive(sum);
    while (try b.loop()) {
        sum +%= time.add(b.blackBox(@as(i32, 1)), 2);
    }
}
