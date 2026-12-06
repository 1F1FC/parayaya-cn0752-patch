//! Fixed, non-relative CN parser prologue; no general-purpose instruction decoding.
const std = @import("std");
const windows = std.os.windows;

pub const gacha_prefix = [_]u8{
    0x41, 0x57, 0x41, 0x56, 0x41, 0x54, 0x56, 0x57, 0x53,
    0x48, 0x83, 0xEC, 0x58, 0x0F, 0x29, 0x74, 0x24, 0x40,
};

extern "kernel32" fn FlushInstructionCache(windows.HANDLE, ?*const anyopaque, usize) callconv(.winapi) windows.BOOL;

fn jump(bytes: []u8, address: usize) void {
    @memcpy(bytes[0..6], &[_]u8{ 0xFF, 0x25, 0, 0, 0, 0 });
    std.mem.writeInt(u64, bytes[6..14], address, .little);
}

pub fn install(target: usize, callback: usize, trampoline: []u8) !usize {
    const source: [*]u8 = @ptrFromInt(target);
    if (!std.mem.eql(u8, source[0..gacha_prefix.len], &gacha_prefix)) return error.UnsupportedParserPrologue;
    if (trampoline.len < gacha_prefix.len + 14) return error.TrampolineTooSmall;
    // Verified push/sub/movaps instructions have no relative operands.
    @memcpy(trampoline[0..gacha_prefix.len], &gacha_prefix);
    jump(trampoline[gacha_prefix.len..][0..14], target + gacha_prefix.len);
    var previous: windows.DWORD = 0;
    try windows.VirtualProtect(source, 14, windows.PAGE_EXECUTE_READWRITE, &previous);
    jump(source[0..14], callback);
    var ignored: windows.DWORD = 0;
    try windows.VirtualProtect(source, 14, previous, &ignored);
    _ = FlushInstructionCache(windows.GetCurrentProcess(), source, gacha_prefix.len);
    _ = FlushInstructionCache(windows.GetCurrentProcess(), trampoline.ptr, trampoline.len);
    return @intFromPtr(trampoline.ptr);
}

const TestCallback = struct {
    var original: *const fn () callconv(.c) u32 = undefined;
    fn callback() callconv(.c) u32 {
        return original() + 100;
    }
};

test "pinned SSE prologue preserves original execution and invokes callback" {
    const memory = try windows.VirtualAlloc(null, 4096, windows.MEM_COMMIT | windows.MEM_RESERVE, windows.PAGE_EXECUTE_READWRITE);
    defer windows.VirtualFree(memory, 0, windows.MEM_RELEASE);
    const bytes: [*]u8 = @ptrCast(memory);
    @memcpy(bytes[0..gacha_prefix.len], &gacha_prefix);
    const tail = [_]u8{
        0xB8, 7, 0, 0, 0, // mov eax,7
        0x0F, 0x28, 0x74, 0x24, 0x40, // restore xmm6
        0x48, 0x83, 0xC4, 0x58,
        0x5B, 0x5F, 0x5E, 0x41, 0x5C, 0x41, 0x5E, 0x41, 0x5F, 0xC3,
    };
    @memcpy(bytes[gacha_prefix.len..][0..tail.len], &tail);
    const target: *const fn () callconv(.c) u32 = @ptrCast(memory);
    try std.testing.expectEqual(@as(u32, 7), target());
    const delegate = try install(@intFromPtr(memory), @intFromPtr(&TestCallback.callback), bytes[128..172]);
    TestCallback.original = @ptrFromInt(delegate);
    try std.testing.expectEqual(@as(u32, 7), TestCallback.original());
    try std.testing.expectEqual(@as(u32, 107), target());
}
