const BuddyAlloc = @import("../BuddyAlloc.zig");

pub var process_table: [1]Process = undefined;

pub const Process = struct {
    us_vm_alloc: BuddyAlloc.Buffers(2 * 1024 * 1024 * 1024, 4 * 1024),
};

