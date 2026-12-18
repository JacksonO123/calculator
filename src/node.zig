const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

const Context = @import("context.zig").Context;
const derive_mod = @import("derive.zig");
const errors = @import("errors.zig");
const simplify_mod = @import("simplify.zig");
const tokenizer = @import("tokenizer.zig");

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
    Identifier,
    FuncCall,
};

pub const Node = union(NodeType) {
    const Self = @This();

    Expr: NodeExpr,
    Number: i64,
    Identifier: []const u8,
    FuncCall: struct {
        name: []const u8,
        params: []*Node,
    },

    pub fn write(self: Self, writer: *Writer) !void {
        switch (self) {
            .Expr => |expr| try expr.write(writer),
            .Number => |num| try writer.print("{d}", .{num}),
            .Identifier => |chars| try writer.print("{s}", .{chars}),
            .FuncCall => |call| {
                try writer.writeAll(call.name);
                try writer.writeByte('(');
                for (call.params, 0..) |param, index| {
                    try param.write(writer);
                    if (index < call.params.len - 1) {
                        try writer.writeAll(", ");
                    }
                }
                try writer.writeByte(')');
            },
        }
    }

    pub fn simplify(
        self: *Self,
        allocator: Allocator,
        context: *Context,
    ) (Allocator.Error || errors.ParserError)!*Self {
        switch (self.*) {
            .Number, .Identifier => return try context.cloneTree(self),
            .Expr => |*expr| {
                const res_node = switch (expr.op) {
                    .Add => try simplify_mod.simplify_add(allocator, context, expr),
                    .Mult => try simplify_mod.simplify_mult(allocator, context, expr),
                    .Sub => try simplify_mod.simplify_sub(allocator, context, expr),
                    .Div => try simplify_mod.simplify_div(allocator, context, expr),
                    .Pow => try simplify_mod.simplify_pow(allocator, context, expr),
                };

                return res_node;
            },
        }
    }

    pub fn derive(
        self: *Self,
        allocator: Allocator,
        context: *Context,
    ) (Allocator.Error || errors.ParserError)!*Node {
        switch (self.*) {
            .Number => return try context.node_allocator.new_node(.{ .Number = 0 }),
            .Identifier => return try context.node_allocator.new_node(.{ .Number = 1 }),
            .Expr => |*expr| {
                const res_node = switch (expr.op) {
                    .Add => try derive_mod.derive_add(allocator, context, expr),
                    .Mult => try derive_mod.derive_mult(allocator, context, expr),
                    .Sub => try derive_mod.derive_sub(allocator, context, expr),
                    .Div => try derive_mod.derive_div(allocator, context, expr),
                    .Pow => try derive_mod.derive_exp(allocator, context, expr),
                };

                return res_node;
            },
        }
    }
};
