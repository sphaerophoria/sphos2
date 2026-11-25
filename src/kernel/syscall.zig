const serial = @import("serial.zig");

const Number = enum(u32) {
    write = 0,
};

pub export fn isr() callconv(.naked) void {
    asm volatile (
        \\push %ecx
        \\push %ebx
        \\push %eax
        \\call dispatch
        \\add $12, %esp
        \\iret
    );
}

export fn dispatch(num: u32, arg0: u32, arg1: u32) callconv(.c) u32 {
    switch (num) {
        @intFromEnum(Number.write) => {
            const ptr: [*]const u8 = @ptrFromInt(arg0);
            serial.writeAll(ptr[0..arg1]);
            return arg1;
        },
        else => return error_return,
    }
}

const error_return: u32 = @bitCast(@as(i32, -1));
