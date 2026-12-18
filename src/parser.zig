const std = @import("std");
const Writer = std.Io.Writer;
const Allocator = std.mem.Allocator;

const AstStatement = @import("ast.zig").AstStatement;
const Context = @import("context.zig").Context;
const errors = @import("errors.zig");
const FunctionInfo = @import("ast.zig").FunctionInfo;
const logger = @import("logger.zig");
const Node = @import("node.zig").Node;
const ParamDef = @import("ast.zig").ParamDef;
const simplify_mod = @import("simplify.zig");
const tokenizer = @import("tokenizer.zig");
const TokenUtil = tokenizer.TokenUtil;

pub fn parse(allocator: Allocator, context: *Context, writer: *Writer) ![]AstStatement {
    var lines: std.ArrayList(AstStatement) = .empty;

    while (context.tokens.has_next()) {
        const statement_or_null = try parse_statement(allocator, context, writer);
        if (statement_or_null) |statement| {
            try lines.append(allocator, statement);
        }
    }

    return lines.items;
}

pub fn parse_statement(allocator: Allocator, context: *Context, writer: *Writer) !?AstStatement {
    if (try looks_like_function(context)) {
        const func_info = try parse_fn(allocator, context, writer);
        try context.function_registry.functions.put(func_info.name, func_info);
        return null;
    } else {
        const node = try parse_expr(allocator, context, writer);
        return .{ .Expr = node };
    }
}

fn parse_fn(allocator: Allocator, context: *Context, writer: *Writer) !FunctionInfo {
    const name_token = try context.tokens.take();
    try context.tokens.expect_token(.LParen);

    var param_list: std.ArrayList(ParamDef) = .empty;

    var current = try context.tokens.take();
    while (current.tok_type != .RParen) {
        try param_list.append(allocator, .{ .name = context.token_to_str(current) });

        const next = try context.tokens.take();
        if (next.tok_type == .RParen) {
            break;
        }

        current = try context.tokens.take();
    }

    _ = try context.tokens.take();

    const func_node = try parse_expr(allocator, context, writer);
    const func_name = context.token_to_str(name_token);

    const info: FunctionInfo = .{
        .name = func_name,
        .params = param_list.items,
        .expr = func_node,
    };
    return info;
}

pub fn parse_expr(
    allocator: Allocator,
    context: *Context,
    writer: *Writer,
) errors.ParserError!*Node {
    const expr = try parse_expr_impl(allocator, context, writer);
    return rotate_precedence(expr);
}

pub fn parse_expr_impl(
    allocator: Allocator,
    context: *Context,
    writer: *Writer,
) errors.ParserError!*Node {
    const token = try context.tokens.take();
    const expr = switch (token.tok_type) {
        .LParen => a: {
            const temp_expr = try parse_expr(allocator, context, writer);
            try context.tokens.expect_token(.RParen);
            break :a temp_expr;
        },
        .Number => |num| try context.node_allocator.new_node(.{ .Number = num }),
        .RParen, .Operator => {
            try context.logger.log_error(errors.ParserError.UnexpectedToken, writer);
            return errors.ParserError.UnexpectedToken;
        },
        .Identifier => |chars| a: {
            const next = try context.tokens.peak();
            if (next.tok_type == .LParen) {
                context.tokens.return_token();
                break :a try parse_func_call(allocator, context, writer);
            }

            break :a try context.node_allocator.new_node(.{ .Identifier = chars });
        },
        .NewLine => unreachable,
        .Eq => return errors.ParserError.UnexpectedEqInExpr,
        .Prime => return errors.ParserError.UnexpectedPrimeInExpr,
        .Comma => return errors.ParserError.UnexpectedCommaInExpr,
    };

    const op_tok = context.tokens.take() catch {
        return expr;
    };

    if (op_tok.tok_type != .Operator) {
        context.tokens.return_token();
        return expr;
    }

    const right = try parse_expr(allocator, context, writer);

    const node = try context.node_allocator.new_node(.{
        .Expr = .{
            .op = op_tok.tok_type.Operator,
            .left = expr,
            .right = right,
        },
    });

    return node;
}

fn parse_func_call(allocator: Allocator, context: *Context, writer: *Writer) !*Node {
    var params: std.ArrayList(*Node) = .empty;

    const name_tok = try context.tokens.take();
    try context.tokens.expect_token(.LParen);
    while ((try context.tokens.peak()).tok_type != .RParen) {
        const param = try parse_expr(allocator, context, writer);
        try params.append(allocator, param);
    }

    return try context.node_allocator.new_node(.{
        .FuncCall = .{
            .name = context.token_to_str(name_tok),
            .params = params.items,
        },
    });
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

fn looks_like_function(context: *Context) !bool {
    const pos = context.tokens.pos;
    defer context.tokens.reset_to(pos);

    const first = try context.tokens.take();
    const second = try context.tokens.take();

    if (first.tok_type != .Identifier or second.tok_type != .LParen) {
        return false;
    }

    var current = try context.tokens.take();
    while (current.tok_type != .RParen) {
        if (current.tok_type != .Identifier) {
            return false;
        }

        const next = try context.tokens.take();
        if (next.tok_type == .RParen) {
            break;
        }

        if (next.tok_type != .Comma) {
            return false;
        }

        current = try context.tokens.take();
    }

    const maybe_eq = try context.tokens.take();
    if (maybe_eq.tok_type == .Eq) {
        return true;
    }

    return false;
}
