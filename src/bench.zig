//! The bench suite: registers each area's bench file. `addMod` discovers
//! every top-level `pub fn benchmark*` declaration.

const testingx = @import("testingx");

const civil_bench = @import("civil_bench.zig");

pub fn benchmarkMain(b: *testingx.B) !void {
    try b.addMod(civil_bench);
}
