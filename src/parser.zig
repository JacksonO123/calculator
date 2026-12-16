const std = @import("std");
const Writer = std.Io.Writer;
const Allocator = std.mem.Allocator;

const Context = @import("context.zig").Context;
const errors = @import("errors.zig");
const logger = @import("logger.zig");
const simplify_mod = @import("simplify.zig");
const tokenizer = @import("tokenizer.zig");
const TokenUtil = tokenizer.TokenUtil;
const utils = @import("utils.zig");

pub const ExprNode = struct {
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

    Expr: ExprNode,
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

pub fn parse(allocator: Allocator, context: *Context, writer: *Writer) !*Node {
    const expr = try parse_impl(allocator, context, writer);
    return rotate_precedence(expr);
}

fn rotate_precedence(node: *Node) *Node {
    const expr = if (node.* == .Expr) node.Expr else return node;
    const right_node = if (expr.right.* == .Expr) expr.right else return node;
    const right_expr = right_node.Expr;

    if (@intFromEnum(expr.op) < @intFromEnum(right_expr.op) or
        (expr.op == .Sub and right_expr.op == .Sub))
    {
        const child_left = right_expr.left;
        node.Expr.right = child_left;
        right_node.Expr.left = rotate_precedence(node);
        return right_node;
    }

    return node;
}

pub fn parse_impl(allocator: Allocator, context: *Context, writer: *Writer) !*Node {
    const token = try context.tokens.take();
    const expr = switch (token.tok_type) {
        .LParen => a: {
            const temp_expr = try parse_impl(allocator, context, writer);
            try context.tokens.expectToken(.RParen);
            break :a temp_expr;
        },
        .Number => |num| try Node.allocate(allocator, .{ .Number = num }),
        .RParen, .Operator => return context.logger.logError(errors.ParserError.UnexpectedToken, writer),
        .Variable => |chars| try Node.allocate(allocator, .{ .Variable = chars }),
        .NewLine => unreachable,
    };

    const opTok = context.tokens.take() catch {
        return expr;
    };

    if (opTok.tok_type != .Operator) {
        context.tokens.return_token();
        return expr;
    }

    const right = try parse_impl(allocator, context, writer);

    const node = try Node.allocate(allocator, .{
        .Expr = .{
            .op = opTok.tok_type.Operator,
            .left = expr,
            .right = right,
        },
    });

    return node;
}
