//! Date and time in Zig: instants, civil dates, time zones, and spans.

pub const civil = @import("civil.zig");
pub const fmt = @import("fmt.zig");
pub const Offset = @import("Offset.zig");
pub const Timestamp = @import("Timestamp.zig");
pub const tz = @import("tz.zig");

test {
    _ = @import("civil/calendar.zig");
    _ = @import("civil/weekday.zig");
    _ = @import("civil/Time.zig");
    _ = @import("civil/Date.zig");
    _ = @import("civil/IsoWeekDate.zig");
    _ = @import("civil/DateTime.zig");
    _ = @import("civil_conformance_test.zig");
    _ = @import("Offset.zig");
    _ = @import("Timestamp.zig");
    _ = @import("tz/ambiguous.zig");
    _ = @import("tz/Posix.zig");
    _ = @import("tz/tzif.zig");
    _ = @import("tz/ZoneInfo.zig");
    _ = @import("tz/TimeZone.zig");
    _ = @import("tz/Database.zig");
    _ = @import("tz_conformance_test.zig");
    _ = @import("fmt/rfc3339.zig");
}
