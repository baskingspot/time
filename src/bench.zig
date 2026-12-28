//! The bench suite: registers each area's bench file. `addMod` discovers
//! every top-level `pub fn benchmark*` declaration.

const testingx = @import("testingx");

const civil_bench = @import("civil_bench.zig");
const duration_bench = @import("duration_bench.zig");
const rfc3339_bench = @import("fmt/rfc3339_bench.zig");
const rfc9557_bench = @import("fmt/rfc9557_bench.zig");
const tz_bench = @import("tz_bench.zig");

pub fn benchmarkMain(b: *testingx.B) !void {
    try b.addMod(civil_bench);
    try b.addMod(duration_bench);
    try b.addMod(rfc3339_bench);
    try b.addMod(rfc9557_bench);
    try b.addMod(tz_bench);
}
