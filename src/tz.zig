//! Time zones: TZif and POSIX rules, offset lookup, and gap/fold resolution.

pub const AmbiguousOffset = @import("tz/ambiguous.zig").AmbiguousOffset;
pub const AmbiguousTimestamp = @import("tz/ambiguous.zig").AmbiguousTimestamp;
pub const Disambiguation = @import("tz/ambiguous.zig").Disambiguation;
pub const Database = @import("tz/Database.zig");
pub const TimeZone = @import("tz/TimeZone.zig");
pub const Dst = TimeZone.Dst;
pub const OffsetInfo = TimeZone.OffsetInfo;
