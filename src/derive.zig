const std = @import("std");
const Allocator = std.mem.Allocator;

const Node = @import("node.zig").Node;
const NodeExpr = @import("node.zig").NodeExpr;
const Context = @import("context.zig").Context;

pub fn derive_add(allocator: Allocator, context: *Context, expr: *const NodeExpr) !*Node {
    const res_unsimplified = try context.node_allocator.new_node(.{
        .Expr = .{
            .left = try expr.left.derive(allocator, context),
            .right = try expr.right.derive(allocator, context),
            .op = .Add,
        },
    });
    defer context.deinitTree(res_unsimplified);

    return try res_unsimplified.simplify(allocator, context);
}

pub fn derive_sub(allocator: Allocator, context: *Context, expr: *const NodeExpr) !*Node {
    const res_unsimplified = try context.node_allocator.new_node(.{
        .Expr = .{
            .left = try expr.left.derive(allocator, context),
            .right = try expr.right.derive(allocator, context),
            .op = .Sub,
        },
    });
    defer context.deinitTree(res_unsimplified);

    return try res_unsimplified.simplify(allocator, context);
}

pub fn derive_mult(allocator: Allocator, context: *Context, expr: *const NodeExpr) !*Node {
    const res_unsimplified = try context.node_allocator.new_node(.{
        .Expr = .{
            .left = try context.node_allocator.new_node(.{
                .Expr = .{
                    .left = try context.cloneTree(expr.left),
                    .right = try expr.right.derive(allocator, context),
                    .op = .Mult,
                },
            }),
            .right = try context.node_allocator.new_node(.{
                .Expr = .{
                    .left = try context.cloneTree(expr.right),
                    .right = try expr.left.derive(allocator, context),
                    .op = .Mult,
                },
            }),
            .op = .Add,
        },
    });
    defer context.deinitTree(res_unsimplified);

    return try res_unsimplified.simplify(allocator, context);
}

pub fn derive_div(allocator: Allocator, context: *Context, expr: *const NodeExpr) !*Node {
    const numerator = try context.node_allocator.new_node(.{
        .Expr = .{
            .left = try context.node_allocator.new_node(.{
                .Expr = .{
                    .left = try context.cloneTree(expr.right),
                    .right = try expr.left.derive(allocator, context),
                    .op = .Mult,
                },
            }),
            .right = try context.node_allocator.new_node(.{
                .Expr = .{
                    .left = try context.cloneTree(expr.left),
                    .right = try expr.right.derive(allocator, context),
                    .op = .Mult,
                },
            }),
            .op = .Sub,
        },
    });

    const denominator = try context.node_allocator.new_node(.{
        .Expr = .{
            .left = try context.cloneTree(expr.right),
            .right = try context.node_allocator.new_node(.{ .Number = 2 }),
            .op = .Pow,
        },
    });

    const res_unsimplified = try context.node_allocator.new_node(.{
        .Expr = .{
            .left = numerator,
            .right = denominator,
            .op = .Div,
        },
    });
    defer context.deinitTree(res_unsimplified);

    return try res_unsimplified.simplify(allocator, context);
}

pub fn derive_exp(allocator: Allocator, context: *Context, node: *const NodeExpr) !*Node {
    const res_unsimplified = try context.node_allocator.new_node(.{
        .Expr = .{
            .left = try context.cloneTree(node.right),
            .right = try context.node_allocator.new_node(.{
                .Expr = .{
                    .left = try context.cloneTree(node.left),
                    .right = try context.node_allocator.new_node(.{
                        .Expr = .{
                            .left = try context.cloneTree(node.right),
                            .right = try context.node_allocator.new_node(.{ .Number = 1 }),
                            .op = .Sub,
                        },
                    }),
                    .op = .Pow,
                },
            }),
            .op = .Mult,
        },
    });
    defer context.deinitTree(res_unsimplified);

    return try res_unsimplified.simplify(allocator, context);
}
