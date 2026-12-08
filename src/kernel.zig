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
const BuddyAlloc = @import("BuddyAlloc.zig");

const PDE = page_table.PageDirectoryEntry;

export var mb_header: multiboot.Header align(4) linksection(".multiboot") = .init();

// Mapping virtual memory for userspace app
//  * Handling individual page allocation
// Drop to ring 3
// Enabled interrupts for syscalls

// https://wiki.osdev.org/Kernel_Multitasking
// Multiprocess plan
// * Create process table
// * Add syscall to map new memory
// * Create syscall to spawn process with virtual memory from current process
// * Switch to new PDE
//   * Reminder that page tables never get mapped into virtual memory except through recursive mappings
// * Copy current relevant mappings somewhere
//   * With enough mappings maybe we can stack overflow, what do we do then? On 64 bit we can surely find somewhere to put this shit
// * Clear all existing userspace mappings
// * Copy them back
// * Drop to ring3
//
// Process switching
// * Go back and back up relevant registers and flags to other process stack before switching
// * For backup if we mark the task switch fn as extern c, we only have to
//   backup registers that are meant to survive the given function call
//

const GdtEntry = packed struct(u64) {
    limit: u16,
    base: u24,
    access_byte: u8,
    limit2: u4,
    flags: u4,
    base2: u8,

    const Init = struct {
        limit: u20,
        base: u32,
        access: u8,
        flags: u4,
    };

    fn init(args: Init) GdtEntry {
        return .{
            .limit = @truncate(args.limit),
            .limit2 = @truncate(args.limit >> 16),
            .base = @truncate(args.base),
            .base2 = @truncate(args.base >> 24),
            .access_byte = args.access,
            .flags = args.flags,
        };
    }
};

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

fn loadGdt(table: []GdtEntry) void {
    const gdtr: packed struct(u64) {
        size: u16,
        ptr: u32,
        pad: u16,
    } = .{
        .ptr = @intFromPtr(table.ptr),
        .size = @intCast(table.len * @sizeOf(GdtEntry) - 1),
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

const UsermapAlloc = struct {
    cursor: u32,

    fn init() UsermapAlloc {
        return .{ .cursor = page_table.physToVirtOffset() };
    }

    fn allocPageAligned(self: *UsermapAlloc, size: u32, writable: bool) !u32 {
        const len = std.mem.alignForward(u32, size, phys_alloc.page_size);
        self.cursor -= len;
        try page_table.page_directory.mapRange(self.cursor, self.cursor + len, .{ .write = writable, .user = true });
        return self.cursor;
    }
};

// Bootstrap module rules
//   * Must be PIE
//   * Must have entry at 0x1000
//   * Must never return
fn loadModule(alloc: BuddyAlloc, mod: *multiboot.ModInfo) !u32 {
    const src = mod.data();

    print("Got module of size {d}\n",. {src.len});
    const dest_base = try alloc.alloc(@intCast(src.len));
    try page_table.page_directory.mapRange(dest_base, dest_base + src.len, .{ .write = true, .user = true });
    const dest: [*]u8 = @ptrFromInt(dest_base);
    @memcpy(dest[0..src.len], src);
    // address of test_exe in bootstrap.elf + offset of code segmeent in test_exe
    serial.print("in kernel {any}\n", .{src[0x427dc4..][0..10]});
    serial.print("in kernel {*} {any}\n", .{dest + 0x427dc4 + 0x38890, dest[0x427dc4 + 0x38890..][0..10]});


    return dest_base + 0x1000;
}

fn mapUserStack(alloc: BuddyAlloc) !u32 {
    const stack_size = 8 * 1024 * 1024;
    const stack_base = try alloc.alloc(stack_size);
    try page_table.page_directory.mapRange(stack_base, stack_base + stack_size, .{ .write = true, .user = true });
    const stack_top = stack_base + stack_size;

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

fn enablePaging(addr: u32) linksection(".early_text") void {
    asm volatile (
        \\mov %cr4, %ecx
        \\or $0x00000010, %ecx
        \\mov %ecx, %cr4
        \\mov %[val], %cr3
        \\movl %cr0, %ecx
        \\orl $0x80010000, %ecx
        \\movl %ecx, %cr0
        :
        : [val] "r" (addr),
        : .{ .ecx = true });
}

pub export fn early_kmain(multiboot_magic: u32, multiboot_ptr: u32) linksection(".early_text") callconv(.c) noreturn {
    const phys_to_virt = page_table.physToVirtOffset();
    const alternate_ptr: [*]PDE = @ptrFromInt(@as(u32, @intFromPtr(&page_table.page_directory.entries)) - phys_to_virt);

    // Big pages, rw, kernel only, higher half of all ram
    for (alternate_ptr[0..1024], 0..) |*entry, i| {
        entry.* = .{
            .large = .{
                .rsvd = 0,
                .avl = 0,
                .p = 1,
                .rw = 1,
                .us = 0,
                .pwt = 0,
                .pcd = 0,
                .a = 0,
                .d = 0,
                .ps = 1,
                .g = 0,
                .pat = 0,
                // FIXME: Surely this should leverage phys_to_virt in some way
                .addr_low = @intCast(i % 512),
                .addr_high = 0,
            },
        };
    }

    enablePaging(@intFromPtr(alternate_ptr));
    rebaseStack();

    kmain(multiboot_magic, multiboot_ptr);
}


fn prepareMemory(multiboot_info: MBI) !MBI.Mods {
    const phys_to_virt = page_table.physToVirtOffset();
    page_table.page_directory.setupRecursive();

    const ram = try multiboot.memExtent(multiboot_info);
    std.debug.assert(ram.end <= phys_to_virt);

    const bump_extent = phys_alloc.init(ram);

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
            page_table.page_directory.unmap4M(cursor + phys_to_virt, extent.start + phys_to_virt);
        }
        cursor = @max(cursor, extent.end);
    }

    if (cursor < ram.end) {
        page_table.page_directory.unmap4M(cursor + phys_to_virt, ram.end + phys_to_virt);
    }

    // No more physical memory mappings
    page_table.page_directory.unmap4M(0, ram.end);

    return mods;
}

fn startsBefore(_: void, a: multiboot.Extent, b: multiboot.Extent) bool {
    return a.start < b.start;
}

const Kernel = struct {
    gdt: [6]GdtEntry = undefined,
    tss: Tss = .{},
};

var kernel: Kernel = undefined;

// We use noinline to make sure it don't get inlined by compiler
noinline fn kmain(multiboot_magic: u32, multiboot_ptr: u32) callconv(.c) noreturn {
    //0x0000    Null Descriptor              Base = 0           Limit = 0           Access = 0x00    Flags = 0x0
    //0x0008    Kernel Mode Code Segment     Base = 0           Limit = 0xFFFFF     Access = 0x9A    Flags = 0xC
    //0x0010    Kernel Mode Data Segment     Base = 0           Limit = 0xFFFFF     Access = 0x92    Flags = 0xC
    //0x0018    Task State Segment           Base = &tss        Limit = sizeof(Tss)-1  Access = 0x89 Flags = 0x0
    //0x0020    User Mode Code Segment       Base = 0           Limit = 0xFFFFF     Access = 0xFA    Flags = 0xC
    //0x0028    User Mode Data Segment       Base = 0           Limit = 0xFFFFF     Access = 0xF2    Flags = 0xC
    kernel.gdt = .{
        .init(.{ .base = 0, .limit = 0, .access = 0, .flags = 0 }),
        .init(.{ .base = 0, .limit = 0xfffff, .access = 0x9a, .flags = 0xc }),
        .init(.{ .base = 0, .limit = 0xfffff, .access = 0x92, .flags = 0xc }),
        .init(.{ .base = @intFromPtr(&kernel.tss), .limit = @sizeOf(Tss) - 1, .access = 0x89, .flags = 0x0 }),
        .init(.{ .base = 0, .limit = 0xfffff, .access = 0xfa, .flags = 0xc }),
        .init(.{ .base = 0, .limit = 0xfffff, .access = 0xf2, .flags = 0xc }),
    };
    loadGdt(&kernel.gdt);
    loadTss(@intFromPtr(&stack_top_virt));
    idt.init(Selector.kernel_code);
    idt.enableInterrupts();

    serial.init();

    // Hack probably should do something smarter than this :)
    processes.process_table[0].us_vm_alloc.initPinned();

    print("multiboot magic {x}\n", .{multiboot_magic});

    const multiboot_info: MBI = .{ .base = multiboot_ptr + page_table.physToVirtOffset() };
    const mods = prepareMemory(multiboot_info) catch {
        halt();
    };

    if (mods.count != 1) {
        print("expected exactly 1 boot module, got {d}\n", .{mods.count});
        while (true) asm volatile ("hlt");
    }

    const mod: *ModInfo = @ptrFromInt(mods.addr);
    const entry_point = loadModule(processes.process_table[0].us_vm_alloc.asAlloc(), mod) catch halt();

    const user_esp = mapUserStack(processes.process_table[0].us_vm_alloc.asAlloc()) catch halt();
    print("dropping to userspace at {x} {x}\n", .{entry_point, user_esp});
    dropToRing3(entry_point, user_esp);

    // dropToRing3 never actually returns, but isn't typed noreturn.
    halt();
}

fn halt() noreturn {
    while (true) {
        asm volatile ("hlt");
    }
}

