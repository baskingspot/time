//! Date and time in Zig: instants, civil dates, time zones, and spans.

pub const civil = @import("civil.zig");

test {
    _ = @import("civil/calendar.zig");
    _ = @import("civil/weekday.zig");
    _ = @import("civil/Time.zig");
    _ = @import("civil/Date.zig");
    _ = @import("civil/IsoWeekDate.zig");
    _ = @import("civil/DateTime.zig");
    _ = @import("civil_conformance_test.zig");
}
