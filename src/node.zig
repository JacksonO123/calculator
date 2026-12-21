const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

const Intrinsic = @import("intrinsics.zig").Intrinsic;
const Context = @import("context.zig").Context;
const derive_mod = @import("derive.zig");
const errors = @import("errors.zig");
const ParamDef = @import("ast.zig").ParamDef;
const simplify_mod = @import("simplify.zig");
const tokenizer = @import("tokenizer.zig");

pub const NodeExpr = struct {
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

pub const Derivative = struct {
    /// can be omitted if function only has 1 param
    variable: ?[]const u8,
    position: ?usize = null,

    pub fn parameter_index(self: Derivative, params: []const ParamDef) errors.ScanError!usize {
        if (params.len == 0) return error.NoDerivativeParameter;
        if (self.position) |index| {
            if (index >= params.len) return error.UnknownDerivativeParameter;
            return index;
        }
        if (self.variable) |name| {
            for (params, 0..) |param, index| {
                if (std.mem.eql(u8, name, param.name)) return index;
            }
            return error.UnknownDerivativeParameter;
        }
        if (params.len != 1) return error.ExpectedDerivativeParameter;
        return 0;
    }
};

pub const CallTarget = union(enum) {
    unresolved: []const u8,
    intrinsic: Intrinsic,
    function: []const u8,
    parameter: []const u8,

    pub fn name(self: CallTarget) []const u8 {
        return switch (self) {
            .unresolved, .function, .parameter => |identifier| identifier,
            .intrinsic => |builtin| @tagName(builtin),
        };
    }
};

pub const FuncCall = struct {
    target: CallTarget,
    params: []*Node,
    // Each call owns its mutable steps. Parameter names remain borrowed.
    derivatives: []Derivative = &.{},
};

const NodeType = enum {
    Expr,
    Number,
    Identifier,
    FunctionRef,
    FuncCall,
};

pub const NodeUnion = union(NodeType) {
    const Self = @This();

    Expr: NodeExpr,
    Number: i64,
    Identifier: []const u8,
    FunctionRef: CallTarget,
    FuncCall: FuncCall,

    pub fn write(self: Self, writer: *Writer) !void {
        switch (self) {
            .Expr => |expr| try expr.write(writer),
            .Number => |num| try writer.print("{d}", .{num}),
            .Identifier => |chars| try writer.print("{s}", .{chars}),
            .FunctionRef => |target| try writer.writeAll(target.name()),
            .FuncCall => |call| {
                try writer.writeAll(call.target.name());

                for (call.derivatives) |step| {
                    try writer.writeByte('\'');
                    if (step.variable) |name| try writer.writeAll(name);
                    if (step.position) |index| try writer.print("[{d}]", .{index + 1});
                }

                try writer.writeByte('(');

                for (call.params, 0..) |param, index| {
                    try param.write(writer);
                    if (index < call.params.len - 1) {
                        try writer.writeAll(", ");
                    }
                }

                try writer.writeByte(')');
            },
        }
    }
};

pub const Node = struct {
    const Self = @This();

    variant: NodeUnion,

    pub fn simplify(
        self: *Self,
        allocator: Allocator,
        context: *Context,
    ) (Allocator.Error || errors.ParserError)!*Self {
        switch (self.variant) {
            .Number, .Identifier, .FunctionRef => return try context.clone_tree(self),
            .Expr => |*expr| {
                const res_node = switch (expr.op) {
                    .Add => try simplify_mod.simplify_add(allocator, context, expr),
                    .Mult => try simplify_mod.simplify_mult(allocator, context, expr),
                    .Sub => try simplify_mod.simplify_sub(allocator, context, expr),
                    .Div => try simplify_mod.simplify_div(allocator, context, expr),
                    .Pow => try simplify_mod.simplify_pow(allocator, context, expr),
                };

                return res_node;
            },
            .FuncCall => |call| {
                var simplified = call;
                simplified.derivatives = try allocator.dupe(Derivative, call.derivatives);
                simplified.params = try allocator.alloc(*Node, call.params.len);
                for (simplified.params, call.params) |*dest, source| {
                    dest.* = try source.simplify(allocator, context);
                }
                return context.node_allocator.new_variant(.{ .FuncCall = simplified });
            },
        }
    }

    pub fn derive(self: *Self, context: *Context, variable: []const u8) !*Node {
        const raw = try derive_mod.differentiate(context.node_allocator.allocator, context, self, variable);
        defer context.deinit_tree(raw);
        return raw.simplify(context.node_allocator.allocator, context);
    }

    pub fn depends_on(self: *const Self, variable: []const u8) bool {
        switch (self.variant) {
            .Number, .FunctionRef => return false,
            .Identifier => |name| return std.mem.eql(u8, name, variable),
            .Expr => |expr| return expr.left.depends_on(variable) or expr.right.depends_on(variable),
            .FuncCall => |call| {
                for (call.params) |arg| if (arg.depends_on(variable)) return true;
                return false;
            },
        }
    }

    pub fn from(variant: NodeUnion) Self {
        return .{ .variant = variant };
    }

    pub fn write(self: Self, writer: *Writer) Writer.Error!void {
        try self.variant.write(writer);
    }
};
