const std = @import("std");

pub const c = @cImport({
    @cInclude("llvm/Config/llvm-config.h");
    @cInclude("llvm-c/Core.h");
    @cInclude("llvm-c/LLJIT.h");
});

test "the linked LLVM library matches the selected headers" {
    var major: c_uint = undefined;
    var minor: c_uint = undefined;
    var patch: c_uint = undefined;
    c.LLVMGetVersion(&major, &minor, &patch);

    try std.testing.expectEqual(18, major);
    try std.testing.expectEqual(@as(c_uint, c.LLVM_VERSION_MAJOR), major);
    try std.testing.expectEqual(@as(c_uint, c.LLVM_VERSION_MINOR), minor);
    try std.testing.expectEqual(@as(c_uint, c.LLVM_VERSION_PATCH), patch);
}
