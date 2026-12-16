const std = @import("std");
const Writer = std.Io.Writer;
const Allocator = std.mem.Allocator;

const Context = @import("context.zig").Context;
const errors = @import("errors.zig");
const logger = @import("logger.zig");
const node_mod = @import("node.zig");
const simplify_mod = @import("simplify.zig");
const tokenizer = @import("tokenizer.zig");
const TokenUtil = tokenizer.TokenUtil;

pub fn parse(allocator: Allocator, context: *Context, writer: *Writer) !*node_mod.Node {
    const expr = try parse_impl(allocator, context, writer);
    return rotate_precedence(expr);
}

fn rotate_precedence(node: *node_mod.Node) *node_mod.Node {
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

pub fn parse_impl(allocator: Allocator, context: *Context, writer: *Writer) !*node_mod.Node {
    const token = try context.tokens.take();
    const expr = switch (token.tok_type) {
        .LParen => a: {
            const temp_expr = try parse_impl(allocator, context, writer);
            try context.tokens.expect_token(.RParen);
            break :a temp_expr;
        },
        .Number => |num| try node_mod.Node.allocate(allocator, .{ .Number = num }),
        .RParen, .Operator => return context.logger.log_error(errors.ParserError.UnexpectedToken, writer),
        .Variable => |chars| try node_mod.Node.allocate(allocator, .{ .Variable = chars }),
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

    const node = try node_mod.Node.allocate(allocator, .{
        .Expr = .{
            .op = opTok.tok_type.Operator,
            .left = expr,
            .right = right,
        },
    });

    return node;
}
