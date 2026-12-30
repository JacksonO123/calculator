const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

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
