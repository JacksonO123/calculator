const std = @import("std");
const Writer = std.Io.Writer;

const Node = @import("node.zig").Node;

pub const ParamUsage = union(enum) {
    const Self = @This();

    unknown: usize,
    value,
    function: []ParamDef,
    /// requires pointer to be stable
    link: *ParamUsage,

    pub fn resolve(self: *Self) *Self {
        var current = self;
        while (current.* == .link) current = current.link;
        if (self != current) self.* = .{ .link = current };
        return current;
    }

    pub fn write(self: Self, writer: *Writer) Writer.Error!void {
        switch (self) {
            .unknown => |id| try writer.print("T{d}", .{id}),
            .value => try writer.writeAll("value"),
            .link => |target| try target.write(writer),
            .function => |args| {
                try writer.writeAll("function(");
                for (args, 0..) |arg, i| {
                    if (i != 0) try writer.writeAll(", ");
                    try arg.usage.write(writer);
                }
                try writer.writeByte(')');
            },
        }
    }

    pub fn numeric(name: []const u8) ParamDef {
        return .{ .name = name, .usage = .value, .used = true };
    }
};

pub const ParamDef = struct {
    used: bool = false,
    usage: ParamUsage = .{ .unknown = 0 },
    name: []const u8,
};

pub const BaseCondition = struct {
    pub const Match = struct { ident: []const u8, input_expr: *Node };
    matches: []Match,
    res_expr: *Node,
};

pub const FunctionInfo = struct {
    const Self = @This();

    name: []const u8,
    params: []ParamDef,
    expr: *Node,
    base_conditions: []BaseCondition,

    pub fn write(self: Self, writer: *Writer) !void {
        try writer.writeAll(self.name);
        try writer.writeByte('(');

        for (self.params, 0..) |param, index| {
            try writer.writeAll(param.name);

            try writer.writeAll(": ");
            if (param.used) try param.usage.write(writer) else try writer.writeAll("unused");

            if (index < self.params.len - 1) {
                try writer.writeAll(", ");
            }
        }

        try writer.writeAll(") ");

        if (self.base_conditions.len > 0) {
            try writer.writeAll("{ ");

            for (self.base_conditions, 0..) |base_condition, index| {
                for (base_condition.matches, 0..) |match, i| {
                    if (i > 0) try writer.writeAll(", ");
                    try writer.writeAll(match.ident);
                    try writer.writeAll(" = ");
                    try match.input_expr.write(writer);
                }
                try writer.writeAll(" : ");
                try base_condition.res_expr.write(writer);

                if (index < self.base_conditions.len - 1) {
                    try writer.writeAll(", ");
                }
            }

            try writer.writeAll(" } = ");
        } else {
            try writer.writeAll("= ");
        }

        try self.expr.write(writer);
    }
};

pub const AstStatement = union(enum) {
    const Self = @This();

    FuncDec: FunctionInfo,
    Expr: *Node,

    pub fn write(self: Self, writer: *Writer) !void {
        switch (self) {
            .FuncDec => |dec| try dec.write(writer),
            .Expr => |node| try node.write(writer),
        }
    }
};
