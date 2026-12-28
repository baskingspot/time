//! A fixed offset from UTC, in seconds.
//!
//! Positive offsets are east of the prime meridian. The relation is
//! `civil_time = utc + offset`.

const std = @import("std");

const DateTime = @import("civil/DateTime.zig");
const Timestamp = @import("Timestamp.zig");

const Offset = @This();

seconds: i32,

/// The largest offset west of UTC, 25:59:59 west.
pub const min: Offset = .{ .seconds = -93_599 };
/// The largest offset east of UTC, 25:59:59 east.
pub const max: Offset = .{ .seconds = 93_599 };
/// The zero offset.
pub const utc: Offset = .{ .seconds = 0 };

pub const InitError = error{InvalidOffset};

/// Returns an offset for a validated number of seconds.
pub fn init(seconds: i32) InitError!Offset {
    if (seconds < min.seconds or seconds > max.seconds) {
        @branchHint(.cold);
        return error.InvalidOffset;
    }
    return .{ .seconds = seconds };
}

/// Converts an instant to the civil time at this offset.
pub fn toDateTime(self: Offset, ts: Timestamp) DateTime {
    return ts.toDateTime(self);
}

/// Converts a civil time at this offset to an instant.
pub fn toTimestamp(self: Offset, dt: DateTime) error{OutOfRange}!Timestamp {
    return Timestamp.fromDateTime(dt, self);
}

test "init range" {
    try std.testing.expectEqual(@as(i32, -93_599), (try Offset.init(-93_599)).seconds);
    try std.testing.expectEqual(@as(i32, 93_599), (try Offset.init(93_599)).seconds);
    try std.testing.expectError(error.InvalidOffset, Offset.init(-93_600));
    try std.testing.expectError(error.InvalidOffset, Offset.init(93_600));
    try std.testing.expectEqual(@as(i32, 0), Offset.utc.seconds);
}
