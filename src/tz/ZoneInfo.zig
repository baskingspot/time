//! Parsed, immutable time zone data owned behind a reference count.

const std = @import("std");
const atomic = std.atomic;
const mem = std.mem;
const Allocator = mem.Allocator;

const DateTime = @import("../civil/DateTime.zig");
const Offset = @import("../Offset.zig");
const Posix = @import("Posix.zig");

const ZoneInfo = @This();

allocator: Allocator,
refs: atomic.Value(u32),
name_buf: ?[]u8,
version: u8,
/// Transition instants in Unix seconds, strictly ascending. The first entry
/// is a synthetic transition at `Timestamp.min.seconds` that carries the
/// offset in effect at the start of the representable range.
transitions: []i64,
/// Local time type index for each transition.
transition_types: []u8,
/// Civil start of each transition's ambiguous wall-clock range.
starts: []DateTime,
/// Civil end (exclusive) of each transition's ambiguous wall-clock range.
ends: []DateTime,
kinds: []TransitionKind,
local_types: []LocalTimeType,
designations: []u8,
posix: ?Posix,

pub const TransitionKind = enum { unambiguous, gap, fold };

pub const LocalTimeType = struct {
    offset: Offset,
    is_dst: bool,
    designation_off: u32,
    designation_len: u32,
};

pub fn create(gpa: Allocator) !*ZoneInfo {
    const info = try gpa.create(ZoneInfo);
    info.* = .{
        .allocator = gpa,
        .refs = .init(1),
        .name_buf = null,
        .version = 0,
        .transitions = &.{},
        .transition_types = &.{},
        .starts = &.{},
        .ends = &.{},
        .kinds = &.{},
        .local_types = &.{},
        .designations = &.{},
        .posix = null,
    };
    return info;
}

pub fn retain(self: *ZoneInfo) void {
    _ = self.refs.fetchAdd(1, .monotonic);
}

pub fn release(self: *ZoneInfo) void {
    if (self.refs.fetchSub(1, .acq_rel) == 1) {
        self.destroy();
    }
}

fn destroy(self: *ZoneInfo) void {
    const gpa = self.allocator;
    if (self.name_buf) |buf| gpa.free(buf);
    gpa.free(self.transitions);
    gpa.free(self.transition_types);
    gpa.free(self.starts);
    gpa.free(self.ends);
    gpa.free(self.kinds);
    gpa.free(self.local_types);
    gpa.free(self.designations);
    gpa.destroy(self);
}

pub fn name(self: *const ZoneInfo) ?[]const u8 {
    return if (self.name_buf) |buf| buf else null;
}

pub fn abbreviation(self: *const ZoneInfo, typ: LocalTimeType) []const u8 {
    const start: usize = typ.designation_off;
    return self.designations[start .. start + typ.designation_len];
}

pub fn localTimeType(self: *const ZoneInfo, transition_index: usize) LocalTimeType {
    return self.local_types[self.transition_types[transition_index]];
}
