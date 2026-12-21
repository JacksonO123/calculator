const std = @import("std");
const Allocator = std.mem.Allocator;

const Context = @import("context.zig").Context;
const errors = @import("errors.zig");
const Node = @import("node.zig").Node;
const NodeExpr = @import("node.zig").NodeExpr;

pub fn simplify_add(
    allocator: Allocator,
    context: *Context,
    expr: *const NodeExpr,
) !*Node {
    const left = try expr.left.simplify(allocator, context);
    const right = try expr.right.simplify(allocator, context);

    if (left.variant == .Number) {
        if (right.variant == .Number) {
            return try context.node_allocator.new_variant(
                .{ .Number = left.variant.Number + right.variant.Number },
            );
        } else if (left.variant.Number == 0) {
            return right;
        }

        if (right.variant == .Expr and right.variant.Expr.op == .Add) {
            if (right.variant.Expr.left.variant == .Number) {
                const new_left = try context.node_allocator.new_variant(.{
                    .Number = left.variant.Number + right.variant.Expr.left.variant.Number,
                });
                const new_reorder = try context.node_allocator.new_variant(.{
                    .Expr = .{
                        .left = new_left,
                        .right = try context.clone_tree(right.variant.Expr.right),
                        .op = .Add,
                    },
                });
                return new_reorder;
            } else if (right.variant.Expr.right.variant == .Number) {
                const new_left = try context.node_allocator.new_variant(.{
                    .Number = left.variant.Number + right.variant.Expr.right.variant.Number,
                });
                const new_reorder = try context.node_allocator.new_variant(.{
                    .Expr = .{
                        .left = new_left,
                        .right = try context.clone_tree(right.variant.Expr.left),
                        .op = .Add,
                    },
                });
                return new_reorder;
            }
        }
    }

    if (right.variant == .Number and right.variant.Number == 0) {
        return left;
    }

    return try context.node_allocator.new_variant(.{
        .Expr = .{
            .left = left,
            .right = right,
            .op = .Add,
        },
    });
}

pub fn simplify_mult(
    allocator: Allocator,
    context: *Context,
    expr: *const NodeExpr,
) !*Node {
    const left = try expr.left.simplify(allocator, context);
    const right = try expr.right.simplify(allocator, context);

    if (left.variant == .Number) {
        if (right.variant == .Number) {
            return try context.node_allocator.new_variant(.{
                .Number = left.variant.Number * right.variant.Number,
            });
        } else if (left.variant.Number == 0) {
            return try context.node_allocator.new_variant(.{ .Number = 0 });
        } else if (left.variant.Number == 1) {
            return right;
        }
    }

    if (right.variant == .Number) {
        if (right.variant.Number == 0) {
            return try context.node_allocator.new_variant(.{ .Number = 0 });
        } else if (right.variant.Number == 1) {
            return left;
        }
    }

    return try context.node_allocator.new_variant(.{
        .Expr = .{
            .left = left,
            .right = right,
            .op = .Mult,
        },
    });
}

pub fn simplify_sub(
    allocator: Allocator,
    context: *Context,
    expr: *const NodeExpr,
) !*Node {
    const left = try expr.left.simplify(allocator, context);
    const right = try expr.right.simplify(allocator, context);

    if (left.variant == .Number and right.variant == .Number) {
        return try context.node_allocator.new_variant(.{ .Number = left.variant.Number - right.variant.Number });
    } else if (right.variant == .Number and right.variant.Number == 0) {
        return left;
    }

    return try context.node_allocator.new_variant(.{
        .Expr = .{
            .left = left,
            .right = right,
            .op = .Sub,
        },
    });
}

pub fn simplify_div(
    allocator: Allocator,
    context: *Context,
    expr: *const NodeExpr,
) !*Node {
    const left = try expr.left.simplify(allocator, context);
    const right = try expr.right.simplify(allocator, context);

    if (left.variant == .Number and right.variant == .Number) {
        if (right.variant.Number == 0) {
            return errors.ParserError.DivideByZero;
        }
        if (@mod(left.variant.Number, right.variant.Number) == 0) {
            return try context.node_allocator.new_variant(
                .{ .Number = @divTrunc(left.variant.Number, right.variant.Number) },
            );
        }

        const g = std.math.gcd(@abs(left.variant.Number), @abs(right.variant.Number));
        if (g > 1) {
            return try context.node_allocator.new_variant(.{
                .Expr = .{
                    .left = try context.node_allocator.new_variant(
                        .{ .Number = @divTrunc(left.variant.Number, @as(i64, @intCast(g))) },
                    ),
                    .right = try context.node_allocator.new_variant(
                        .{ .Number = @divTrunc(right.variant.Number, @as(i64, @intCast(g))) },
                    ),
                    .op = .Div,
                },
            });
        }

        return try context.node_allocator.new_variant(.{
            .Expr = .{
                .left = left,
                .right = right,
                .op = .Div,
            },
        });
    }

    if (right.variant == .Number) {
        if (right.variant.Number == 0) return error.DivideByZero;
        if (right.variant.Number == 1) return left;
    }

    return try context.node_allocator.new_variant(.{
        .Expr = .{
            .left = left,
            .right = right,
            .op = .Div,
        },
    });
}

pub fn simplify_pow(
    allocator: Allocator,
    context: *Context,
    expr: *const NodeExpr,
) !*Node {
    const new_base = try expr.left.simplify(allocator, context);
    const new_pow = try expr.right.simplify(allocator, context);

    if (new_pow.variant == .Number) {
        if (new_pow.variant.Number == 0 and new_base.variant != .Number) {
            return context.node_allocator.new_variant(.{ .Number = 1 });
        }
        if (new_base.variant == .Number and new_pow.variant.Number >= 0) {
            return try context.node_allocator.new_variant(.{
                .Number = std.math.pow(i64, new_base.variant.Number, new_pow.variant.Number),
            });
        }

        if (new_pow.variant.Number == 1) {
            return new_base;
        }
    }

    return try context.node_allocator.new_variant(.{
        .Expr = .{
            .left = new_base,
            .right = new_pow,
            .op = .Pow,
        },
    });
}
