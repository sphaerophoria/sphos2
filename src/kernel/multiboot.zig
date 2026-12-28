const MB_HEADER_MAGIC = 0x1BADB002;
const MB_FLAG_ALIGN = 1 << 0;
const MB_FLAG_MEMINFO = 1 << 1;
const FLAGS = MB_FLAG_ALIGN | MB_FLAG_MEMINFO;

/// https://www.gnu.org/software/grub/manual/multiboot/multiboot.html#Header-layout
pub const Header = extern struct {
    magic: u32 = MB_HEADER_MAGIC,
    flags: u32 = FLAGS,
    checksum: u32,
    padding: u32 = 0,

    pub fn init() Header {
        return .{
            .checksum = ~@as(u32, (MB_HEADER_MAGIC + FLAGS)) + 1,
        };
    }
};

/// A physical address range, end exclusive.
pub const Extent = struct {
    start: u32,
    end: u32,
};

pub const MBI = extern struct {
    base: u32,

    /// Size in bytes of the fixed portion of the info struct (through
    /// color_info at offset 110-115), not counting anything it points to.
    pub const struct_size: u32 = 116;

    fn flags(self: MBI) u32 {
        const ptr: *u32 = @ptrFromInt(self.base);
        return ptr.*;
    }

    fn hasFlag(self: MBI, bit: u5) bool {
        return self.flags() & (@as(u32, 1) << bit) != 0;
    }

    fn memLower(self: MBI) u32 {
        const ptr: *u32 = @ptrFromInt(self.base + 4);
        return ptr.*;
    }

    fn memUpper(self: MBI) u32 {
        const ptr: *u32 = @ptrFromInt(self.base + 8);
        return ptr.*;
    }

    fn mmap(self: MBI) struct { len: u32, addr: u32 } {
        const len: *u32 = @ptrFromInt(self.base + 44);
        const addr: *u32 = @ptrFromInt(self.base + 48);
        return .{ .len = len.*, .addr = addr.* };
    }

    pub const Mods = struct { count: u32, addr: u32 };

    pub fn mods(self: MBI) Mods {
        if (!self.hasFlag(3)) return .{ .count = 0, .addr = 0 };

        const count: *u32 = @ptrFromInt(self.base + 20);
        const addr: *u32 = @ptrFromInt(self.base + 24);
        return .{
            .addr = addr.* + page_table.physToVirtOffset(),
            .count = count.*,
        };
    }

    //        +-------------------+
    //0       | flags             |    (required)
    //        +-------------------+
    //4       | mem_lower         |    (present if flags[0] is set)
    //8       | mem_upper         |    (present if flags[0] is set)
    //        +-------------------+
    //12      | boot_device       |    (present if flags[1] is set)
    //        +-------------------+
    //16      | cmdline           |    (present if flags[2] is set)
    //        +-------------------+
    //20      | mods_count        |    (present if flags[3] is set)
    //24      | mods_addr         |    (present if flags[3] is set)
    //        +-------------------+
    //28 - 40 | syms              |    (present if flags[4] or
    //        |                   |                flags[5] is set)
    //        +-------------------+
    //44      | mmap_length       |    (present if flags[6] is set)
    //48      | mmap_addr         |    (present if flags[6] is set)
    //        +-------------------+
    //52      | drives_length     |    (present if flags[7] is set)
    //56      | drives_addr       |    (present if flags[7] is set)
    //        +-------------------+
    //60      | config_table      |    (present if flags[8] is set)
    //        +-------------------+
    //64      | boot_loader_name  |    (present if flags[9] is set)
    //        +-------------------+
    //68      | apm_table         |    (present if flags[10] is set)
    //        +-------------------+
    //72      | vbe_control_info  |    (present if flags[11] is set)
    //76      | vbe_mode_info     |
    //80      | vbe_mode          |
    //82      | vbe_interface_seg |
    //84      | vbe_interface_off |
    //86      | vbe_interface_len |
    //        +-------------------+
    //88      | framebuffer_addr  |    (present if flags[12] is set)
    //96      | framebuffer_pitch |
    //100     | framebuffer_width |
    //104     | framebuffer_height|
    //108     | framebuffer_bpp   |
    //109     | framebuffer_type  |
    //110-115 | color_info        |
    //        +-------------------+
};

pub const ModInfo = extern struct {
    mod_start: u32,
    mod_end: u32,
    string: u32,
    reserved: u32,

    pub fn data(self: ModInfo) []u8 {
        const len = self.mod_end - self.mod_start;
        const ptr: [*]u8 = @ptrFromInt(self.mod_start + page_table.physToVirtOffset());
        return ptr[0..len];
    }
};

pub const MmapEntry = extern struct {
    size: u32,
    addr: u64,
    len: u64,
    type: u32,

    pub const AVAILABLE = 1;
};

pub const MmapIter = struct {
    base: u32,
    len: u32,
    off: u32 = 0,

    pub fn next(self: *MmapIter) ?MmapEntry {
        if (self.off >= self.len) return null;
        const entry: *MmapEntry = @ptrFromInt(self.base + self.off);
        self.off += entry.size + 4;
        return entry.*;
    }
};

pub fn mmapIter(mbi: MBI) ?MmapIter {
    if (!mbi.hasFlag(6)) return null;
    const mmap = mbi.mmap();
    return .{ .base = mmap.addr + page_table.physToVirtOffset(), .len = mmap.len };
}

pub fn memExtentFromMmap(mbi: MBI) ?Extent {
    if (!mbi.hasFlag(6)) return null;

    const mmap = mbi.mmap();
    var start: u64 = std.math.maxInt(u64);
    var end: u64 = 0;
    var found = false;

    var off: u32 = 0;
    while (off < mmap.len) {
        const entry: *MmapEntry = @ptrFromInt(mmap.addr + page_table.physToVirtOffset() + off);
        if (entry.type == MmapEntry.AVAILABLE) {
            start = @min(start, entry.addr);
            end = @max(end, entry.addr + entry.len);
            found = true;
        }
        off += entry.size + 4;
    }

    if (!found) return null;

    return .{
        .start = @intCast(@min(start, std.math.maxInt(u32))),
        .end = @intCast(@min(end, std.math.maxInt(u32))),
    };
}

pub fn memExtentFromBasicMeminfo(mbi: MBI) ?Extent {
    if (!mbi.hasFlag(0)) return null;

    const one_mb = 0x100000;
    return .{
        .start = one_mb,
        .end = one_mb + mbi.memUpper() * 1024,
    };
}

pub fn memExtent(mbi: MBI) !Extent {
    if (memExtentFromMmap(mbi)) |extent| return extent;
    if (memExtentFromBasicMeminfo(mbi)) |extent| return extent;

    return error.OutOfMemory;
}

const std = @import("std");
const page_table = @import("page_table.zig");
