const std = @import("std");
const Allocator = std.mem.Allocator;

const errors = @import("errors.zig");
const node_mod = @import("node.zig");

pub fn simplify_add(allocator: Allocator, expr: *node_mod.NodeExpr) !*node_mod.Node {
    const left = try expr.left.simplify(allocator);
    const right = try expr.right.simplify(allocator);

    if (left.* == .Number) {
        if (right.* == .Number) {
            return try node_mod.Node.allocate(
                allocator,
                .{ .Number = left.Number + right.Number },
            );
        } else if (left.Number == 0) {
            return right;
        }
    } else if (right.* == .Number and right.Number == 0) {
        return left;
    }

    return try node_mod.Node.allocate(allocator, .{
        .Expr = .{
            .left = left,
            .right = right,
            .op = .Add,
        },
    });
}

pub fn simplify_mult(allocator: Allocator, expr: *node_mod.NodeExpr) !*node_mod.Node {
    const left = try expr.left.simplify(allocator);
    const right = try expr.right.simplify(allocator);

    if (left.* == .Number) {
        if (right.* == .Number) {
            return try node_mod.Node.allocate(
                allocator,
                .{ .Number = left.Number * right.Number },
            );
        } else if (left.Number == 0) {
            return try node_mod.Node.allocate(allocator, .{ .Number = 0 });
        } else if (left.Number == 1) {
            return right;
        }
    } else if (right.* == .Number) {
        if (right.Number == 0) {
            return try node_mod.Node.allocate(allocator, .{ .Number = 0 });
        } else if (right.Number == 1) {
            return left;
        }
    }

    return try node_mod.Node.allocate(allocator, .{
        .Expr = .{
            .left = left,
            .right = right,
            .op = .Mult,
        },
    });
}

pub fn simplify_sub(allocator: Allocator, expr: *node_mod.NodeExpr) !*node_mod.Node {
    const left = try expr.left.simplify(allocator);
    const right = try expr.right.simplify(allocator);

    if (left.* == .Number and right.* == .Number) {
        return try node_mod.Node.allocate(
            allocator,
            .{ .Number = left.Number - right.Number },
        );
    } else if (right.* == .Number and right.Number == 0) {
        return left;
    }

    return try node_mod.Node.allocate(allocator, .{
        .Expr = .{
            .left = left,
            .right = right,
            .op = .Sub,
        },
    });
}

pub fn simplify_div(allocator: Allocator, expr: *node_mod.NodeExpr) !*node_mod.Node {
    const left = try expr.left.simplify(allocator);
    const right = try expr.right.simplify(allocator);

    if (left.* == .Number and right.* == .Number) {
        if (right.Number == 0) {
            return errors.ParserError.DivideByZero;
        }
        if (@mod(left.Number, right.Number) == 0) {
            return try node_mod.Node.allocate(
                allocator,
                .{ .Number = @divTrunc(left.Number, right.Number) },
            );
        }
        const g = std.math.gcd(@abs(left.Number), @abs(right.Number));
        if (g > 1) {
            return try node_mod.Node.allocate(allocator, .{
                .Expr = .{
                    .left = try node_mod.Node.allocate(
                        allocator,
                        .{ .Number = @divTrunc(left.Number, @as(i64, @intCast(g))) },
                    ),
                    .right = try node_mod.Node.allocate(
                        allocator,
                        .{ .Number = @divTrunc(right.Number, @as(i64, @intCast(g))) },
                    ),
                    .op = .Div,
                },
            });
        }
        return try node_mod.Node.allocate(allocator, .{
            .Expr = .{
                .left = left,
                .right = right,
                .op = .Div,
            },
        });
    } else if (left.* == .Number) {
        if (left.Number == 0) {
            return try node_mod.Node.allocate(allocator, .{ .Number = 0 });
        } else if (left.Number == 1) {
            return right;
        }
    } else if (right.* == .Number) {
        if (right.Number == 1) {
            return left;
        }
    }

    return try node_mod.Node.allocate(allocator, .{
        .Expr = .{
            .left = left,
            .right = right,
            .op = .Div,
        },
    });
}
