//! Placeholder executable for the library package.

const std = @import("std");
const debug = std.debug;
const process = std.process;
const testing = std.testing;

const time = @import("time");

pub fn main(init: process.Init) !void {
    _ = init;
    debug.print("time: a date and time library\n", .{});
}

test "module import works" {
    const date: time.civil.Date = try .init(1970, 1, 1);
    try testing.expectEqual(@as(i32, 0), date.toUnixEpochDay());
}
