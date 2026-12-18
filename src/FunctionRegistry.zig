const std = @import("std");
const Allocator = std.mem.Allocator;

const Node = @import("node.zig").Node;
const ParamDef = @import("ast.zig").ParamDef;
const FunctionInfo = @import("ast.zig").FunctionInfo;

const Self = @This();

functions: std.StringHashMap(FunctionInfo),

pub fn init(allocator: Allocator) Self {
    return .{
        .functions = std.StringHashMap(FunctionInfo).init(allocator),
    };
}

pub fn deinit(self: *Self) void {
    self.functions.deinit();
}
