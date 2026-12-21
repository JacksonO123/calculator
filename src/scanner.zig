const std = @import("std");
const Allocator = std.mem.Allocator;

const ast = @import("ast.zig");
const ParamDef = ast.ParamDef;
const Usage = ast.ParamUsage;
const Context = @import("context.zig").Context;
const FuncCall = @import("node.zig").FuncCall;
const Intrinsic = @import("intrinsics.zig").Intrinsic;
const Node = @import("node.zig").Node;
const ScanError = @import("errors.zig").ScanError;
const unify = @import("FuncUsage.zig").unify;

pub fn scan_statements(
    arena: Allocator,
    context: *Context,
    statements: []ast.AstStatement,
) ScanError!void {
    var inference = Inference{ .arena = arena, .context = context };

    var functions = context.function_registry.functions.valueIterator();
    while (functions.next()) |func| {
        try inference.states.put(arena, func, .{});
    }

    functions = context.function_registry.functions.valueIterator();
    while (functions.next()) |func| {
        const state = inference.states.getPtr(func).?;
        if (state.index == 0) try inference.infer(func, state);
    }

    const global = Scope{ .inference = &inference, .params = &.{} };
    for (statements) |statement| try global.value(statement.Expr);

    functions = context.function_registry.functions.valueIterator();
    var checked = std.StringHashMap(void).init(arena);
    defer checked.deinit();
    while (functions.next()) |func| {
        checked.clearRetainingCapacity();
        const root = Frame{ .func = func };
        try root.check(context, &checked);
    }
}

const State = struct {
    index: usize = 0,
    low: usize = 0,
    complete: bool = false,
    params: []ParamDef = &.{},
    slots: usize = 0,
};

const Inference = struct {
    const Self = @This();

    arena: Allocator,
    context: *Context,
    states: std.AutoHashMapUnmanaged(*ast.FunctionInfo, State) = .empty,
    stack: std.ArrayList(*State) = .empty,
    next: usize = 1,

    fn infer(self: *Self, func: *ast.FunctionInfo, state: *State) ScanError!void {
        state.* = .{ .index = self.next, .low = self.next, .params = func.params };
        self.next += 1;
        try self.stack.append(self.arena, state);
        var scope = Scope{ .inference = self, .owner = state, .params = func.params };
        try scope.value(func.expr);
        for (func.base_conditions) |condition| {
            scope.forbidden = func.name;
            scope.recursion_error = error.BaseConditionInputExprCannotContainItsOwnFunction;
            for (condition.matches, 0..) |match, i| {
                const param = scope.local(match.ident) orelse return error.BaseConditionIdentIsNotParam;
                for (condition.matches[0..i]) |prev| if (std.mem.eql(u8, prev.ident, match.ident)) return error.DuplicateBaseParameter;
                try scope.scan(match.input_expr, param);
            }
            if (condition.matches.len != func.params.len) return error.IncompleteBaseCondition;
            scope.recursion_error = error.BaseConditionResultExprCannotContainItsOwnFunction;
            try scope.value(condition.res_expr);
        }

        if (state.low != state.index) return;
        var slots: usize = 0;
        while (self.stack.pop()) |member| {
            numberSlots(member.params, &slots);
            member.slots = slots;
            member.complete = true;
            if (member == state) break;
        }
    }

    fn reference(self: *Self, owner: ?*State, func: *ast.FunctionInfo) ScanError![]ParamDef {
        const state = self.states.getPtr(func).?;
        const fresh = state.index == 0;
        if (fresh) try self.infer(func, state);
        if (!state.complete) {
            const parent = owner.?;
            parent.low = @min(parent.low, if (fresh) state.low else state.index);
            return state.params;
        }
        if (state.slots == 0) return state.params;
        const slots = try self.arena.alloc(Usage, state.slots);
        @memset(slots, .{ .unknown = 0 });
        return instantiate(self.arena, state.params, slots);
    }
};

// Equal slot numbers denote the same input requirement within one call.
// For apply(f,x)=f(x), both f's input and x refer to slot 1.
fn numberSlots(params: []ParamDef, count: *usize) void {
    for (params) |*p| {
        const usage = p.usage.resolve();
        switch (usage.*) {
            .unknown => if (usage.unknown == 0) {
                count.* += 1;
                usage.unknown = count.*;
            },
            .function => |args| numberSlots(args, count),
            .value => {},
            .link => unreachable,
        }
    }
}

fn instantiate(arena: Allocator, params: []ParamDef, slots: []Usage) Allocator.Error![]ParamDef {
    const copy = try arena.dupe(ParamDef, params);
    for (params, copy) |*src, *dst| {
        dst.usage = switch (src.usage.resolve().*) {
            .unknown => |id| .{ .link = &slots[id - 1] },
            .function => |args| .{ .function = try instantiate(arena, args, slots) },
            .value => .value,
            .link => unreachable,
        };
    }
    return copy;
}

const Scope = struct {
    inference: *Inference,
    owner: ?*State = null,
    params: []ParamDef,
    forbidden: ?[]const u8 = null,
    recursion_error: ScanError = error.BaseConditionInputExprCannotContainItsOwnFunction,

    fn local(self: Scope, name: []const u8) ?*Usage {
        for (self.params) |*param| {
            if (std.mem.eql(u8, param.name, name)) {
                param.used = true;
                return &param.usage;
            }
        }
        return null;
    }

    fn value(self: Scope, node: *Node) ScanError!void {
        var number: Usage = .value;
        try self.scan(node, &number);
    }

    fn scan(self: Scope, node: *Node, expected: *Usage) ScanError!void {
        if (node.variant == .Identifier) {
            const name = node.variant.Identifier;
            if (self.local(name)) |param| return unify(expected, param);
            if (Intrinsic.lookup(name)) |intrinsic| {
                const target = expected.resolve();
                const arity = if (target.* == .function) target.function.len else null;
                const signature = try intrinsic.signature(arity);
                // Unification needs mutable slots when a function is passed by name.
                const params = try self.inference.arena.dupe(ParamDef, signature);
                node.variant = .{ .FunctionRef = .{ .intrinsic = intrinsic } };
                var actual: Usage = .{ .function = params };
                return unify(expected, &actual);
            }
            const func = self.inference.context.function_registry.functions.getPtr(name) orelse return error.UnexpectedUndefinedVar;
            node.variant = .{ .FunctionRef = .{ .function = name } };
            var actual: Usage = .{ .function = try self.inference.reference(self.owner, func) };
            return unify(expected, &actual);
        }

        var number: Usage = .value;
        try unify(expected, &number);
        switch (node.variant) {
            .Identifier, .FunctionRef => unreachable,
            .Number => {},
            .Expr => |expr| {
                try self.value(expr.left);
                try self.value(expr.right);
            },
            .FuncCall => |*call| try self.scan_call(call),
        }
    }

    fn scan_call(self: Scope, call: *FuncCall) ScanError!void {
        const name = call.target.unresolved;
        const arity = call.params.len;
        if (self.local(name)) |param| {
            call.target = .{ .parameter = name };
            const usage = param.resolve();
            if (usage.* == .unknown) {
                const args = try self.inference.arena.alloc(ParamDef, arity);
                @memset(args, .{ .name = "", .used = true });
                usage.* = .{ .function = args };
            }
            if (usage.* != .function) return error.IdentExpectedToBeFunctionUsage;
            return self.scan_arguments(call, usage.function);
        }
        if (Intrinsic.lookup(name)) |intrinsic| {
            call.target = .{ .intrinsic = intrinsic };
            const params = try intrinsic.signature(arity);
            for (call.derivatives) |step| _ = try step.parameter_index(params);
            for (call.params) |input| try self.value(input);
            return;
        }
        if (self.forbidden) |own| {
            if (std.mem.eql(u8, own, name)) return self.recursion_error;
        }
        const func = self.inference.context.function_registry.functions.getPtr(name) orelse return error.UnexpectedUndefinedFunction;
        call.target = .{ .function = name };
        const params = try self.inference.reference(self.owner, func);
        try self.scan_arguments(call, params);
    }

    fn scan_arguments(self: Scope, call: *const FuncCall, params: []ParamDef) ScanError!void {
        if (params.len != call.params.len) return error.FunctionCallParamCountMismatch;
        for (call.derivatives) |step| {
            const param = &params[try step.parameter_index(params)];
            if (param.usage.resolve().* == .function) return error.DerivativeParameterMustBeNumeric;
            var number: Usage = .value;
            try unify(&number, &param.usage);
        }
        for (params, call.params) |*param, input| try self.scan(input, &param.usage);
    }
};

// Keep the caller so a call through a parameter can follow its actual
// argument, even when several functions forward the same name.
const Frame = struct {
    func: *const ast.FunctionInfo,
    parent: ?*const Frame = null,
    args: []const *Node = &.{},
    condition_error: ?ScanError = null,

    fn resolve_parameter(self: *const Frame, name: []const u8) ?[]const u8 {
        const caller = self.parent orelse return null;
        for (self.func.params, self.args) |param, arg| {
            if (!std.mem.eql(u8, param.name, name)) continue;
            return switch (arg.variant) {
                .Identifier => |forwarded| caller.resolve_parameter(forwarded),
                .FunctionRef => |target| if (target == .function) target.function else null,
                else => null,
            };
        }
        return null;
    }

    fn check(self: *const Frame, context: *Context, checked: *std.StringHashMap(void)) ScanError!void {
        // A definition without callback inputs has the same outgoing calls
        // in every context. Cache only after checking all its branches.
        var cacheable = true;
        for (self.func.params) |*param| if (param.usage.resolve().* == .function) {
            cacheable = false;
            break;
        };
        if (cacheable and checked.contains(self.func.name)) return;
        try self.walk(context, checked, self.func.expr);
        var base = self.*;
        for (self.func.base_conditions) |condition| {
            base.condition_error = error.BaseConditionInputExprCannotContainItsOwnFunction;
            for (condition.matches) |match| try base.walk(context, checked, match.input_expr);
            base.condition_error = error.BaseConditionResultExprCannotContainItsOwnFunction;
            try base.walk(context, checked, condition.res_expr);
        }
        if (cacheable) try checked.put(self.func.name, {});
    }

    fn walk(self: *const Frame, context: *Context, checked: *std.StringHashMap(void), node: *Node) ScanError!void {
        switch (node.variant) {
            .Expr => |e| {
                try self.walk(context, checked, e.left);
                try self.walk(context, checked, e.right);
            },
            .FuncCall => |call| {
                for (call.params) |arg| try self.walk(context, checked, arg);
                const name = switch (call.target) {
                    .unresolved => return error.UnresolvedCallTarget,
                    .intrinsic => return,
                    .function => |name| name,
                    .parameter => |param| self.resolve_parameter(param) orelse return,
                };
                const next = context.function_registry.functions.getPtr(name) orelse return error.UnexpectedUndefinedFunction;
                var ancestor: ?*const Frame = self;
                var missing = false;
                var condition_error: ?ScanError = null;
                while (ancestor) |frame| : (ancestor = frame.parent) {
                    if (frame.func.base_conditions.len == 0) missing = true;
                    if (frame.condition_error) |err| condition_error = err;
                    if (frame.func == next) {
                        if (condition_error) |err| return err;
                        if (missing) return error.MissingBaseCondition;
                        return;
                    }
                }
                const child = Frame{ .func = next, .parent = self, .args = call.params };
                try child.check(context, checked);
            },
            else => {},
        }
    }
};
