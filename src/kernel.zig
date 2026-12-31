const std = @import("std");
const sphtud = @import("sphtud");
const page_table = @import("kernel/page_table.zig");
const multiboot = @import("kernel/multiboot.zig");
const phys_alloc = @import("kernel/phys_alloc.zig");
const serial = @import("kernel/serial.zig");
const idt = @import("kernel/idt.zig");
const print = serial.print;
const MBI = multiboot.MBI;
const ModInfo = multiboot.ModInfo;
const processes = @import("kernel/processes.zig");
const gdt = @import("kernel/gdt.zig");

const PDE = page_table.PageDirectoryEntry;

export var mb_header: multiboot.Header align(4) linksection(".multiboot") = .init();


const Tss = extern struct {
    link: u32 = 0,
    esp0: u32 = 0,
    ss0: u32 = 0,
    esp1: u32 = 0,
    ss1: u32 = 0,
    esp2: u32 = 0,
    ss2: u32 = 0,
    cr3: u32 = 0,
    eip: u32 = 0,
    eflags: u32 = 0,
    eax: u32 = 0,
    ecx: u32 = 0,
    edx: u32 = 0,
    ebx: u32 = 0,
    esp: u32 = 0,
    ebp: u32 = 0,
    esi: u32 = 0,
    edi: u32 = 0,
    es: u32 = 0,
    cs: u32 = 0,
    ss: u32 = 0,
    ds: u32 = 0,
    fs: u32 = 0,
    gs: u32 = 0,
    ldt: u32 = 0,
    trap: u16 = 0,
    iomap_base: u16 = 0,
};

const Selector = struct {
    const kernel_code = 0x08;
    const kernel_data = 0x10;
    const tss = 0x18;
    const user_code = 0x20 | 3;
    const user_data = 0x28 | 3;
};

fn loadTss(stack_top: u32) void {
    kernel.tss.esp0 = stack_top;
    kernel.tss.ss0 = Selector.kernel_data;

    asm volatile ("ltr %[sel]"
        :
        : [sel] "r" (@as(u16, Selector.tss)),
    );
}

fn loadGdt(table: []gdt.Entry) void {
    const gdtr: packed struct(u64) {
        size: u16,
        ptr: u32,
        pad: u16,
    } = .{
        .ptr = @intFromPtr(table.ptr),
        .size = @intCast(table.len * @sizeOf(gdt.Entry) - 1),
        .pad = 0x00,
    };

    asm volatile (
    // I dont' know how to just get the address straight in. Pass as
    // register and indirect. Ggs
        \\lgdt (%[gdtr])
        \\ljmp  $0x08, $.reload_CS
        \\.reload_CS:
        \\mov   $0x10, %ax
        \\mov   %ax, %ds
        \\mov   %ax, %es
        \\mov   %ax, %fs
        \\mov   %ax, %gs
        \\mov   %ax, %ss
        :
        : [gdtr] "r" (&gdtr),
        : .{ .memory = true, .ax = true });
}

extern var _kernel_start_phys: u8;
extern var _kernel_end_virt: u8;
extern var stack_top_virt: u8;
extern fn rebaseStack() callconv(.c) void;

const LoadedModule = struct {
    entry: u32,
    end: u32,
};
// Bootstrap module rules
//   * Will be loaded at 0x1000
//   * Will be executed at 0x2000
//   * Must never return
fn loadModule(p: *processes.Process, mod: *multiboot.ModInfo) !LoadedModule {
    const src = mod.data();

    const dest_base = 0x1000;
    const range = processes.VirtualRegion.init(dest_base, dest_base + src.len);
    try p.mapRange(range, .{ .write = true, .user = true });

    const dest: [*]u8 = @ptrFromInt(dest_base);
    @memcpy(dest[0..src.len], src);

    return .{ .entry = dest_base + 0x1000, .end = range.end };
}

fn mapUserStack(p: *processes.Process, lowest_allowed: u32) !u32 {
    const stack_size = 8 * 1024 * 1024;
    const stack_top = page_table.physToVirtOffset();
    const stack_end =  stack_top - stack_size;
    if (stack_end < lowest_allowed) return error.OutOfMemory;
    try p.mapRange(.init(stack_end, stack_top), .{ .write = true, .user = true});

    // Leave some 0s so a stray return segfaults
    return stack_top - 4;
}

fn dropToRing3(entry_point: u32, user_esp: u32) void {
    asm volatile (
        \\mov %[user_data], %ax
        \\mov %ax, %ds
        \\mov %ax, %es
        \\mov %ax, %fs
        \\mov %ax, %gs
        \\push %[user_data]
        \\push %[user_esp]
        \\push $0x202
        \\push %[user_code]
        \\push %[entry]
        \\iret
        :
        : [user_data] "i" (Selector.user_data),
          [user_esp] "r" (user_esp),
          [user_code] "i" (Selector.user_code),
          [entry] "r" (entry_point),
        : .{ .ax = true, .memory = true });
}

//fn enablePaging(addr: u32) linksection(".early_text") void {
//    asm volatile (
//        \\mov %cr4, %ecx
//        \\or $0x00000010, %ecx
//        \\mov %ecx, %cr4
//        \\mov %[val], %cr3
//        \\movl %cr0, %ecx
//        \\orl $0x80010000, %ecx
//        \\movl %ecx, %cr0
//        :
//        : [val] "r" (addr),
//        : .{ .ecx = true });
//}

//pub export fn early_kmain(multiboot_magic: u32, multiboot_ptr: u32) linksection(".early_text") callconv(.c) noreturn {
//    const phys_to_virt = page_table.physToVirtOffset();
//    // Initial memory space will eventually turn into the bootstrap process a.k.a. PID 0
//    const alternate_ptr: [*]PDE = @ptrFromInt(@as(u32, @intFromPtr(&processes.process_table.processes_buf.items[0].page_directory.entries)) - phys_to_virt);
//
//    // Big pages, rw, kernel only, higher half of all ram
//    for (alternate_ptr[0..1024], 0..) |*entry, i| {
//        entry.* = .{
//            .large = .{
//                .rsvd = 0,
//                .avl = 0,
//                .p = 1,
//                .rw = 1,
//                .us = 0,
//                .pwt = 0,
//                .pcd = 0,
//                .a = 0,
//                .d = 0,
//                .ps = 1,
//                .g = 0,
//                .pat = 0,
//                // FIXME: Surely this should leverage phys_to_virt in some way
//                .addr_low = @intCast(i % 512),
//                .addr_high = 0,
//            },
//        };
//    }
//
//    enablePaging(@intFromPtr(alternate_ptr));
//    rebaseStack();
//
//    kmain(multiboot_magic, multiboot_ptr);
//}


fn prepareMemory(multiboot_info: MBI, pd: *page_table.PageDirectory) !MBI.Mods {
    const phys_to_virt = page_table.physToVirtOffset();
    pd.setupRecursive();

    const ram = try multiboot.memExtent(multiboot_info);
    std.debug.assert(ram.end <= phys_to_virt);

    const bump_extent = phys_alloc.init(ram);

    blk: {
        var it = multiboot.mmapIter(multiboot_info) orelse break :blk;
        while (it.next()) |entry| {
            if (entry.type != multiboot.MmapEntry.AVAILABLE) continue;
            const start = std.math.clamp(entry.addr, @as(u64, ram.start), @as(u64, ram.end));
            const end = std.math.clamp(entry.addr + entry.len, @as(u64, ram.start), @as(u64, ram.end));
            if (end > start) {
                phys_alloc.markAvailable(.{ .start = @intCast(start), .end = @intCast(end) });
            }
        }
    }

    var required_buf: [16]multiboot.Extent = undefined;
    var required: sphtud.util.RuntimeBoundedArray(multiboot.Extent) = .fromBuf(&required_buf);

    required.append(.{
        .start = @intFromPtr(&_kernel_start_phys),
        .end = @intFromPtr(&_kernel_end_virt) - phys_to_virt,
    }) catch unreachable;
    required.append(try bump_extent) catch unreachable;
    required.append(.{
        .start = multiboot_info.base - phys_to_virt,
        .end = multiboot_info.base - phys_to_virt + MBI.struct_size,
    }) catch unreachable;

    const mods = multiboot_info.mods();
    if (mods.count > 0) {
        required.append(.{
            .start = mods.addr - phys_to_virt,
            .end = mods.addr - phys_to_virt + mods.count * 16,
        }) catch unreachable;
    }

    for (0..mods.count) |i| {
        const mod: *ModInfo = @ptrFromInt(mods.addr + 16 * i);
        required.append(.{ .start = mod.mod_start, .end = mod.mod_end }) catch unreachable;
    }

    for (required.items) |extent| {
        phys_alloc.markRange(extent);
    }

    std.mem.sort(multiboot.Extent, required.items, {}, startsBefore);

    var cursor: u32 = 0;
    for (required.items) |extent| {
        if (extent.start > cursor) {
            pd.unmap4M(cursor + phys_to_virt, extent.start + phys_to_virt);
        }
        cursor = @max(cursor, extent.end);
    }

    if (cursor < ram.end) {
        pd.unmap4M(cursor + phys_to_virt, ram.end + phys_to_virt);
    }

    // No more physical memory mappings
    pd.unmap4M(0, ram.end);

    return mods;
}

fn startsBefore(_: void, a: multiboot.Extent, b: multiboot.Extent) bool {
    return a.start < b.start;
}

const Kernel = struct {
    gdt: [6]gdt.Entry = undefined,
    tss: Tss = .{},
};

var kernel: Kernel = undefined;

// 4 layers of lookup
//
// Code says access 0x12345
//
// Physical page allocator -- Always want 4k chunks
//
// [                   ] 512G * 512 === some big ass number
// [  x                ] 1G * 512 == 512G
// [x|x|x|x|x|x|x|x|x| ] 512M * 512 == 1G
// [ | | | | | | | | |x] 4k * 512 == 2M
// [x|x|x|x|x|x|x|x|x|x] 4k * 512 == 2M
// [x|x|x|x|x|x|x|x|x|x] 4k * 512 == 2M
// [x|x|x|x|x|x|x|x|x|x] 4k * 512 == 2M
// [x|x|x|x|x|x|x|x|x|x] 4k * 512 == 2M
// [x|x|x|x|x|x|x|x|x|x] 4k * 512 == 2M
// [x|x|x|x|x|x|x|x|x|x] 4k * 512 == 2M
// [x|x|x|x|x|x|x|x|x|x] 4k * 512 == 2M
// [x|x|x|x|x|x|x|x|x|x] 4k * 512 == 2M
// [x|x|x|x|x|x|x|x|x|x] 4k * 512 == 2M
// [x|x|x|x|x|x|x|x|x|x] 4k * 512 == 2M
// [x|x|x|x|x|x|x|x|x| ] 4k * 512 == 2M
//
// Map 1G at address 1G - 4096
// Map [0x1234, 0x5678]
//   - Find boundaries
//
//


// var pt = PageTable.init(); // One per process
//
// var mapper = pt.mapRange(range);
// errdefer mapper.releaseIntermediate();
//
// while (try mapper.next()) |action| switch (action) {
//   .feed_physical_page => |req| { // give me one 4k physical page
//      mapper.feed(phys_alloc.getPage());
//   },
// }
//

// We use noinline to make sure it don't get inlined by compiler
pub export fn kmain(multiboot_magic: u32, multiboot_ptr: u32) callconv(.c) noreturn {
    //NOTE: We thought we may be able to get away with loading this in asm, and this one we could. HOWEVER we may need to reprogram this later anyways, so maybe we just do it here too fuck it i dunno
    //kernel.gdt = .{
    //    .init(.{ .base = 0, .limit = 0, .access = 0, .flags = 0 }),
    //    .init(.{ .base = 0, .limit = 0xfffff, .access = 0x9a, .flags = 0xc }),
    //    .init(.{ .base = 0, .limit = 0xfffff, .access = 0x92, .flags = 0xc }),
    //    .init(.{ .base = @intFromPtr(&kernel.tss), .limit = @sizeOf(Tss) - 1, .access = 0x89, .flags = 0x0 }),
    //    .init(.{ .base = 0, .limit = 0xfffff, .access = 0xfa, .flags = 0xc }),
    //    .init(.{ .base = 0, .limit = 0xfffff, .access = 0xf2, .flags = 0xc }),
    //};
    //loadGdt(&kernel.gdt);
    //loadTss(@intFromPtr(&stack_top_virt));
    //idt.init(Selector.kernel_code);
    //idt.enableInterrupts();
    //processes.process_table.initPinned();

    serial.init();

    const multiboot_info: [*]u32 = @ptrFromInt(multiboot_ptr);
    print("hello from 64 bit zig (0x{x}, 0x{x}):)\n", .{multiboot_magic, multiboot_ptr});
    print("flags 0b{b}\n", .{@as(u1, @truncate(multiboot_info[0] >> 9))});
    print("bl name {s}\n", .{@as([*]u8, @ptrFromInt(multiboot_ptr))[64..68]});

    //const multiboot_info: MBI = .{ .base = multiboot_ptr + page_table.physToVirtOffset() };

    //const p0 = processes.process_table.get(0);
    //const pd = &p0.page_directory;
    //const mods = prepareMemory(multiboot_info, pd) catch {
    //    halt();
    //};

    //if (mods.count != 1) {
    //    print("expected exactly 1 boot module, got {d}\n", .{mods.count});
    //    while (true) asm volatile ("hlt");
    //}

    //const mod: *ModInfo = @ptrFromInt(mods.addr);

    //const loaded = loadModule(p0, mod) catch halt();
    //const user_esp = mapUserStack(p0, loaded.end) catch halt();

    //print("dropping to userspace at {x}\n", .{loaded.entry});
    //dropToRing3(loaded.entry, user_esp);

    //// dropToRing3 never actually returns, but isn't typed noreturn.
    halt();
}

fn halt() noreturn {
    while (true) {
        asm volatile ("hlt");
    }
}

