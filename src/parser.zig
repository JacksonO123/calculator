const std = @import("std");
const Writer = std.Io.Writer;
const Allocator = std.mem.Allocator;

const AstStatement = @import("ast.zig").AstStatement;
const BaseCondition = @import("ast.zig").BaseCondition;
const Context = @import("context.zig").Context;
const Derivative = @import("node.zig").Derivative;
const errors = @import("errors.zig");
const FunctionInfo = @import("ast.zig").FunctionInfo;
const Intrinsic = @import("intrinsics.zig").Intrinsic;
const logger = @import("logger.zig");
const Node = @import("node.zig").Node;
const ParamDef = @import("ast.zig").ParamDef;
const simplify_mod = @import("simplify.zig");
const tokenizer = @import("tokenizer.zig");
const TokenUtil = tokenizer.TokenUtil;

pub fn parse(
    allocator: Allocator,
    context: *Context,
    writer: *Writer,
) ![]AstStatement {
    var lines: std.ArrayList(AstStatement) = .empty;

    while (context.tokens.has_next()) {
        const statement_or_null = try parse_statement(allocator, context, writer);

        if (context.tokens.pos.index < context.tokens.tokens.len and
            (try context.tokens.peak_fixed()).tok_type != .NewLine)
        {
            return error.UnexpectedToken;
        }

        if (statement_or_null) |statement| {
            try lines.append(allocator, statement);
        }
    }

    return lines.items;
}

pub fn parse_statement(
    allocator: Allocator,
    context: *Context,
    writer: *Writer,
) !?AstStatement {
    if (looks_like_function(context.tokens.*)) {
        const func_info = try parse_fn_def(allocator, context, writer);
        if (Intrinsic.lookup(func_info.name) != null) {
            return error.ReservedIntrinsicName;
        }

        if (context.function_registry.functions.contains(func_info.name)) return error.DuplicateFunction;
        try context.function_registry.functions.put(func_info.name, func_info);

        return null;
    } else {
        const node = try parse_expr(allocator, context, writer);
        return .{ .Expr = node };
    }
}

fn parse_fn_def(
    allocator: Allocator,
    context: *Context,
    writer: *Writer,
) !FunctionInfo {
    const name_token = try context.tokens.take();
    try context.tokens.expect_token(.LParen);

    var param_list: std.ArrayList(ParamDef) = .empty;

    const tokens = context.tokens;
    while ((try tokens.peak()).tok_type != .RParen) {
        if (param_list.items.len != 0) {
            try tokens.expect_token(.Comma);
        }

        const name = (try tokens.take()).tok_type;
        if (name != .Identifier) return error.ExpectedIdentifierForParamName;

        for (param_list.items) |param| {
            if (std.mem.eql(u8, param.name, name.Identifier)) {
                return error.DuplicateParameter;
            }
        }
        try param_list.append(allocator, .{ .name = name.Identifier });
    }
    try tokens.expect_token(.RParen);

    const base_conditions = try parse_base_conditions(allocator, context, writer);
    try tokens.expect_token(.Eq);
    const func_node = try parse_expr(allocator, context, writer);
    const func_name = context.token_to_str(name_token);

    const info: FunctionInfo = .{
        .name = func_name,
        .params = param_list.items,
        .expr = func_node,
        .base_conditions = base_conditions,
    };
    return info;
}

fn parse_base_conditions(
    allocator: Allocator,
    context: *Context,
    writer: *Writer,
) ![]BaseCondition {
    const tokens = context.tokens;
    if ((try tokens.peak()).tok_type != .LBrace) {
        return &.{};
    }
    try tokens.expect_token(.LBrace);

    var conditions: std.ArrayList(BaseCondition) = .empty;
    try conditions.append(allocator, try parse_base_condition(allocator, context, writer));

    while ((try tokens.peak()).tok_type == .Comma) {
        try tokens.expect_token(.Comma);
        try conditions.append(allocator, try parse_base_condition(allocator, context, writer));
    }

    try tokens.expect_token(.RBrace);
    return conditions.items;
}

fn parse_base_condition(
    allocator: Allocator,
    context: *Context,
    writer: *Writer,
) !BaseCondition {
    const tokens = context.tokens;
    var matches: std.ArrayList(BaseCondition.Match) = .empty;
    try matches.append(allocator, try parse_base_match(allocator, context, writer));

    while ((try tokens.peak()).tok_type == .Comma) {
        try tokens.expect_token(.Comma);
        try matches.append(allocator, try parse_base_match(allocator, context, writer));
    }

    try tokens.expect_token(.Colon);

    return .{
        .matches = matches.items,
        .res_expr = try parse_expr(allocator, context, writer),
    };
}

fn parse_base_match(
    allocator: Allocator,
    context: *Context,
    writer: *Writer,
) !BaseCondition.Match {
    const name = (try context.tokens.take()).tok_type;
    if (name != .Identifier) return error.ExpectedIdentifierForBaseCondition;
    try context.tokens.expect_token(.Eq);
    return .{
        .ident = name.Identifier,
        .input_expr = try parse_expr(allocator, context, writer),
    };
}

/// weakest to strongest
const Precedence = enum {
    additive,
    multiplicative,
    exponentiation,

    fn of(op: tokenizer.OperatorType) Precedence {
        return switch (op) {
            .Add, .Sub => .additive,
            .Mult, .Div => .multiplicative,
            .Pow => .exponentiation,
        };
    }

    fn right_operand(self: Precedence) Precedence {
        return switch (self) {
            .additive => .multiplicative,
            .multiplicative => .exponentiation,
            // Powers associate to the right, so another power can follow.
            .exponentiation => .exponentiation,
        };
    }
};

pub fn parse_expr(
    allocator: Allocator,
    context: *Context,
    writer: *Writer,
) errors.ParserError!*Node {
    return parse_precedence(allocator, context, writer, .additive);
}

fn parse_precedence(
    allocator: Allocator,
    context: *Context,
    writer: *Writer,
    minimum: Precedence,
) errors.ParserError!*Node {
    const token = try context.tokens.take();
    var expr = switch (token.tok_type) {
        .LParen => a: {
            const temp_expr = try parse_expr(allocator, context, writer);
            try context.tokens.expect_token(.RParen);
            break :a temp_expr;
        },
        .Number => |num| try context.node_allocator.new_node(.from(.{ .Number = num })),
        .Operator => |op| a: {
            if (op != .Sub) return error.UnexpectedToken;

            const operand = try parse_precedence(allocator, context, writer, .exponentiation);
            if (operand.variant == .Number) {
                operand.variant.Number = -operand.variant.Number;
                break :a operand;
            }

            break :a try context.node_allocator.new_node(.from(.{
                .Expr = .{
                    .op = .Sub,
                    .left = try context.node_allocator.new_node(.from(.{ .Number = 0 })),
                    .right = operand,
                },
            }));
        },
        .RParen => {
            try context.logger.log_error(errors.ParserError.UnexpectedToken, writer);
            return errors.ParserError.UnexpectedToken;
        },
        .Identifier => |chars| a: {
            if (context.tokens.peak_fixed()) |next| {
                if (next.tok_type == .LParen or next.tok_type == .Prime)
                    break :a try parse_func_call(allocator, context, writer, chars);
            } else |_| {}

            break :a try context.node_allocator.new_node(.from(.{ .Identifier = chars }));
        },
        .NewLine => unreachable,
        .Eq => return errors.ParserError.UnexpectedEqInExpr,
        .Prime => return errors.ParserError.UnexpectedPrimeInExpr,
        .Comma => return errors.ParserError.UnexpectedCommaInExpr,
        .LBrace => return errors.ParserError.UnexpectedBraceInExpr,
        .RBrace => return errors.ParserError.UnexpectedBraceInExpr,
        .Colon => return errors.ParserError.UnexpectedColonInExpr,
    };

    while (context.tokens.peak_fixed()) |next| {
        if (next.tok_type != .Operator) break;

        const op = next.tok_type.Operator;
        const precedence = Precedence.of(op);

        if (@intFromEnum(precedence) < @intFromEnum(minimum)) break;
        _ = try context.tokens.take();

        const right = try parse_precedence(allocator, context, writer, precedence.right_operand());
        expr = try context.node_allocator.new_node(.from(.{
            .Expr = .{
                .op = op,
                .left = expr,
                .right = right,
            },
        }));
    } else |_| {}

    return expr;
}

fn parse_func_call(allocator: Allocator, context: *Context, writer: *Writer, name: []const u8) !*Node {
    var params: std.ArrayList(*Node) = .empty;
    var derivatives: std.ArrayList(Derivative) = .empty;

    while ((try context.tokens.peak_fixed()).tok_type == .Prime) {
        _ = try context.tokens.take_fixed();
        const variable = if ((try context.tokens.peak_fixed()).tok_type == .Identifier)
            (try context.tokens.take_fixed()).tok_type.Identifier
        else
            null;
        try derivatives.append(allocator, .{ .variable = variable });
    }

    if ((try context.tokens.peak_fixed()).tok_type != .LParen) {
        return error.UnexpectedToken;
    }

    try context.tokens.expect_token(.LParen);

    while ((try context.tokens.peak()).tok_type != .RParen) {
        if (params.items.len != 0) try context.tokens.expect_token(.Comma);
        const param = try parse_expr(allocator, context, writer);
        try params.append(allocator, param);
    }

    try context.tokens.expect_token(.RParen);

    return try context.node_allocator.new_node(.from(.{
        .FuncCall = .{
            .target = .{ .unresolved = name },
            .derivatives = derivatives.items,
            .params = params.items,
        },
    }));
}

fn looks_like_function(tokens: TokenUtil) bool {
    var tokens_copy = tokens;

    const first = tokens_copy.take() catch return false;
    if (first.tok_type != .Identifier) {
        return false;
    }

    tokens_copy.expect_token(.LParen) catch return false;

    var depth: usize = 1;
    while (depth > 0) {
        const tok = tokens_copy.take() catch return false;
        switch (tok.tok_type) {
            .LParen => depth += 1,
            .RParen => depth -= 1,
            else => {},
        }
    }

    const next = tokens_copy.peak_fixed() catch return false;
    return next.tok_type == .Eq or next.tok_type == .LBrace;
}
