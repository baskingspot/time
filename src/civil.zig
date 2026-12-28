//! Civil dates and times in the proleptic Gregorian calendar.

const calendar = @import("civil/calendar.zig");

/// Number of days in `month` of `year`, or 0 for an invalid month.
pub const daysInMonth = calendar.daysInMonth;
/// Whether `year` is a leap year in the proleptic Gregorian calendar.
pub const isLeapYear = calendar.isLeapYear;
pub const Date = @import("civil/Date.zig");
pub const DateTime = @import("civil/DateTime.zig");
pub const IsoWeekDate = @import("civil/IsoWeekDate.zig");
pub const Time = @import("civil/Time.zig");
pub const Weekday = @import("civil/weekday.zig").Weekday;
