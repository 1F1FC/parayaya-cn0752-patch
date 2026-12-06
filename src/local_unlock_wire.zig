//! Local extension on successful profile/sync packets from the loopback gateway.
const std = @import("std");

fn readVarint(bytes: []const u8, position: *usize) ?u64 {
    var value: u64 = 0;
    var shift: u7 = 0;
    while (position.* < bytes.len and shift < 70) : (shift += 7) {
        const byte = bytes[position.*];
        position.* += 1;
        if (shift == 63 and byte > 1) return null;
        value |= @as(u64, byte & 127) << @intCast(shift);
        if (byte < 128) return value;
    }
    return null;
}

pub fn state(frame: []const u8) ?bool {
    if (frame.len < 16 or !std.mem.eql(u8, frame[0..4], &.{ 0x75, 0xcc, 0xb4, 0xfb })) return null;
    const cmd = std.mem.readInt(u16, frame[4..6], .big);
    if (cmd != 88 and cmd != 465) return null;
    const head_length = std.mem.readInt(u16, frame[6..8], .big);
    const body_length = std.mem.readInt(u32, frame[8..12], .big);
    if (body_length > 4 * 1024 * 1024) return null;
    const start = 12 + @as(usize, head_length);
    const end = start + @as(usize, body_length);
    if (end + 4 > frame.len or !std.mem.eql(u8, frame[end..][0..4], &.{ 0x4b, 0xbd, 0x7f, 0xd7 })) return null;
    const body = frame[start..end];
    var position: usize = 0;
    var unlocked: ?bool = if (cmd == 88) false else null;
    while (position < body.len) {
        const tag = readVarint(body, &position) orelse return null;
        if (tag >> 3 == 0) return null;
        switch (tag & 7) {
            0 => {
                const value = readVarint(body, &position) orelse return null;
                if (tag >> 3 == 65000) unlocked = value == 1337;
            },
            1, 5 => position += if (tag & 7 == 1) @as(usize, 8) else 4,
            2 => {
                const length = readVarint(body, &position) orelse return null;
                if (length > body.len - position) return null;
                position += @intCast(length);
            },
            else => return null,
        }
        if (position > body.len) return null;
    }
    return unlocked;
}

test "persisted profile and command sync markers, coalesced frames and malformed data" {
    // cmd465: unknown marker 65000=1337, followed by teleport 898=2.
    const sync = [_]u8{ 0x75, 0xcc, 0xb4, 0xfb, 1, 0xd1, 0, 0, 0, 0, 0, 8, 0xc0, 0xde, 0x1f, 0xb9, 0x0a, 0x90, 0x38, 2, 0x4b, 0xbd, 0x7f, 0xd7 };
    try std.testing.expectEqual(@as(?bool, true), state(&sync));
    for (0..sync.len) |n| try std.testing.expectEqual(@as(?bool, null), state(sync[0..n]));
    var wrong_uid = sync;
    wrong_uid[15] = 0xba;
    try std.testing.expectEqual(@as(?bool, false), state(&wrong_uid));
    var bad_tail = sync;
    bad_tail[23] = 0;
    try std.testing.expectEqual(@as(?bool, null), state(&bad_tail));
    const profile = [_]u8{ 0x75, 0xcc, 0xb4, 0xfb, 0, 88, 0, 0, 0, 0, 0, 0, 0x4b, 0xbd, 0x7f, 0xd7 };
    try std.testing.expectEqual(@as(?bool, false), state(&profile));
    const combined = sync ++ profile;
    try std.testing.expectEqual(@as(?bool, true), state(&combined));
}
