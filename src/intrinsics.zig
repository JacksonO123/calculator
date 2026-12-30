const std = @import("std");
const ParamDef = @import("ast.zig").ParamDef;
const ScanError = @import("errors.zig").ScanError;
const ParamUsage = @import("ast.zig").ParamUsage;

const Signature = []const ParamDef;

const unary: Signature = &.{ParamUsage.numeric("x")};
const with_base: Signature = &.{ ParamUsage.numeric("x"), ParamUsage.numeric("base") };

pub const Intrinsic = enum {
    ln,
    log,

    pub fn lookup(name: []const u8) ?Intrinsic {
        return std.meta.stringToEnum(Intrinsic, name);
    }

    fn overloads(self: Intrinsic) []const Signature {
        return switch (self) {
            .ln => &.{unary},
            .log => &.{ unary, with_base },
        };
    }

    pub fn signature(self: Intrinsic, arity: ?usize) ScanError!Signature {
        const choices = self.overloads();
        const count = arity orelse return choices[0];
        for (choices) |params| {
            if (params.len == count) return params;
        }
        return error.FunctionCallParamCountMismatch;
    }
};

test "each intrinsic has a default and one signature per supported arity" {
    for (std.enums.values(Intrinsic)) |intrinsic| {
        const choices = intrinsic.overloads();
        try std.testing.expect(choices.len > 0);
        try std.testing.expectEqualSlices(ParamDef, choices[0], try intrinsic.signature(null));
        for (choices, 0..) |params, index| {
            for (choices[0..index]) |previous| {
                try std.testing.expect(previous.len != params.len);
            }
            try std.testing.expectEqualSlices(ParamDef, params, try intrinsic.signature(params.len));
        }
    }
}
