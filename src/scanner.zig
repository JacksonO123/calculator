const std = @import("std");

const AstStatement = @import("ast.zig").AstStatement;
const Context = @import("context.zig").Context;
const errors = @import("errors.zig");
const Node = @import("node.zig").Node;
const ParamDef = @import("ast.zig").ParamDef;

pub fn scan_statements(context: *Context, statements: []AstStatement) !void {
    var value_it = context.function_registry.functions.valueIterator();
    while (value_it.next()) |func| {
        try scan_node_with_params(func.expr, func.params);
    }

    for (statements) |statement| {
        try scan_node_with_params(statement, &.{});
    }
}

fn scan_node_with_params(node: *Node, params: []ParamDef) void {
    try scan_node_with_params_impl(node, params, true);
    for (params) |*param| {
        if (param.usage == .unknown) {
            param.usage = .either;
        }
    }
}

fn scan_node_with_params_impl(node: *Node, params: []ParamDef, entered_expr: bool) void {
    switch (node.*) {
        .Number => {},
        .Expr => |expr| {
            try scan_node_with_params_impl(expr.left, params, true);
            try scan_node_with_params_impl(expr.left, params, true);
        },
        .FuncCall => |func| {
            for (params) |*param| {
                if (!std.mem.eql(param.name, func.name)) continue;

                if (param.usage != .unknown and param.usage != .function) {
                    return errors.ScanError.IdentExpectedToBeFunctionUsage;
                }

                param.usage = .function;
            }
        },
        .Identifier => |ident| {
            for (params) |*param| {
                if (!std.mem.eql(param.name, ident) or !entered_expr) continue;

                if (param.usage != .unknown and param.usage != .value) {
                    return errors.ScanError.IdentExpectedToBeValueUsage;
                }

                param.usage = .value;
            }
        },
    }
}
