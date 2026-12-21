const std = @import("std");
const Allocator = std.mem.Allocator;

const Context = @import("context.zig").Context;
const Node = @import("node.zig").Node;
const NodeUnion = @import("node.zig").NodeUnion;
const Operator = @import("tokenizer.zig").OperatorType;

const Self = @This();

const DEFAULT_CAPACITY = 2048;

allocator: Allocator,
pool: std.heap.MemoryPool(Node),

pub fn init(allocator: Allocator) !Self {
    return .{
        .allocator = allocator,
        .pool = try std.heap.MemoryPool(Node).initCapacity(allocator, DEFAULT_CAPACITY),
    };
}

pub fn deinit(self: *Self, allocator: Allocator) void {
    self.pool.deinit(allocator);
}

pub fn new_node(self: *Self, node: Node) !*Node {
    const ptr = try self.pool.create(self.allocator);
    ptr.* = node;
    return ptr;
}

pub fn free_node(self: *Self, ptr: *Node) void {
    self.pool.destroy(ptr);
}

pub fn new_variant(self: *Self, variant: NodeUnion) !*Node {
    return self.new_node(.from(variant));
}

pub fn natural_log(self: *Self, argument: *Node) !*Node {
    const args = try self.allocator.alloc(*Node, 1);
    args[0] = argument;
    return self.new_variant(.{
        .FuncCall = .{
            .target = .{ .intrinsic = .ln },
            .params = args,
        },
    });
}

pub fn number(self: *Self, num: i64) !*Node {
    return self.new_variant(.{ .Number = num });
}

pub fn op_expr(self: *Self, op: Operator, left: *Node, right: *Node) !*Node {
    return self.new_variant(.{
        .Expr = .{
            .op = op,
            .left = left,
            .right = right,
        },
    });
}
