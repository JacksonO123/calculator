const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    link_llvm(b, exe_mod, target);

    const name = if (optimize == .Debug) "calc-debug" else "calc";

    const exe = b.addExecutable(.{
        .name = name,
        .root_module = exe_mod,
    });

    b.installArtifact(exe);

    const tests = b.addTest(.{ .root_module = exe_mod });
    const test_step = b.step("test", "Run calculator tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);

    const run_step = b.step("run", "run debug build");
    const run_artifact = b.addRunArtifact(exe);
    run_step.dependOn(&run_artifact.step);
    run_artifact.step.dependOn(b.getInstallStep());
    if (b.args) |args| {
        run_artifact.addArgs(args);
    }
}

fn link_llvm(b: *std.Build, module: *std.Build.Module, target: std.Build.ResolvedTarget) void {
    const config = b.option([]const u8, "llvm-config", "Path to llvm-config") orelse "llvm-config";

    if (!target.query.isNativeTriple()) {
        std.process.fatal("LLVM requires a native build. Remove -Dtarget.", .{});
    }

    const version = llvm_config(b, config, &.{"--version"});
    if (!std.mem.startsWith(u8, version, "18.")) {
        std.process.fatal("expected LLVM 18, found '{s}'. Set -Dllvm-config to the LLVM 18 executable.", .{version});
    }

    const targets = llvm_config(b, config, &.{"--targets-built"});
    require_backend(target.result.cpu.arch, targets);

    const include_dir = llvm_config(b, config, &.{"--includedir"});
    const lib_dir = llvm_config(b, config, &.{"--libdir"});

    _ = require_file(b, include_dir, "llvm-c/LLJIT.h");
    module.addIncludePath(.{ .cwd_relative = include_dir });
    module.addRPath(.{ .cwd_relative = lib_dir });
    module.link_libc = true;

    // Use the exact files from llvm-config, even when several versions are installed.
    const components = .{ "core", "orcjit", "native", "passes" };
    const libraries = llvm_config(b, config, &(.{ "--link-shared", "--libnames" } ++ components));
    if (libraries.len == 0) {
        std.process.fatal("no shared LLVM library reported by {s}", .{config});
    }

    var files = std.mem.tokenizeAny(u8, libraries, " \t\r\n");
    while (files.next()) |file| {
        const path = require_file(b, lib_dir, file);
        module.addObjectFile(.{ .cwd_relative = path });
    }

    const system_libs = llvm_config(b, config, &(.{ "--link-shared", "--system-libs" } ++ components));
    var flags = std.mem.tokenizeAny(u8, system_libs, " \t\r\n");
    while (flags.next()) |flag| {
        if (!std.mem.startsWith(u8, flag, "-l") or flag.len == 2) {
            std.process.fatal("unsupported system library flag '{s}' from llvm-config", .{flag});
        }
        module.linkSystemLibrary(flag[2..], .{ .use_pkg_config = .no });
    }
}

fn require_backend(arch: std.Target.Cpu.Arch, targets: []const u8) void {
    const backend = switch (arch) {
        .aarch64 => "AArch64",
        .x86_64 => "X86",
        else => std.process.fatal("unsupported native LLVM CPU: {t}", .{arch}),
    };

    var names = std.mem.tokenizeAny(u8, targets, " \t");
    while (names.next()) |name| {
        if (std.mem.eql(u8, name, backend)) return;
    }

    std.process.fatal("select an LLVM 18 installation with the {s} backend", .{backend});
}

fn require_file(b: *std.Build, directory: []const u8, file: []const u8) []const u8 {
    const path = b.pathJoin(&.{ directory, file });
    std.Io.Dir.cwd().access(b.graph.io, path, .{}) catch |err| {
        std.process.fatal(
            "cannot access '{s}' ({t}). Check -Dllvm-config and the LLVM 18 installation.",
            .{ path, err },
        );
    };
    return path;
}

fn llvm_config(b: *std.Build, config: []const u8, comptime args: []const []const u8) []const u8 {
    var argv: [args.len + 1][]const u8 = undefined;
    argv[0] = config;
    @memcpy(argv[1..], args);

    var exit_code: u8 = undefined;
    const output = b.runAllowFail(&argv, &exit_code, .inherit) catch |err| {
        std.process.fatal(
            "cannot run {s} {s} ({t}). Set -Dllvm-config to a working LLVM 18 executable.",
            .{ config, args[0], err },
        );
    };
    return std.mem.trim(u8, output, " \t\r\n");
}
