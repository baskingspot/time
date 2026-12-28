//! Mapping a civil datetime to an instant, with gap and fold handling.

const std = @import("std");

const DateTime = @import("../civil/DateTime.zig");
const Offset = @import("../Offset.zig");
const Timestamp = @import("../Timestamp.zig");

/// How a civil datetime in a gap or fold is mapped to an instant.
pub const Disambiguation = enum { compatible, earlier, later, reject };

/// The offset choice for a civil datetime in a time zone.
pub const AmbiguousOffset = union(enum) {
    /// Exactly one offset applies.
    unambiguous: Offset,
    /// The civil time does not exist. The clock jumped from `before` to
    /// `after`.
    gap: struct { before: Offset, after: Offset },
    /// The civil time occurs twice. The earlier occurrence uses `before` and
    /// the later occurrence uses `after`.
    fold: struct { before: Offset, after: Offset },
};

pub const ResolveError = error{ AmbiguousGap, AmbiguousFold, OutOfRange };

/// A civil datetime paired with the offset ambiguity of its time zone.
pub const AmbiguousTimestamp = struct {
    datetime: DateTime,
    offset: AmbiguousOffset,

    /// Chooses an instant with the given disambiguation policy.
    pub fn resolve(self: AmbiguousTimestamp, d: Disambiguation) ResolveError!Timestamp {
        const chosen = switch (self.offset) {
            .unambiguous => |o| o,
            .gap => |g| switch (d) {
                .compatible, .later => g.before,
                .earlier => g.after,
                .reject => {
                    @branchHint(.cold);
                    return error.AmbiguousGap;
                },
            },
            .fold => |f| switch (d) {
                .compatible, .earlier => f.before,
                .later => f.after,
                .reject => {
                    @branchHint(.cold);
                    return error.AmbiguousFold;
                },
            },
        };
        return Timestamp.fromDateTime(self.datetime, chosen);
    }
};

test "resolve table" {
    const testing = std.testing;
    const dt: DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
    const offset_before: Offset = try .init(-5 * 3600);
    const offset_after: Offset = try .init(-4 * 3600);
    const gap: AmbiguousTimestamp = .{
        .datetime = dt,
        .offset = .{ .gap = .{ .before = offset_before, .after = offset_after } },
    };
    try testing.expectEqual(@as(i64, 1_710_055_800), (try gap.resolve(.compatible)).seconds);
    try testing.expectEqual(@as(i64, 1_710_052_200), (try gap.resolve(.earlier)).seconds);
    try testing.expectEqual(@as(i64, 1_710_055_800), (try gap.resolve(.later)).seconds);
    try testing.expectError(error.AmbiguousGap, gap.resolve(.reject));

    const fold_dt: DateTime = try .init(2024, 11, 3, 1, 30, 0, 0);
    const fold: AmbiguousTimestamp = .{
        .datetime = fold_dt,
        .offset = .{ .fold = .{ .before = offset_after, .after = offset_before } },
    };
    try testing.expectEqual(@as(i64, 1_730_611_800), (try fold.resolve(.compatible)).seconds);
    try testing.expectEqual(@as(i64, 1_730_611_800), (try fold.resolve(.earlier)).seconds);
    try testing.expectEqual(@as(i64, 1_730_615_400), (try fold.resolve(.later)).seconds);
    try testing.expectError(error.AmbiguousFold, fold.resolve(.reject));
}
