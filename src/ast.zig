const std = @import("std");
const Writer = std.Io.Writer;

const Node = @import("node.zig").Node;

pub const ParamDef = struct {
    usage: enum { unknown, value, function, either } = .unknown,
    name: []const u8,
};

pub const FunctionInfo = struct {
    const Self = @This();

    name: []const u8,
    params: []ParamDef,
    expr: *Node,

    pub fn write(self: Self, writer: *Writer) !void {
        try writer.writeAll(self.name);
        try writer.writeByte('(');

        for (self.params, 0..) |param, index| {
            try writer.writeAll(param.name);
            if (index < self.params.len - 1) {
                try writer.writeAll(", ");
            }
        }

        try writer.writeAll(") = ");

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
