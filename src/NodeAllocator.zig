const std = @import("std");
const Allocator = std.mem.Allocator;

const Node = @import("node.zig").Node;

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
