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

    if (left.* == .Number) {
        if (right.* == .Number) {
            return try context.node_allocator.new_node(
                .{ .Number = left.Number + right.Number },
            );
        } else if (left.Number == 0) {
            return right;
        }

        if (right.* == .Expr and right.Expr.op == .Add) {
            if (right.Expr.left.* == .Number) {
                const new_left = try context.node_allocator.new_node(.{
                    .Number = left.Number + right.Expr.left.Number,
                });
                const new_reorder = try context.node_allocator.new_node(.{
                    .Expr = .{
                        .left = new_left,
                        .right = try context.cloneTree(right.Expr.right),
                        .op = .Add,
                    },
                });
                return new_reorder;
            } else if (right.Expr.right.* == .Number) {
                const new_left = try context.node_allocator.new_node(.{
                    .Number = left.Number + right.Expr.right.Number,
                });
                const new_reorder = try context.node_allocator.new_node(.{
                    .Expr = .{
                        .left = new_left,
                        .right = try context.cloneTree(right.Expr.left),
                        .op = .Add,
                    },
                });
                return new_reorder;
            }
        }
    }

    if (right.* == .Number and right.Number == 0) {
        return left;
    }

    return try context.node_allocator.new_node(.{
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

    if (left.* == .Number) {
        if (right.* == .Number) {
            return try context.node_allocator.new_node(.{ .Number = left.Number * right.Number });
        } else if (left.Number == 0) {
            return try context.node_allocator.new_node(.{ .Number = 0 });
        } else if (left.Number == 1) {
            return right;
        }
    }

    if (right.* == .Number) {
        if (right.Number == 0) {
            return try context.node_allocator.new_node(.{ .Number = 0 });
        } else if (right.Number == 1) {
            return left;
        }
    }

    return try context.node_allocator.new_node(.{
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

    if (left.* == .Number and right.* == .Number) {
        return try context.node_allocator.new_node(.{ .Number = left.Number - right.Number });
    } else if (right.* == .Number and right.Number == 0) {
        return left;
    }

    return try context.node_allocator.new_node(.{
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

    if (left.* == .Number and right.* == .Number) {
        if (right.Number == 0) {
            return errors.ParserError.DivideByZero;
        }
        if (@mod(left.Number, right.Number) == 0) {
            return try context.node_allocator.new_node(
                .{ .Number = @divTrunc(left.Number, right.Number) },
            );
        }

        const g = std.math.gcd(@abs(left.Number), @abs(right.Number));
        if (g > 1) {
            return try context.node_allocator.new_node(.{
                .Expr = .{
                    .left = try context.node_allocator.new_node(
                        .{ .Number = @divTrunc(left.Number, @as(i64, @intCast(g))) },
                    ),
                    .right = try context.node_allocator.new_node(
                        .{ .Number = @divTrunc(right.Number, @as(i64, @intCast(g))) },
                    ),
                    .op = .Div,
                },
            });
        }

        return try context.node_allocator.new_node(.{
            .Expr = .{
                .left = left,
                .right = right,
                .op = .Div,
            },
        });
    }

    if (left.* == .Number) {
        if (left.Number == 0) {
            return try context.node_allocator.new_node(.{ .Number = 0 });
        } else if (left.Number == 1) {
            return right;
        }
    }

    if (right.* == .Number) {
        if (right.Number == 1) {
            return left;
        }
    }

    if (right.* == .Expr and right.Expr.op == .Div) {
        const new_unsimplified_left = try context.node_allocator.new_node(.{
            .Expr = .{
                .left = left,
                .right = try context.cloneTree(right.Expr.left),
                .op = .Mult,
            },
        });
        defer context.deinitTree(new_unsimplified_left);

        const new_left = try new_unsimplified_left.simplify(allocator, context);
        const unsimplified_reorder = try context.node_allocator.new_node(.{
            .Expr = .{
                .left = new_left,
                .right = try context.cloneTree(right.Expr.right),
                .op = .Div,
            },
        });
        defer context.deinitTree(unsimplified_reorder);

        return unsimplified_reorder.simplify(allocator, context);
    }

    return try context.node_allocator.new_node(.{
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

    if (new_pow.* == .Number) {
        if (new_base.* == .Number) {
            return try context.node_allocator.new_node(.{
                .Number = std.math.pow(i64, new_base.Number, new_pow.Number),
            });
        }

        if (new_pow.Number == 1) {
            return new_base;
        }
    }

    return try context.node_allocator.new_node(.{
        .Expr = .{
            .left = new_base,
            .right = new_pow,
            .op = .Pow,
        },
    });
}
