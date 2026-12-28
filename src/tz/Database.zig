//! Time zone discovery and caching over a zoneinfo directory tree.

const std = @import("std");
const StringArrayHashMap = std.array_hash_map.String;
const Io = std.Io;
const mem = std.mem;
const Allocator = mem.Allocator;
const process = std.process;
const testing = std.testing;

const DateTime = @import("../civil/DateTime.zig");
const Offset = @import("../Offset.zig");
const Timestamp = @import("../Timestamp.zig");
const TimeZone = @import("TimeZone.zig");
const Tzif = @import("tzif.zig");

const Database = @This();

pub const Options = struct {
    /// Zoneinfo root. Null means discover the default system roots.
    dir: ?[]const u8 = null,
    /// Value of `TZ` for `getLocal`.
    tz: ?[]const u8 = null,
    /// Value of `TZDIR`, used as the root when `dir` is null.
    tzdir: ?[]const u8 = null,
};

const max_file_bytes: usize = 4 * 1024 * 1024;
const default_roots = [_][]const u8{ "/usr/share/zoneinfo", "/etc/zoneinfo" };

root: ?[]u8,
tz: ?[]u8,
cache: StringArrayHashMap(TimeZone),

pub const empty: Database = .{
    .root = null,
    .tz = null,
    .cache = .empty,
};

/// Opens a zone database. Roots and the `TZ` value are resolved once here.
pub fn init(gpa: Allocator, io: Io, options: Options) !Database {
    var db: Database = .empty;
    errdefer db.deinit(gpa);
    if (options.tz) |value| db.tz = try gpa.dupe(u8, value);
    const root = options.dir orelse options.tzdir orelse discoverRoot(io);
    if (root) |path| db.root = try gpa.dupe(u8, path);
    return db;
}

/// Releases every cached handle and owned string.
pub fn deinit(self: *Database, gpa: Allocator) void {
    var it = self.cache.iterator();
    while (it.next()) |entry| {
        gpa.free(entry.key_ptr.*);
        entry.value_ptr.deinit(gpa);
    }
    self.cache.deinit(gpa);
    if (self.root) |root| gpa.free(root);
    if (self.tz) |tz| gpa.free(tz);
    self.* = undefined;
}

/// Loads a zone by IANA name, caching the parsed handle.
pub fn get(self: *Database, gpa: Allocator, io: Io, name: []const u8) !TimeZone {
    if (!validName(name)) {
        @branchHint(.cold);
        return error.ZoneNotFound;
    }
    if (self.cache.get(name)) |cached| return cached.clone();
    const root = self.root orelse {
        @branchHint(.cold);
        return error.ZoneNotFound;
    };
    const path = try gpa.print("{s}/{s}", .{ root, name });
    defer gpa.free(path);
    const bytes = try readFile(gpa, io, path);
    defer gpa.free(bytes);
    const info = try Tzif.parse(gpa, bytes, name);
    const tz: TimeZone = .adoptZone(info);
    errdefer tz.deinit(gpa);
    const key = try gpa.dupe(u8, name);
    errdefer gpa.free(key);
    try self.cache.put(gpa, key, tz);
    return tz.clone();
}

/// Loads the local zone from `TZ`, an absolute path, or `/etc/localtime`.
pub fn getLocal(self: *Database, gpa: Allocator, io: Io) !TimeZone {
    if (self.tz) |tz_value| {
        var value = tz_value;
        var forced_name = false;
        if (value.len > 0 and value[0] == ':') {
            forced_name = true;
            value = value[1..];
        }
        if (value.len == 0) return .utc();
        if (Io.Dir.path.isAbsolute(value)) {
            const bytes = try readFile(gpa, io, value);
            defer gpa.free(bytes);
            return .fromTzif(gpa, bytes);
        }
        if (self.root != null) {
            if (self.get(gpa, io, value)) |zone| return zone else |err| switch (err) {
                error.ZoneNotFound => {},
                else => return err,
            }
        }
        if (forced_name) {
            @branchHint(.cold);
            return error.ZoneNotFound;
        }
        return .fromPosix(gpa, value);
    }
    const bytes = try readFile(gpa, io, "/etc/localtime");
    defer gpa.free(bytes);
    return .fromTzif(gpa, bytes);
}

fn readFile(gpa: Allocator, io: Io, path: []const u8) ![]u8 {
    return Io.Dir.cwd().readFileAlloc(
        io,
        path,
        gpa,
        .limited(max_file_bytes),
    ) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.FileNotFound => error.ZoneNotFound,
        else => error.ZoneUnreadable,
    };
}

fn discoverRoot(io: Io) ?[]const u8 {
    for (default_roots) |root| {
        Io.Dir.cwd().access(io, root, .{}) catch continue;
        return root;
    }
    return null;
}

fn validName(name: []const u8) bool {
    if (name.len == 0) return false;
    if (name[0] == '/') return false;
    if (mem.findScalar(u8, name, 0) != null) return false;
    var it = mem.splitScalar(u8, name, '/');
    while (it.next()) |component| {
        if (component.len == 0) return false;
        if (mem.eql(u8, component, "..")) return false;
        if (mem.eql(u8, component, ".")) return false;
    }
    return true;
}

test "database root, cache, traversal, and local resolution" {
    const gpa = testing.allocator;
    const io = testing.io;
    var db: Database = try .init(gpa, io, .{ .dir = "src/fixtures/tzif" });
    defer db.deinit(gpa);

    const ny = try db.get(gpa, io, "america-new-york-2026f.tzif");
    defer ny.deinit(gpa);
    try testing.expectEqualStrings("america-new-york-2026f.tzif", ny.name().?);
    const dt: DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
    try testing.expectEqual(@as(i64, 1710055800), (try ny.toTimestamp(dt, .compatible)).seconds);
    const ny_again = try db.get(gpa, io, "america-new-york-2026f.tzif");
    defer ny_again.deinit(gpa);
    const jan: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 1, 15, 0, 0, 0, 0),
        Offset.utc,
    );
    try testing.expectEqual(@as(i32, -18000), ny_again.toOffset(jan).seconds);

    try testing.expectError(
        error.ZoneNotFound,
        db.get(gpa, io, "../fixtures/tzif/america-new-york.tzif"),
    );
    try testing.expectError(
        error.ZoneNotFound,
        db.get(gpa, io, "/etc/zoneinfo/America/New_York"),
    );
    try testing.expectError(error.ZoneNotFound, db.get(gpa, io, "no/such/zone"));
    try testing.expectError(error.ZoneNotFound, db.get(gpa, io, ""));
    try testing.expectError(error.ZoneNotFound, db.get(gpa, io, "a/../b"));
    try testing.expectError(error.ZoneNotFound, db.get(gpa, io, "a\x00b"));

    // A POSIX TZ value containing slashes is a rule, not a path.
    var db_posix: Database = try .init(gpa, io, .{
        .dir = "src/fixtures/tzif",
        .tz = "CET-1CEST,M3.5.0,M10.5.0/3",
    });
    defer db_posix.deinit(gpa);
    const posix_zone = try db_posix.getLocal(gpa, io);
    defer posix_zone.deinit(gpa);
    try testing.expectEqual(@as(i32, 3600), posix_zone.toOffset(jan).seconds);
    const jul: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 7, 15, 0, 0, 0, 0),
        Offset.utc,
    );
    try testing.expectEqual(@as(i32, 7200), posix_zone.toOffset(jul).seconds);

    // A leading colon forces a zone name.
    var db_name: Database = try .init(gpa, io, .{
        .dir = "src/fixtures/tzif",
        .tz = ":america-new-york-2026f.tzif",
    });
    defer db_name.deinit(gpa);
    const named = try db_name.getLocal(gpa, io);
    defer named.deinit(gpa);
    try testing.expectEqualStrings("america-new-york-2026f.tzif", named.name().?);
    try testing.expectEqual(@as(i32, -18000), named.toOffset(jan).seconds);
    try testing.expectError(error.ZoneNotFound, blk: {
        var db_bad: Database = try .init(gpa, io, .{
            .dir = "src/fixtures/tzif",
            .tz = ":no-such-zone",
        });
        defer db_bad.deinit(gpa);
        break :blk db_bad.getLocal(gpa, io);
    });

    // Empty TZ is UTC.
    var db_empty: Database = try .init(gpa, io, .{ .tz = "" });
    defer db_empty.deinit(gpa);
    const utc_zone = try db_empty.getLocal(gpa, io);
    defer utc_zone.deinit(gpa);
    try testing.expectEqual(@as(i32, 0), utc_zone.toOffset(jan).seconds);

    // TZDIR acts as the root when dir is null.
    var db_tzdir: Database = try .init(gpa, io, .{ .tzdir = "src/fixtures/tzif" });
    defer db_tzdir.deinit(gpa);
    const tokyo = try db_tzdir.get(gpa, io, "asia-tokyo.tzif");
    defer tokyo.deinit(gpa);
    try testing.expectEqual(@as(i32, 32400), tokyo.toOffset(jan).seconds);

    // An absolute path in TZ loads that file directly.
    const cwd = try process.currentPathAlloc(io, gpa);
    defer gpa.free(cwd);
    const abs_path = try gpa.print("{s}/src/fixtures/tzif/america-new-york-2026f.tzif", .{cwd});
    defer gpa.free(abs_path);
    var db_abs: Database = try .init(gpa, io, .{ .tz = abs_path });
    defer db_abs.deinit(gpa);
    const abs_zone = try db_abs.getLocal(gpa, io);
    defer abs_zone.deinit(gpa);
    try testing.expect(abs_zone.name() == null);
    try testing.expectEqual(@as(i32, -18000), abs_zone.toOffset(jan).seconds);

    var db_missing_abs: Database = try .init(gpa, io, .{ .tz = "/no/such/zoneinfo/file" });
    defer db_missing_abs.deinit(gpa);
    try testing.expectError(error.ZoneNotFound, db_missing_abs.getLocal(gpa, io));
}
