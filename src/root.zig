//! Date and time in Zig: civil dates, instants, time zones, and RFC 3339 text.

pub const civil = @import("civil.zig");

test {
    _ = @import("civil/calendar.zig");
    _ = @import("civil/weekday.zig");
    _ = @import("civil/Time.zig");
    _ = @import("civil/Date.zig");
    _ = @import("civil/IsoWeekDate.zig");
    _ = @import("civil/DateTime.zig");
}
