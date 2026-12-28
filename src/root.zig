//! Date and time in Zig: instants, civil dates, time zones, and spans.

pub const civil = @import("civil.zig");
pub const fmt = @import("fmt.zig");
pub const Offset = @import("Offset.zig");
pub const RoundMode = @import("round_mode.zig").RoundMode;
pub const SignedDuration = @import("SignedDuration.zig");
pub const Span = @import("Span.zig");
pub const Timestamp = @import("Timestamp.zig");
pub const tz = @import("tz.zig");
pub const Unit = @import("unit.zig").Unit;
pub const ZonedDateTime = @import("ZonedDateTime.zig");

test {
    _ = @import("civil/calendar.zig");
    _ = @import("civil/weekday.zig");
    _ = @import("civil/Time.zig");
    _ = @import("civil/Date.zig");
    _ = @import("civil/IsoWeekDate.zig");
    _ = @import("civil/DateTime.zig");
    _ = @import("civil_conformance_test.zig");
    _ = @import("unit.zig");
    _ = @import("round_mode.zig");
    _ = @import("SignedDuration.zig");
    _ = @import("Span.zig");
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
    _ = @import("fmt/rfc9557.zig");
    _ = @import("ZonedDateTime.zig");
    _ = @import("duration_conformance_test.zig");
    _ = @import("civil_arith_conformance_test.zig");
    _ = @import("zdt_conformance_test.zig");
}
