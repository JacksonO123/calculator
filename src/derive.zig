const std = @import("std");
const Allocator = std.mem.Allocator;

const Context = @import("context.zig").Context;
const Derivative = @import("node.zig").Derivative;
const FuncCall = @import("node.zig").FuncCall;
const Intrinsic = @import("intrinsics.zig").Intrinsic;
const Node = @import("node.zig").Node;
const Operator = @import("tokenizer.zig").OperatorType;
const ParamDef = @import("ast.zig").ParamDef;
const ScanError = @import("errors.zig").ScanError;

pub fn differentiate(
    allocator: Allocator,
    context: *Context,
    node: *Node,
    variable: []const u8,
) ScanError!*Node {
    const expression = switch (node.variant) {
        .Number, .FunctionRef => return context.node_allocator.number(0),
        .Identifier => |name| {
            return context.node_allocator.number(@intFromBool(std.mem.eql(u8, name, variable)));
        },
        .FuncCall => |call| return differentiate_call(allocator, context, call, variable),
        .Expr => |expr| expr,
    };

    const left = expression.left;
    const right = expression.right;

    if (expression.op == .Pow) {
        return differentiate_power(allocator, context, node, left, right, variable);
    }

    const left_derivative = try differentiate(allocator, context, left, variable);
    const right_derivative = try differentiate(allocator, context, right, variable);
    if (expression.op == .Add or expression.op == .Sub) {
        return context.node_allocator.op_expr(expression.op, left_derivative, right_derivative);
    }

    const left_derivative_term = try context.node_allocator.op_expr(
        .Mult,
        left_derivative,
        try context.clone_tree(right),
    );
    const right_derivative_term = try context.node_allocator.op_expr(
        .Mult,
        try context.clone_tree(left),
        right_derivative,
    );
    if (expression.op == .Mult) {
        return context.node_allocator.op_expr(.Add, left_derivative_term, right_derivative_term);
    }

    const numerator = try context.node_allocator.op_expr(
        .Sub,
        left_derivative_term,
        right_derivative_term,
    );
    const denominator = try context.node_allocator.op_expr(
        .Pow,
        try context.clone_tree(right),
        try context.node_allocator.number(2),
    );
    return context.node_allocator.op_expr(.Div, numerator, denominator);
}

fn differentiate_power(
    allocator: Allocator,
    context: *Context,
    node: *Node,
    base: *Node,
    exponent: *Node,
    variable: []const u8,
) ScanError!*Node {
    const base_changes = base.depends_on(variable);

    if (!exponent.depends_on(variable)) {
        if (!base_changes or (exponent.variant == .Number and exponent.variant.Number == 0)) {
            return context.node_allocator.number(0);
        }

        const reduced = try context.node_allocator.op_expr(
            .Sub,
            try context.clone_tree(exponent),
            try context.node_allocator.number(1),
        );
        const power = try context.node_allocator.op_expr(
            .Pow,
            try context.clone_tree(base),
            reduced,
        );
        const factor = try context.node_allocator.op_expr(
            .Mult,
            try context.clone_tree(exponent),
            power,
        );
        return context.node_allocator.op_expr(
            .Mult,
            factor,
            try differentiate(allocator, context, base, variable),
        );
    }

    // TODO - think about negative base
    const log_base = try context.node_allocator.natural_log(try context.clone_tree(base));
    const exponent_term = try context.node_allocator.op_expr(
        .Mult,
        try differentiate(allocator, context, exponent, variable),
        log_base,
    );

    var factor = exponent_term;
    if (base_changes) {
        const base_derivative = try differentiate(allocator, context, base, variable);
        const base_term = if (base.variant == .Identifier and exponent.variant == .Identifier)
            base_derivative
        else
            try context.node_allocator.op_expr(
                .Div,
                try context.node_allocator.op_expr(
                    .Mult,
                    try context.clone_tree(exponent),
                    base_derivative,
                ),
                try context.clone_tree(base),
            );
        factor = try context.node_allocator.op_expr(.Add, exponent_term, base_term);
    }

    return context.node_allocator.op_expr(.Mult, try context.clone_tree(node), factor);
}

fn differentiate_log(
    allocator: Allocator,
    context: *Context,
    intrinsic: Intrinsic,
    args: []*Node,
    variable: []const u8,
) ScanError!*Node {
    const input = args[0];
    const base = if (args.len == 2) args[1] else null;

    const input_changes = input.depends_on(variable);
    const base_changes = base != null and base.?.depends_on(variable);

    if (!input_changes and !base_changes) {
        return context.node_allocator.number(0);
    }
    if (intrinsic == .ln) {
        return context.node_allocator.op_expr(
            .Div,
            try differentiate(allocator, context, input, variable),
            try context.clone_tree(input),
        );
    }

    // TODO - look into avoiding zero as base
    const log_base = try context.node_allocator.natural_log(
        if (base) |arg| try context.clone_tree(arg) else try context.node_allocator.number(10),
    );
    if (!base_changes) {
        const denominator = try context.node_allocator.op_expr(
            .Mult,
            try context.clone_tree(input),
            log_base,
        );
        return context.node_allocator.op_expr(
            .Div,
            try differentiate(allocator, context, input, variable),
            denominator,
        );
    }

    const fraction = try context.node_allocator.op_expr(
        .Div,
        try context.node_allocator.natural_log(try context.clone_tree(input)),
        log_base,
    );
    defer context.deinit_tree(fraction);
    return differentiate(allocator, context, fraction, variable);
}

fn differentiate_call(
    allocator: Allocator,
    context: *Context,
    call: FuncCall,
    variable: []const u8,
) ScanError!*Node {
    const signature: ?[]const ParamDef = switch (call.target) {
        .unresolved => return error.UnresolvedCallTarget,
        .parameter => null,
        .function => |name| a: {
            const func_dec = context.function_registry.functions.get(name) orelse
                return error.UnexpectedUndefinedFunction;
            break :a func_dec.params;
        },
        .intrinsic => |intrinsic| a: {
            const params = try intrinsic.signature(call.params.len);
            if (call.derivatives.len == 0) {
                return switch (intrinsic) {
                    .ln, .log => differentiate_log(allocator, context, intrinsic, call.params, variable),
                };
            }
            break :a params;
        },
    };
    if (signature) |params| {
        if (params.len != call.params.len) return error.FunctionCallParamCountMismatch;
    }

    var sum: ?*Node = null;
    for (call.params, 0..) |arg, index| {
        if (!arg.depends_on(variable)) continue;

        const steps = try allocator.alloc(Derivative, call.derivatives.len + 1);

        @memcpy(steps[0..call.derivatives.len], call.derivatives);
        steps[call.derivatives.len] = if (call.params.len == 1)
            .{ .variable = null }
        else if (signature) |params|
            .{ .variable = params[index].name }
        else
            .{ .variable = null, .position = index };

        const partial = try context.node_allocator.new_variant(.{
            .FuncCall = .{
                .target = call.target,
                .params = try context.clone_params(call.params),
                .derivatives = steps,
            },
        });

        const term = try context.node_allocator.op_expr(
            .Mult,
            partial,
            try differentiate(allocator, context, arg, variable),
        );
        sum = if (sum) |previous| try context.node_allocator.op_expr(
            .Add,
            previous,
            term,
        ) else term;
    }

    return sum orelse try context.node_allocator.number(0);
}

pub fn derivative_body(allocator: Allocator, context: *Context, call: FuncCall) !*Node {
    if (call.derivatives.len == 0) return error.ExpectedDerivative;

    const name = switch (call.target) {
        .unresolved => return error.UnresolvedCallTarget,
        .parameter => return error.UnexpectedUndefinedFunction,
        .function => |name| name,
        .intrinsic => |intrinsic| {
            const params = try intrinsic.signature(call.params.len);
            const args = try allocator.alloc(*Node, params.len);
            for (args, params) |*arg, param| {
                arg.* = try context.node_allocator.new_variant(.{ .Identifier = param.name });
            }
            const original = try context.node_allocator.new_variant(.{
                .FuncCall = .{ .target = call.target, .params = args },
            });
            defer context.deinit_tree(original);
            return derive_steps(context, original, params, call.derivatives);
        },
    };

    const func = context.function_registry.functions.get(name) orelse
        return error.UnexpectedUndefinedFunction;
    if (func.params.len != call.params.len) return error.FunctionCallParamCountMismatch;
    if (func.base_conditions.len != 0) return error.UnsupportedConditionalDerivative;

    const result = try derive_steps(context, func.expr, func.params, call.derivatives);
    try name_callback_partials(context, result, func.params, call.params);
    return result;
}

fn derive_steps(
    context: *Context,
    original: *Node,
    params: []const ParamDef,
    steps: []const Derivative,
) !*Node {
    var body = original;
    errdefer if (body != original) context.deinit_tree(body);

    for (steps) |step| {
        const param = params[try step.parameter_index(params)];
        const next = try body.derive(context, param.name);
        if (body != original) context.deinit_tree(body);
        body = next;
    }

    return body;
}

fn name_callback_partials(
    context: *Context,
    node: *Node,
    params: []const ParamDef,
    inputs: []const *Node,
) !void {
    switch (node.variant) {
        .Expr => |expr| {
            try name_callback_partials(context, expr.left, params, inputs);
            try name_callback_partials(context, expr.right, params, inputs);
        },
        .FuncCall => |*call| {
            for (call.params) |arg| try name_callback_partials(context, arg, params, inputs);
            if (call.target != .parameter or call.params.len < 2 or call.derivatives.len == 0) {
                return;
            }

            for (params, inputs) |param, input| {
                if (!std.mem.eql(u8, param.name, call.target.parameter)) continue;
                if (input.variant != .FunctionRef) return;

                const signature = switch (input.variant.FunctionRef) {
                    .intrinsic => |intrinsic| try intrinsic.signature(call.params.len),
                    .function => |name| (context.function_registry.functions.get(name) orelse
                        return error.UnexpectedUndefinedFunction).params,
                    .parameter, .unresolved => return error.UnresolvedCallTarget,
                };

                for (call.derivatives) |*step| {
                    if (step.position != null) {
                        step.* = .{
                            .variable = signature[try step.parameter_index(signature)].name,
                        };
                    }
                }

                return;
            }
        },
        else => {},
    }
}
