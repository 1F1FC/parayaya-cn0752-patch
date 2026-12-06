const std = @import("std");

pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const local_dispatch = b.option(bool, "cn0752-local", "Enable experimental CN0.75.2 local dispatch routing") orelse false;
    const cn0752 = (b.option(bool, "cn0752-diagnostic", "Build the fingerprint-checked CN0.75.2 observation module") orelse false) or local_dispatch;
    const artifact_name = b.option([]const u8, "artifact-name", "Name of the paired launcher and DLL") orelse
        if (local_dispatch) "parayaya-cn0752-local" else if (cn0752) "parayaya-cn0752-observe" else "parayaya";
    const target = b.standardTargetOptions(.{ .default_target = .{ .os_tag = .windows } });

    const launcher = b.addExecutable(.{
        .name = artifact_name,
        .root_module = b.createModule(.{
            .root_source_file = b.path("injector.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const launcher_options = b.addOptions();
    launcher_options.addOption([]const u8, "dll_name", b.fmt("{s}.dll", .{artifact_name}));
    launcher.root_module.addOptions("build_options", launcher_options);

    const dll = b.addLibrary(.{
        .name = artifact_name,
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path(if (cn0752) "src/cn0752_diagnostic.zig" else "src/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zigzag", .module = b.dependency("zigzag", .{}).module("zigzag") }},
        }),
    });
    const dll_options = b.addOptions();
    dll_options.addOption(bool, "local_dispatch", local_dispatch);
    dll.root_module.addOptions("build_options", dll_options);

    const assets = &.{ "server_public_key.xml", "sdk_public_key.xml" };

    inline for (assets) |asset| {
        dll.root_module.addAnonymousImport(asset, .{ .root_source_file = b.path("assets/" ++ asset) });
    }

    b.installArtifact(launcher);
    b.installArtifact(dll);
}
