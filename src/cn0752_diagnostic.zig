//! Fingerprint-bound observation and optional CN0.75.2 local dispatch module.
const std = @import("std");
const zz = @import("zigzag");
const windows = std.os.windows;
const sha256 = std.crypto.hash.sha2.Sha256;
const local_dispatch = @import("build_options").local_dispatch;

pub const panic = std.debug.FullPanic(logPanic);

fn logPanic(message: []const u8, address: ?usize) noreturn {
    // GUI processes do not reliably expose stderr. Preserve the actual fault
    // in the already owned diagnostic file before stopping a failed patch.
    if (log_file) |file| {
        var buffer: [1024]u8 = undefined;
        const line = std.fmt.bufPrint(&buffer, "PATCH_PANIC {s} return_address={x}\n", .{ message, address orelse 0 }) catch "PATCH_PANIC\n";
        file.writeAll(line) catch {};
    }
    windows.kernel32.ExitProcess(3);
}

const assembly_sha256 = "679006a9e576bb18d333de3d7fa651d8c03eb1ec357e4830010806b7fffcfe24";
const metadata_sha256 = "e07d61887ecf75ff8ad069ae9c66b222b160ab228711d60a9c0064ea3bb23d8f";
const url_rva = 0x2D98090;
const rsa_rva = 0x35E2530;
var log_file: ?std.fs.File = null;
var log_mutex: std.Thread.Mutex = .{};
var assembly_base: usize = 0;
var feature_policy: @import("local_features.zig").Policy = .{};
var feature_unlock_noted = std.atomic.Value(bool).init(false);

// This is a local account setting, read from the launcher working directory.
// The ordinary observer and official-account sessions never enable it.
fn loadFeatureSettings() void {
    if (!local_dispatch) return;
    const bytes = std.fs.cwd().readFileAlloc(std.heap.page_allocator, "parayaya-cn0752-player.json", 4096) catch return;
    defer std.heap.page_allocator.free(bytes);
    const parsed = std.json.parseFromSlice(struct {
        uid: u32,
        unlock_all_features: bool = false,
    }, std.heap.page_allocator, bytes, .{ .ignore_unknown_fields = true }) catch return;
    defer parsed.deinit();
    feature_policy.enabled = parsed.value.uid == 1337 and parsed.value.unlock_all_features;
}

const FeatureConfigHook = struct {
    var original: *const fn (usize, usize, usize) callconv(.c) void = undefined;

    pub fn callback(reader: usize, output: usize, method: usize) callconv(.c) void {
        original(reader, output, method);
        if (!feature_policy.enabled or output == 0) return;
        const config = @as(*const usize, @ptrFromInt(output)).*;
        if (config == 0 or classType(@as(*const usize, @ptrFromInt(config)).*) != 1164) return;
        // TypeDef 1164 is the ESC menu table entry. +0x10 holds its unlock
        // condition; +0x34 is the named menu enum (including Friend). Keep
        // the actual config intact: condition evaluation is account-scoped.
        feature_policy.remember(@as(*const usize, @ptrFromInt(config + 0x10)).*);
        note("LOCAL_FEATURE_CONFIG menu_id={d}", .{@as(*const u32, @ptrFromInt(config + 0x34)).*});
    }
};

// Register only the unlock conditions owned by the activity and gacha tables.
// Configuration discovery is offline; normal launchers do not export buffers.
fn CatalogConditionHook(comptime type_index: u32, comptime offset: usize, comptime name: []const u8) type {
    return struct {
        var original: *const fn (usize, usize, usize) callconv(.c) void = undefined;

        pub fn callback(reader: usize, output: usize, method: usize) callconv(.c) void {
            original(reader, output, method);
            if (!feature_policy.enabled or output == 0) return;
            const config = @as(*const usize, @ptrFromInt(output)).*;
            if (config == 0 or classType(@as(*const usize, @ptrFromInt(config)).*) != type_index) return;
            feature_policy.remember(@as(*const usize, @ptrFromInt(config + offset)).*);
            note("LOCAL_CATALOG_CONDITION table={s}", .{name});
        }
    };
}

const FeatureConditionHook = struct {
    var original: *const fn (usize, usize, usize, usize) callconv(.c) bool = undefined;

    pub fn callback(condition: usize, context: usize, failure: usize, method: usize) callconv(.c) bool {
        if (feature_policy.allows(condition)) {
            if (!feature_unlock_noted.swap(true, .monotonic)) note("LOCAL_FEATURES registered unlock conditions are active", .{});
            return true;
        }
        return original(condition, context, failure, method);
    }
};

const FeatureConditionValueHook = struct {
    var original: *const fn (usize, usize, usize) callconv(.c) bool = undefined;

    pub fn callback(condition: usize, context: usize, method: usize) callconv(.c) bool {
        if (feature_policy.allows(condition)) {
            if (!feature_unlock_noted.swap(true, .monotonic)) note("LOCAL_FEATURES registered unlock conditions are active", .{});
            return true;
        }
        return original(condition, context, method);
    }
};

const GachaFeatureHook = struct {
    var original: *const fn (usize, i32, bool, usize) callconv(.c) bool = undefined;

    pub fn callback(system: usize, feature: i32, show_tip: bool, method: usize) callconv(.c) bool {
        // AA72447D0A71C1A2.Gacha (48) gates the actual 1715 request;
        // opening its ESC menu does not pass this independent feature check.
        if (feature_policy.allowsFeature(feature)) return true;
        return original(system, feature, show_tip, method);
    }
};

fn newString(value: []const u8) usize {
    const create: *const fn ([*]const u8, i32) callconv(.c) usize = @ptrFromInt(assembly_base + 0xB6190);
    return create(value.ptr, @intCast(value.len));
}

fn localUrl(target: usize) ?usize {
    const value = managedString(target) orelse return null;
    var utf8: [8192]u8 = undefined;
    const length = std.unicode.utf16LeToUtf8(&utf8, value) catch return null;
    const url = utf8[0..length];
    const hosts = [_][]const u8{
        "https://prod-global-cn-dispatch01-outer.bhyyjl.com",
        "https://prod-global-cn-dispatch02-outer.bhyyjl.com",
        "https://prod-cb301-cn-dispatch01-outer.bhyyjl.com",
        "https://prod-cb301-cn-dispatch02-outer.bhyyjl.com",
        "https://prod-cb302-cn-dispatch01-outer.bhyyjl.com",
        "https://prod-cb302-cn-dispatch02-outer.bhyyjl.com",
        "https://prod-cb303-cn-dispatch01-outer.bhyyjl.com",
        "https://prod-cb303-cn-dispatch02-outer.bhyyjl.com",
        "https://prod-cb304-cn-dispatch01-outer.bhyyjl.com",
        "https://prod-cb304-cn-dispatch02-outer.bhyyjl.com",
    };
    for (hosts) |host| {
        if (!std.mem.startsWith(u8, url, host)) continue;
        const path = url[host.len..];
        if (!std.mem.startsWith(u8, path, "/query_dispatch") and !std.mem.startsWith(u8, path, "/query_gateserver")) continue;
        var buffer: [8192]u8 = undefined;
        const replacement = std.fmt.bufPrint(&buffer, "http://127.0.0.1:10100{s}", .{path}) catch return null;
        note("LOCAL_DISPATCH {s}", .{path[0 .. std.mem.indexOfAny(u8, path, "?#") orelse path.len]});
        return newString(replacement);
    }
    return null;
}

fn note(comptime format: []const u8, args: anytype) void {
    var buffer: [4096]u8 = undefined;
    const line = std.fmt.bufPrint(&buffer, format ++ "\n", args) catch return;
    log_mutex.lock();
    defer log_mutex.unlock();
    if (log_file) |file| file.writeAll(line) catch {};
    // The injected GUI process may have no valid standard-output handle when
    // launched by PowerShell with redirected output. Keep DLL diagnostics in
    // the owned log file; File.stdout() can panic before a write is attempted.
}

fn checkFile(path: []const u8, expected: []const u8) !void {
    const file = try std.fs.cwd().openFile(path, .{});
    defer file.close();
    var hash = sha256.init(.{});
    var buffer: [65536]u8 = undefined;
    while (true) {
        const count = try file.read(&buffer);
        if (count == 0) break;
        hash.update(buffer[0..count]);
    }
    var digest: [32]u8 = undefined;
    hash.final(&digest);
    const hex = std.fmt.bytesToHex(digest, .lower);
    if (!std.mem.eql(u8, &hex, expected)) return error.UnsupportedClientFingerprint;
}

fn managedString(address: usize) ?[]const u16 {
    if (address == 0) return null;
    const length = @as(*const u32, @ptrFromInt(address + 16)).*;
    if (length > 1024 * 1024) return null;
    const ptr: [*]const u16 = @ptrFromInt(address + 20);
    return ptr[0..length];
}

fn classType(klass: usize) i64 {
    if (klass == 0) return -1;
    const definition = @as(*const usize, @ptrFromInt(klass + 0x58)).*;
    const metadata = @as(*const usize, @ptrFromInt(assembly_base + 0x22ADC70)).*;
    const start = metadata + 0x1327098;
    if (definition < start or definition >= start + 30991 * 92 or (definition - start) % 92 != 0) return -1;
    return @intCast((definition - start) / 92);
}

fn packetType(packet: usize) i64 {
    const object = @as(*const usize, @ptrFromInt(packet + 0x10)).*;
    if (object == 0) return -1;
    return classType(@as(*const usize, @ptrFromInt(object)).*);
}

fn noteRegistry() void {
    const dictionary = @as(*const usize, @ptrFromInt(assembly_base + 0x262AF80)).*;
    if (dictionary == 0) return;
    const entries = @as(*const usize, @ptrFromInt(dictionary + 0x18)).*;
    const count = @as(*const u32, @ptrFromInt(dictionary + 0x20)).*;
    if (entries == 0 or count == 0 or count > 8192) return;
    const capacity = @as(*const usize, @ptrFromInt(entries + 0x18)).*;
    if (capacity < count or capacity > 16384) return;
    note("CMD_REGISTRY count={d}", .{count});
    for (0..count) |index| {
        const entry = entries + 0x20 + index * 24;
        const key = @as(*const u16, @ptrFromInt(entry + 8)).*;
        const klass = @as(*const usize, @ptrFromInt(entry + 16)).*;
        const type_index = classType(klass);
        if (type_index >= 0) note("CMD_TYPE cmd_id={d} type_index={d}", .{ key, type_index });
    }
}

const PacketHook = struct {
    var original: *const fn (usize, usize, bool, usize) callconv(.c) bool = undefined;
    var registry_noted = std.atomic.Value(bool).init(false);

    pub fn callback(packet: usize, writer: usize, flag: bool, method: usize) callconv(.c) bool {
        if (!registry_noted.swap(true, .monotonic)) noteRegistry();
        const cmd: [*]const u8 = @ptrFromInt(packet + 0x5A);
        const command = (@as(u16, cmd[0]) << 8) | cmd[1];
        if (command == 15) feature_policy.setAccount(0, false);
        const length = @as(*const u32, @ptrFromInt(packet + 0x24)).*;
        note("PACKET_OUT cmd_id={d} type_index={d} body_length={d}", .{ command, packetType(packet), length });
        return original(packet, writer, flag, method);
    }
};

const DecodeHook = struct {
    var original: *const fn (usize, usize, bool, usize) callconv(.c) i32 = undefined;

    pub fn callback(packet: usize, reader: usize, flag: bool, method: usize) callconv(.c) i32 {
        // This decoder receives the framed managed byte array, not the
        // protobuf config reader. Capture its current segment before decode
        // advances the cursor (verified in 0x5A2CAF0 and 0x5A2CCA3).
        var frame: ?[]const u8 = null;
        if (local_dispatch and reader != 0) {
            const array = @as(*const usize, @ptrFromInt(reader)).*;
            const start = @as(*const u32, @ptrFromInt(reader + 8)).*;
            const remaining = @as(*const u32, @ptrFromInt(reader + 12)).*;
            if (array != 0 and remaining <= 4 * 1024 * 1024) {
                const length = @as(*const usize, @ptrFromInt(array + 0x18)).*;
                if (start <= length and remaining <= length - start) {
                    const bytes: [*]const u8 = @ptrFromInt(array + 0x20);
                    frame = bytes[start..][0..remaining];
                }
            }
        }
        const result = original(packet, reader, flag, method);
        const cmd: [*]const u8 = @ptrFromInt(packet + 0x5A);
        const command = (@as(u16, cmd[0]) << 8) | cmd[1];
        if (command == 38 and result == 1) {
            const object = @as(*const usize, @ptrFromInt(packet + 0x10)).*;
            if (object != 0 and classType(@as(*const usize, @ptrFromInt(object)).*) == 11749) {
                const uid = @as(*const u32, @ptrFromInt(object + 0x2C)).*;
                const retcode = @as(*const i32, @ptrFromInt(object + 0x28)).*;
                feature_policy.setAccount(uid, retcode == 0);
                note("LOCAL_FEATURE_ACCOUNT uid={d} enabled={}", .{ uid, feature_policy.account_active.load(.acquire) });
            }
        }
        if (result == 1 and (command == 88 or command == 465)) {
            if (frame) |bytes| {
                if (@import("local_unlock_wire.zig").state(bytes)) |unlocked| {
                    feature_policy.syncUnlock(unlocked);
                    note("LOCAL_FEATURE_SYNC all_features={}", .{feature_policy.all_features.load(.acquire)});
                }
            }
        }
        note("PACKET_IN cmd_id={d} type_index={d} result={d}", .{ command, packetType(packet), result });
        return result;
    }
};

const RpcHook = struct {
    var original: *const fn (usize, usize) callconv(.c) void = undefined;

    pub fn callback(state: usize, method: usize) callconv(.c) void {
        const request = @as(*const usize, @ptrFromInt(state)).*;
        const request_type = if (request != 0) classType(@as(*const usize, @ptrFromInt(request)).*) else -1;
        const phase_before = @as(*const i32, @ptrFromInt(state + 0x4C)).*;
        original(state, method);
        const response_class = @as(*const usize, @ptrFromInt(state + 0x60)).*;
        const phase_after = @as(*const i32, @ptrFromInt(state + 0x4C)).*;
        note("RPC_STATE request_type={d} response_type={d} before={d} after={d}", .{ request_type, classType(response_class), phase_before, phase_after });
    }
};

const UrlHook = struct {
    var original: *const fn (usize, usize, usize) callconv(.c) usize = undefined;

    pub fn callback(target: usize, local: usize, method: usize) callconv(.c) usize {
        if (managedString(target)) |value| {
            // Credentials or SDK tokens may occur in the query; never log it.
            const end = std.mem.indexOfAny(u16, value, &.{ '?', '#' }) orelse value.len;
            var utf8: [2048]u8 = undefined;
            if (std.unicode.utf16LeToUtf8(&utf8, value[0..end])) |size| {
                note("URL {s}", .{utf8[0..size]});
            } else |_| {}
        }
        const routed = if (local_dispatch) localUrl(target) orelse target else target;
        return original(routed, local, method);
    }
};

const RsaHook = struct {
    var original: *const fn (usize, usize, usize) callconv(.c) void = undefined;

    pub fn callback(self: usize, xml: usize, method: usize) callconv(.c) void {
        if (managedString(xml)) |value| {
            // Observe a digest only; preserve the exact public key and call ABI.
            var digest: [32]u8 = undefined;
            sha256.hash(std.mem.sliceAsBytes(value), &digest, .{});
            const hex = std.fmt.bytesToHex(digest, .lower);
            note("RSA_XML utf16_length={d} sha256_utf16le={s}", .{ value.len, &hex });
            if (local_dispatch and std.mem.eql(u8, &hex, "3e08f890f0affc48d79ed5f4175d69d032367bb176943fbba0f17765484027c6")) {
                note("LOCAL_DISPATCH replacing the pinned dispatch verification public key", .{});
                original(self, newString(@embedFile("server_public_key.xml")), method);
                return;
            }
        }
        original(self, xml, method);
    }
};

fn attach() void {
    log_file = std.fs.cwd().createFile(if (local_dispatch) "parayaya-cn0752-local.log" else "parayaya-cn0752-observe.log", .{}) catch null;
    note("CN0.75.2 experimental module; local_dispatch={}; login adaptation is incomplete", .{local_dispatch});
    checkFile("GameAssembly.dll", assembly_sha256) catch |err| {
        note("STOP: GameAssembly verification failed: {s}", .{@errorName(err)});
        return;
    };
    note("FINGERPRINT assembly verified", .{});
    checkFile("NexusAnima_Data/il2cpp_data/Metadata/global-metadata.dat", metadata_sha256) catch |err| {
        note("STOP: metadata verification failed: {s}", .{@errorName(err)});
        return;
    };
    note("FINGERPRINT metadata verified", .{});
    const name = std.unicode.utf8ToUtf16LeStringLiteral("GameAssembly.dll");
    var base: usize = 0;
    for (0..600) |_| {
        if (windows.kernel32.GetModuleHandleW(name)) |handle| {
            base = @intFromPtr(handle);
            break;
        }
        std.Thread.sleep(100 * std.time.ns_per_ms);
    }
    if (base == 0) {
        note("STOP: GameAssembly did not load within 60 seconds", .{});
        return;
    }
    assembly_base = base;
    loadFeatureSettings();
    const url_signature = [_]u8{ 0x55, 0x41, 0x57, 0x41, 0x56, 0x41, 0x54, 0x56, 0x57, 0x53 };
    const rsa_signature = [_]u8{ 0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x56, 0x57, 0x55, 0x53 };
    const url_bytes: [*]const u8 = @ptrFromInt(base + url_rva);
    const rsa_bytes: [*]const u8 = @ptrFromInt(base + rsa_rva);
    if (!std.mem.eql(u8, url_bytes[0..url_signature.len], &url_signature) or
        !std.mem.eql(u8, rsa_bytes[0..rsa_signature.len], &rsa_signature))
    {
        note("STOP: runtime function signatures do not match", .{});
        return;
    }
    var allocator = zz.PageChunkAllocator.init() catch |err| {
        note("STOP: hook allocator failed: {s}", .{@errorName(err)});
        return;
    };
    note("INSTALL URL hook", .{});
    const url_hook = zz.Hook(@TypeOf(UrlHook.callback)).init(allocator.allocator(), @ptrFromInt(base + url_rva), UrlHook.callback) catch |err| {
        note("STOP: URL hook failed: {s}", .{@errorName(err)});
        return;
    };
    UrlHook.original = url_hook.delegate;
    note("INSTALL RSA hook", .{});
    const rsa_hook = zz.Hook(@TypeOf(RsaHook.callback)).init(allocator.allocator(), @ptrFromInt(base + rsa_rva), RsaHook.callback) catch |err| {
        note("RSA hook failed: {s}; URL observation remains active", .{@errorName(err)});
        return;
    };
    RsaHook.original = rsa_hook.delegate;
    if (local_dispatch) {
        if (feature_policy.enabled) {
            const catalog_hooks = .{
                .{ @as(usize, 0x3AADFE0), @as(u32, 4477), @as(usize, 0x18), "activity" },
                .{ @as(usize, 0x6D1B070), @as(u32, 1348), @as(usize, 0x10), "gacha" },
            };
            inline for (catalog_hooks) |entry| {
                const Hook = CatalogConditionHook(entry[1], entry[2], entry[3]);
                note("INSTALL catalog hook {s}", .{entry[3]});
                if (entry[1] == 1348) {
                    const trampoline = allocator.allocator().alloc(base + entry[0]) catch |err| {
                        note("Gacha trampoline allocation failed: {s}", .{@errorName(err)});
                        return;
                    };
                    const delegate = @import("pinned_prologue.zig").install(base + entry[0], @intFromPtr(&Hook.callback), trampoline) catch |err| {
                        note("Gacha pinned hook failed: {s}", .{@errorName(err)});
                        return;
                    };
                    Hook.original = @ptrFromInt(delegate);
                    continue;
                }
                const hook = zz.Hook(@TypeOf(Hook.callback)).init(allocator.allocator(), @ptrFromInt(base + entry[0]), Hook.callback) catch |err| {
                    note("Catalog condition hook failed: {s}", .{@errorName(err)});
                    return;
                };
                Hook.original = hook.delegate;
            }
            const feature_signatures = .{
                .{ @as(usize, 0x6CF4660), &[_]u8{ 0x41, 0x57, 0x41, 0x56, 0x56, 0x57, 0x53, 0x48, 0x83, 0xEC, 0x30 } },
                .{ @as(usize, 0x7501CC0), &[_]u8{ 0x41, 0x56, 0x56, 0x57, 0x53, 0x48, 0x83, 0xEC, 0x48 } },
                .{ @as(usize, 0x7DADA90), &[_]u8{ 0x41, 0x57, 0x41, 0x56, 0x56, 0x57, 0x53, 0x48, 0x83, 0xEC, 0x40 } },
            };
            inline for (feature_signatures) |signature| {
                const actual: [*]const u8 = @ptrFromInt(base + signature[0]);
                if (!std.mem.eql(u8, actual[0..signature[1].len], signature[1])) {
                    note("STOP: feature function signature does not match at RVA {x}", .{signature[0]});
                    return;
                }
            }
            const feature_config_hook = zz.Hook(@TypeOf(FeatureConfigHook.callback)).init(allocator.allocator(), @ptrFromInt(base + 0x6CF4660), FeatureConfigHook.callback) catch |err| {
                note("Feature config hook failed: {s}", .{@errorName(err)});
                return;
            };
            FeatureConfigHook.original = feature_config_hook.delegate;
            const feature_condition_hook = zz.Hook(@TypeOf(FeatureConditionHook.callback)).init(allocator.allocator(), @ptrFromInt(base + 0x7501CC0), FeatureConditionHook.callback) catch |err| {
                note("Feature condition hook failed: {s}", .{@errorName(err)});
                return;
            };
            FeatureConditionHook.original = feature_condition_hook.delegate;
            const feature_condition_value_hook = zz.Hook(@TypeOf(FeatureConditionValueHook.callback)).init(allocator.allocator(), @ptrFromInt(base + 0x7DADA90), FeatureConditionValueHook.callback) catch |err| {
                note("Feature condition value hook failed: {s}", .{@errorName(err)});
                return;
            };
            FeatureConditionValueHook.original = feature_condition_value_hook.delegate;
            const gacha_feature_signature = [_]u8{ 0x41, 0x56, 0x56, 0x57, 0x53, 0x48, 0x83, 0xEC, 0x48, 0x89, 0xD6, 0x48, 0x89, 0xCF };
            const actual_gacha_feature: [*]const u8 = @ptrFromInt(base + 0x61BD4B0);
            if (!std.mem.eql(u8, actual_gacha_feature[0..gacha_feature_signature.len], &gacha_feature_signature)) {
                note("STOP: Gacha feature gate signature mismatch", .{});
                return;
            }
            const gacha_feature_hook = zz.Hook(@TypeOf(GachaFeatureHook.callback)).init(allocator.allocator(), @ptrFromInt(base + 0x61BD4B0), GachaFeatureHook.callback) catch |err| {
                note("Gacha feature gate hook failed: {s}", .{@errorName(err)});
                return;
            };
            GachaFeatureHook.original = gacha_feature_hook.delegate;
            note("LOCAL_FEATURES ready for local UID 1337", .{});
        }
        const packet_hook = zz.Hook(@TypeOf(PacketHook.callback)).init(allocator.allocator(), @ptrFromInt(base + 0x5A2B9B0), PacketHook.callback) catch |err| {
            note("Packet observation hook failed: {s}", .{@errorName(err)});
            return;
        };
        PacketHook.original = packet_hook.delegate;
        const decode_hook = zz.Hook(@TypeOf(DecodeHook.callback)).init(allocator.allocator(), @ptrFromInt(base + 0x5A2C9D0), DecodeHook.callback) catch |err| {
            note("Packet decode observation failed: {s}", .{@errorName(err)});
            return;
        };
        DecodeHook.original = decode_hook.delegate;
        const rpc_hook = zz.Hook(@TypeOf(RpcHook.callback)).init(allocator.allocator(), @ptrFromInt(base + 0x7EAB580), RpcHook.callback) catch |err| {
            note("RPC observation failed: {s}", .{@errorName(err)});
            return;
        };
        RpcHook.original = rpc_hook.delegate;
    }
    note("READY: URL and RSA hooks installed; local_dispatch={}", .{local_dispatch});
}

pub export fn DllMain(_: windows.HINSTANCE, reason: windows.DWORD, _: windows.LPVOID) callconv(.winapi) windows.BOOL {
    if (reason == 1) {
        const thread = std.Thread.spawn(.{}, attach, .{}) catch return 1;
        thread.detach();
    }
    return 1;
}
