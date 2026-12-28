//! Placeholder executable for the library package.

const std = @import("std");
const testing = std.testing;

const time = @import("time");

pub fn main(init: std.process.Init) !void {
    _ = init;
    std.debug.print("time: a date and time library\n", .{});
}

test "module import works" {
    const date: time.civil.Date = try .init(1970, 1, 1);
    try testing.expectEqual(@as(i32, 0), date.toUnixEpochDay());
}
