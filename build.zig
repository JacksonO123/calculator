const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const enable_llvm = b.option(bool, "llvm", "Enable native LLVM 18 support") orelse false;
    const llvm_config = b.option([]const u8, "llvm-config", "Path to llvm-config") orelse "llvm-config";
    const llvm = if (enable_llvm) Llvm.discover(b, target, llvm_config) else null;

    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (llvm) |installation| installation.link(b, exe_mod);

    const name = if (optimize == .Debug) "calc-debug" else "calc";

    const exe = b.addExecutable(.{
        .name = name,
        .root_module = exe_mod,
    });

    b.installArtifact(exe);

    const tests = b.addTest(.{ .root_module = exe_mod });
    const test_step = b.step("test", "Run calculator tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);

    if (llvm) |installation| {
        const llvm_mod = b.createModule(.{
            .root_source_file = b.path("src/numeric/llvm_c.zig"),
            .target = target,
            .optimize = optimize,
        });
        installation.link(b, llvm_mod);

        const llvm_tests = b.addTest(.{ .root_module = llvm_mod });
        test_step.dependOn(&b.addRunArtifact(llvm_tests).step);
    }

    const run_step = b.step("run", "run debug build");
    const run_artifact = b.addRunArtifact(exe);
    run_step.dependOn(&run_artifact.step);
    run_artifact.step.dependOn(b.getInstallStep());
    if (b.args) |args| {
        run_artifact.addArgs(args);
    }
}

const Llvm = struct {
    include_dir: []const u8,
    lib_dir: []const u8,
    libraries: []const u8,
    system_libs: []const u8,

    fn discover(b: *std.Build, target: std.Build.ResolvedTarget, config: []const u8) Llvm {
        if (!target.query.isNativeTriple()) {
            std.process.fatal("LLVM evaluation requires a native build. Remove -Dtarget.", .{});
        }

        const version = llvmConfig(b, config, &.{"--version"});
        if (!std.mem.startsWith(u8, version, "18.")) {
            std.process.fatal("expected LLVM 18, found '{s}'. Set -Dllvm-config to the LLVM 18 executable.", .{version});
        }

        const targets = llvmConfig(b, config, &.{"--targets-built"});
        const backend = switch (target.result.cpu.arch) {
            .aarch64 => "AArch64",
            .x86_64 => "X86",
            else => std.process.fatal("unsupported native LLVM CPU: {t}", .{target.result.cpu.arch}),
        };

        var names = std.mem.tokenizeAny(u8, targets, " \t");
        while (names.next()) |name| {
            if (std.mem.eql(u8, name, backend)) break;
        } else {
            std.process.fatal("select an LLVM 18 installation with the {s} backend", .{backend});
        }

        const components = .{ "core", "orcjit", "native", "passes" };
        const libraries = llvmConfig(b, config, &(.{ "--link-shared", "--libnames" } ++ components));
        if (libraries.len == 0) {
            std.process.fatal("no shared LLVM library reported by {s}", .{config});
        }

        const include_dir = llvmConfig(b, config, &.{"--includedir"});
        const lib_dir = llvmConfig(b, config, &.{"--libdir"});

        requireFile(b, include_dir, "llvm-c/LLJIT.h");
        var files = std.mem.tokenizeAny(u8, libraries, " \t");
        while (files.next()) |file| requireFile(b, lib_dir, file);

        return .{
            .include_dir = include_dir,
            .lib_dir = lib_dir,
            .libraries = libraries,
            .system_libs = llvmConfig(b, config, &(.{ "--link-shared", "--system-libs" } ++ components)),
        };
    }

    fn link(self: Llvm, b: *std.Build, module: *std.Build.Module) void {
        module.link_libc = true;
        module.addIncludePath(.{ .cwd_relative = self.include_dir });
        module.addRPath(.{ .cwd_relative = self.lib_dir });

        // Use the exact files from llvm-config, even when several versions are installed.
        var files = std.mem.tokenizeAny(u8, self.libraries, " \t");
        while (files.next()) |file| {
            module.addObjectFile(.{ .cwd_relative = b.pathJoin(&.{ self.lib_dir, file }) });
        }

        var flags = std.mem.tokenizeAny(u8, self.system_libs, " \t\r\n");
        while (flags.next()) |flag| {
            if (!std.mem.startsWith(u8, flag, "-l") or flag.len == 2) {
                std.process.fatal("unsupported system library flag '{s}' from llvm-config", .{flag});
            }
            module.linkSystemLibrary(flag[2..], .{ .use_pkg_config = .no });
        }
    }
};

fn requireFile(b: *std.Build, directory: []const u8, file: []const u8) void {
    const path = b.pathJoin(&.{ directory, file });
    std.Io.Dir.cwd().access(b.graph.io, path, .{}) catch |err| {
        std.process.fatal(
            "cannot access '{s}' ({t}). Check -Dllvm-config and the LLVM 18 installation.",
            .{ path, err },
        );
    };
}

fn llvmConfig(b: *std.Build, config: []const u8, comptime args: []const []const u8) []const u8 {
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
