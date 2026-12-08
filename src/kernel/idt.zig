const io = @import("../io.zig");
const serial = @import("serial.zig");
const syscall = @import("syscall.zig");

const GateType = enum(u4) {
    task_32 = 0x5,
    interrupt_16 = 0x6,
    trap_16 = 0x7,
    interrupt_32 = 0xe,
    trap_32 = 0xf,
    // Not-present entries (p == 0) leave this field's bits meaningless, so
    // this can't be exhaustive.
    _,
};

const IdtEntry = packed struct(u64) {
    offset_low: u16,
    selector: u16,
    reserved: u8 = 0,
    gate_type: GateType,
    zero: u1 = 0,
    dpl: u2,
    p: u1,
    offset_high: u16,
};

var idt: [256]IdtEntry = @splat(@bitCast(@as(u64, 0)));

fn makeEntry(offset: u32, selector: u16, dpl: u2) IdtEntry {
    return .{
        .offset_low = @truncate(offset),
        .offset_high = @truncate(offset >> 16),
        .selector = selector,
        .gate_type = .interrupt_32,
        .dpl = dpl,
        .p = 1,
    };
}

pub export fn page_fault_isr() callconv(.naked) void {
    asm volatile (
        \\call page_fault
    );
}

pub export fn page_fault() callconv(.c) void {
    serial.print("page fault time\n", .{});
    while (true) {
        asm volatile ("hlt" );
    }

}

pub fn init(kernel_code_selector: u16) void {
    // Syscall interrupt only for now
    idt[0x80] = makeEntry(@intFromPtr(&syscall.isr), kernel_code_selector, 3);
    idt[0x0e] = makeEntry(@intFromPtr(&page_fault_isr), kernel_code_selector, 3);

    const idtr: packed struct(u64) {
        size: u16,
        ptr: u32,
        pad: u16 = 0,
    } = .{
        .ptr = @intFromPtr(&idt),
        .size = @sizeOf(@TypeOf(idt)) - 1,
    };

    asm volatile ("lidt (%[idtr])"
        :
        : [idtr] "r" (&idtr),
        : .{ .memory = true });
}

fn maskPic() void {
    io.outb(0x21, 0xff);
    io.outb(0xa1, 0xff);
}

pub fn enableInterrupts() void {
    maskPic(); // Guaranteed triple fault until we handle these :)
    asm volatile ("sti");
}
