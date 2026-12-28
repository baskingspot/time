//! Time zone discovery and caching over a zoneinfo directory tree.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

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

pub const Error = error{
    OutOfMemory,
    ZoneNotFound,
    ZoneUnreadable,
    InvalidTzif,
    UnsupportedTzifVersion,
    InvalidFooter,
    InvalidPosixTz,
};

const max_file_bytes: usize = 4 * 1024 * 1024;
const default_roots = [_][]const u8{ "/usr/share/zoneinfo", "/etc/zoneinfo" };

gpa: Allocator,
io: Io,
root: ?[]u8,
tz: ?[]u8,
cache: std.StringHashMap(TimeZone),

/// Opens a zone database. Roots and the `TZ` value are resolved once here.
pub fn init(gpa: Allocator, io: Io, options: Options) Allocator.Error!Database {
    var db: Database = .{
        .gpa = gpa,
        .io = io,
        .root = null,
        .tz = null,
        .cache = .init(gpa),
    };
    errdefer db.deinit();
    if (options.tz) |value| db.tz = try gpa.dupe(u8, value);
    const root = options.dir orelse options.tzdir orelse discoverRoot(io);
    if (root) |path| db.root = try gpa.dupe(u8, path);
    return db;
}

/// Releases every cached handle and owned string.
pub fn deinit(self: *Database) void {
    var it = self.cache.iterator();
    while (it.next()) |entry| {
        self.gpa.free(entry.key_ptr.*);
        entry.value_ptr.deinit();
    }
    self.cache.deinit();
    if (self.root) |root| self.gpa.free(root);
    if (self.tz) |tz| self.gpa.free(tz);
    self.* = undefined;
}

/// Loads a zone by IANA name, caching the parsed handle.
pub fn get(self: *Database, name: []const u8) Error!TimeZone {
    if (!validName(name)) {
        @branchHint(.cold);
        return error.ZoneNotFound;
    }
    if (self.cache.get(name)) |cached| return cached.clone();
    const root = self.root orelse {
        @branchHint(.cold);
        return error.ZoneNotFound;
    };
    const path = try self.gpa.print("{s}/{s}", .{ root, name });
    defer self.gpa.free(path);
    const bytes = try self.readFile(path);
    defer self.gpa.free(bytes);
    const info = try Tzif.parse(self.gpa, bytes, name);
    const tz: TimeZone = .adoptZone(info);
    const key = self.gpa.dupe(u8, name) catch |err| {
        tz.deinit();
        return err;
    };
    self.cache.put(key, tz) catch |err| {
        self.gpa.free(key);
        tz.deinit();
        return err;
    };
    return tz.clone();
}

/// Loads the local zone from `TZ`, an absolute path, or `/etc/localtime`.
pub fn getLocal(self: *Database) Error!TimeZone {
    if (self.tz) |tz_value| {
        var value = tz_value;
        var forced_name = false;
        if (value.len > 0 and value[0] == ':') {
            forced_name = true;
            value = value[1..];
        }
        if (value.len == 0) return .utc(self.gpa);
        if (Io.Dir.path.isAbsolute(value)) {
            const bytes = try self.readFile(value);
            defer self.gpa.free(bytes);
            return TimeZone.fromTzif(self.gpa, bytes);
        }
        if (self.root != null) {
            if (self.get(value)) |zone| return zone else |err| switch (err) {
                error.ZoneNotFound => {},
                else => return err,
            }
        }
        if (forced_name) {
            @branchHint(.cold);
            return error.ZoneNotFound;
        }
        return TimeZone.fromPosix(self.gpa, value);
    }
    const bytes = try self.readFile("/etc/localtime");
    defer self.gpa.free(bytes);
    return TimeZone.fromTzif(self.gpa, bytes);
}

fn readFile(self: *Database, path: []const u8) Error![]u8 {
    return Io.Dir.cwd().readFileAlloc(
        self.io,
        path,
        self.gpa,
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
    if (std.mem.findScalar(u8, name, 0) != null) return false;
    var it = std.mem.splitScalar(u8, name, '/');
    while (it.next()) |component| {
        if (component.len == 0) return false;
        if (std.mem.eql(u8, component, "..")) return false;
        if (std.mem.eql(u8, component, ".")) return false;
    }
    return true;
}

const testing = std.testing;

test "database root, cache, traversal, and local resolution" {
    const gpa = testing.allocator;
    const io = testing.io;
    var db: Database = try .init(gpa, io, .{ .dir = "src/fixtures/tzif" });
    defer db.deinit();

    const ny = try db.get("america-new-york-2026f.tzif");
    defer ny.deinit();
    try testing.expectEqualStrings("america-new-york-2026f.tzif", ny.name().?);
    const dt: DateTime = try .init(2024, 3, 10, 2, 30, 0, 0);
    try testing.expectEqual(@as(i64, 1710055800), (try ny.toTimestamp(dt, .compatible)).seconds);
    const ny_again = try db.get("america-new-york-2026f.tzif");
    defer ny_again.deinit();
    const jan: Timestamp = try .fromDateTime(
        try DateTime.init(2024, 1, 15, 0, 0, 0, 0),
        Offset.utc,
    );
    try testing.expectEqual(@as(i32, -18000), ny_again.toOffset(jan).seconds);

    try testing.expectError(error.ZoneNotFound, db.get("../fixtures/tzif/america-new-york.tzif"));
    try testing.expectError(error.ZoneNotFound, db.get("/etc/zoneinfo/America/New_York"));
    try testing.expectError(error.ZoneNotFound, db.get("no/such/zone"));
    try testing.expectError(error.ZoneNotFound, db.get(""));
    try testing.expectError(error.ZoneNotFound, db.get("a/../b"));
    try testing.expectError(error.ZoneNotFound, db.get("a\x00b"));

    // A POSIX TZ value containing slashes is a rule, not a path.
    var db_posix: Database = try .init(gpa, io, .{
        .dir = "src/fixtures/tzif",
        .tz = "CET-1CEST,M3.5.0,M10.5.0/3",
    });
    defer db_posix.deinit();
    const posix_zone = try db_posix.getLocal();
    defer posix_zone.deinit();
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
    defer db_name.deinit();
    const named = try db_name.getLocal();
    defer named.deinit();
    try testing.expectEqualStrings("america-new-york-2026f.tzif", named.name().?);
    try testing.expectEqual(@as(i32, -18000), named.toOffset(jan).seconds);
    try testing.expectError(error.ZoneNotFound, blk: {
        var db_bad: Database = try .init(gpa, io, .{
            .dir = "src/fixtures/tzif",
            .tz = ":no-such-zone",
        });
        defer db_bad.deinit();
        break :blk db_bad.getLocal();
    });

    // Empty TZ is UTC.
    var db_empty: Database = try .init(gpa, io, .{ .tz = "" });
    defer db_empty.deinit();
    const utc_zone = try db_empty.getLocal();
    defer utc_zone.deinit();
    try testing.expectEqual(@as(i32, 0), utc_zone.toOffset(jan).seconds);

    // TZDIR acts as the root when dir is null.
    var db_tzdir: Database = try .init(gpa, io, .{ .tzdir = "src/fixtures/tzif" });
    defer db_tzdir.deinit();
    const tokyo = try db_tzdir.get("asia-tokyo.tzif");
    defer tokyo.deinit();
    try testing.expectEqual(@as(i32, 32400), tokyo.toOffset(jan).seconds);

    // An absolute path in TZ loads that file directly.
    const cwd = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(cwd);
    const abs_path = try gpa.print("{s}/src/fixtures/tzif/america-new-york-2026f.tzif", .{cwd});
    defer gpa.free(abs_path);
    var db_abs: Database = try .init(gpa, io, .{ .tz = abs_path });
    defer db_abs.deinit();
    const abs_zone = try db_abs.getLocal();
    defer abs_zone.deinit();
    try testing.expect(abs_zone.name() == null);
    try testing.expectEqual(@as(i32, -18000), abs_zone.toOffset(jan).seconds);

    var db_missing_abs: Database = try .init(gpa, io, .{ .tz = "/no/such/zoneinfo/file" });
    defer db_missing_abs.deinit();
    try testing.expectError(error.ZoneNotFound, db_missing_abs.getLocal());
}
