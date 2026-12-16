const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

const errors = @import("errors.zig");
const tokenizer = @import("tokenizer.zig");
const simplify_mod = @import("simplify.zig");

pub const NodeExpr = struct {
    const Self = @This();

    left: *Node,
    right: *Node,
    op: tokenizer.OperatorType,

    pub fn write(self: Self, writer: *Writer) std.Io.Writer.Error!void {
        try writer.writeAll("(");
        try self.left.write(writer);
        try writer.writeAll(" ");
        try self.op.write(writer);
        try writer.writeAll(" ");
        try self.right.write(writer);
        try writer.writeAll(")");
    }
};

const NodeType = enum {
    Expr,
    Number,
    Variable,
};

pub const Node = union(NodeType) {
    const Self = @This();

    Expr: NodeExpr,
    Number: i64,
    Variable: []const u8,

    pub fn allocate(allocator: Allocator, data: Self) !*Self {
        const ptr = try allocator.create(Self);
        ptr.* = data;
        return ptr;
    }

    pub fn write(self: Self, writer: *Writer) !void {
        switch (self) {
            .Expr => |expr| try expr.write(writer),
            .Number => |num| try writer.print("{d}", .{num}),
            .Variable => |chars| try writer.print("{s}", .{chars}),
        }
    }

    pub fn simplify(self: *Self, allocator: Allocator) (Allocator.Error || errors.ParserError)!*Self {
        switch (self.*) {
            .Number, .Variable => return self,
            .Expr => |*expr| {
                const res_node = switch (expr.op) {
                    .Add => try simplify_mod.simplify_add(allocator, expr),
                    .Mult => try simplify_mod.simplify_mult(allocator, expr),
                    .Sub => try simplify_mod.simplify_sub(allocator, expr),
                    .Div => try simplify_mod.simplify_div(allocator, expr),
                };

                return res_node;
            },
        }
    }
};
