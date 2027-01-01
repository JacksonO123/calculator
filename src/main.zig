const std = @import("std");
const Allocator = std.mem.Allocator;
const builtin = @import("builtin");

const constants = @import("constants.zig");
const Context = @import("context.zig").Context;
const log_mod = @import("logger.zig");
const parser = @import("parser.zig");
const scanner = @import("scanner.zig");
const tokenizer = @import("tokenizer.zig");
const TokenUtil = tokenizer.TokenUtil;
const derive = @import("derive.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) {
        return error.NoInputFile;
    }

    const path = args[1];

    var buffer: [constants.BUFFERED_WRITER_SIZE]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(init.io, &buffer);
    const writer = &stdout_writer.interface;
    defer stdout_writer.end() catch {
        std.debug.print("problem\n", .{});
    };

    const code = try read_relative_file(init.arena.allocator(), init.io, path);
    const tokens = try tokenizer.tokenize(init.arena.allocator(), code, writer);

    var token_util = TokenUtil.init(tokens);
    var logger_util = log_mod.Logger.init(&token_util, code);

    const arena = init.arena.allocator();

    var context = try Context.init(arena, &token_util, &logger_util, code);
    defer context.deinit(arena);

    const statements = try parser.parse(arena, &context, writer);
    defer context.deinit_statements(statements);

    try scanner.scan_statements(arena, &context, statements);

    var value_it = context.function_registry.functions.valueIterator();
    while (value_it.next()) |func| {
        try func.write(writer);
        try writer.writeByte('\n');
    }

    try writer.writeAll("-------------\n");

    for (statements) |statement| {
        try statement.write(writer);
        try writer.writeByte('\n');

        const node = statement.Expr;
        if (node.variant != .FuncCall or node.variant.FuncCall.derivatives.len == 0) continue;
        const body = derive.derivative_body(arena, &context, node.variant.FuncCall) catch |err|
            switch (err) {
                error.UnsupportedConditionalDerivative => {
                    try writer.writeAll("  Derivative unavailable for functions with base conditions.\n");
                    continue;
                },
                else => return err,
            };
        defer context.deinit_tree(body);

        try writer.writeAll("  Symbolic derivative: ");
        try body.write(writer);
        try writer.writeByte('\n');
    }

    try writer.flush();
}

fn read_relative_file(allocator: Allocator, io: std.Io, path: []const u8) ![]const u8 {
    return try std.Io.Dir.readFileAlloc(std.Io.Dir.cwd(), io, path, allocator, .unlimited);
}

test {
    _ = @import("numeric/llvm_c.zig");
}

fn checkProgram(code: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var output = std.Io.Writer.Allocating.init(allocator);
    var tokens = TokenUtil.init(try tokenizer.tokenize(allocator, code, &output.writer));
    var logger = log_mod.Logger.init(&tokens, code);
    var context = try Context.init(allocator, &tokens, &logger, code);
    defer context.deinit(allocator);
    const statements = try parser.parse(allocator, &context, &output.writer);
    try scanner.scan_statements(allocator, &context, statements);
}

test "forward signatures through nested calls, recursion and local shadowing" {
    try checkProgram(
        \\relay(op, f) = invoke(op, f)
        \\invoke(op, f) = op(f)
        \\at(f) = f(2)
        \\f(a, b) = a + b
        \\square(x) = x ^ 2
        \\repeat(fn, n) { fn = square, n = 0 : fn(1) } = repeat(fn, n - 1)
        \\repeat(square, 3)
        \\relay(at, square)
    );
}

test "reject incompatible signatures and invalid nested arguments" {
    const fails = std.testing.expectError;
    try fails(error.FunctionCallParamCountMismatch, checkProgram("at(f) = f(2)\nadd(a,b) = a + b\nat(add)"));
    try fails(error.FunctionCallParamCountMismatch, checkProgram("bad(f) = f(1) + f(1,2)"));
    try fails(error.IdentExpectedToBeFunctionUsage, checkProgram("at(f) = f(2)\nrelay(g) = at(g)\nrelay(3)"));
    try fails(error.IdentExpectedToBeValueUsage, checkProgram("square(x) = x*x\nsquare(square)"));
    try fails(error.IdentExpectedToBeValueUsage, checkProgram("bad(f) = f(1) + f"));
    try fails(error.UnexpectedUndefinedFunction, checkProgram("at(f) = f(missing(1))"));
    try fails(error.UnexpectedUndefinedVar, checkProgram("at(f) = f(x)"));
    try fails(error.DetectedNonConstrainableRecursiveFunction, checkProgram("bad(f) = f(f)"));
    try fails(error.BaseConditionResultExprCannotContainItsOwnFunction, checkProgram("id(x) = x\nf(x) { x = 0 : id(f(1)) } = x"));
    try fails(error.MissingBaseCondition, checkProgram("loop(x) = loop(x)"));
    try fails(error.FunctionCallParamCountMismatch, checkProgram(
        \\invoke(op, f) = op(f)
        \\at(f) = f(2)
        \\add(a,b) = a+b
        \\invoke(at, add)
    ));
}

fn expectTree(code: []const u8, variable: ?[]const u8, expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var output = std.Io.Writer.Allocating.init(a);
    // Give symbolic expressions a scope so calls are resolved before differentiation.
    const source = if (variable != null)
        try std.fmt.allocPrint(a, "subject(x,y,f,g) = {s}", .{code})
    else
        code;
    var tokens = TokenUtil.init(try tokenizer.tokenize(a, source, &output.writer));
    var logger = log_mod.Logger.init(&tokens, source);
    var ctx = try Context.init(a, &tokens, &logger, source);
    defer ctx.deinit(a);
    const statements = try parser.parse(a, &ctx, &output.writer);
    const root = if (variable != null) blk: {
        try scanner.scan_statements(a, &ctx, statements);
        break :blk ctx.function_registry.functions.get("subject").?.expr;
    } else blk: {
        try std.testing.expectEqual(1, statements.len);
        break :blk statements[0].Expr;
    };
    const result = if (variable) |name| try root.derive(&ctx, name) else root;
    try result.write(&output.writer);
    try std.testing.expectEqualStrings(expected, output.written());
}

test "precedence, grouping, signs and end of input" {
    try expectTree("2 * (3 + 4)", null, "(2 * (3 + 4))");
    try expectTree("8/4/2", null, "((8 / 4) / 2)");
    try expectTree("4-2", null, "(4 - 2)");
    try expectTree("-x^2^3", null, "(0 - (x ^ (2 ^ 3)))");
    try std.testing.expectError(error.UnexpectedToken, checkProgram("f(2)(3)"));
    try std.testing.expectError(error.UnexpectedCharacter, checkProgram("1.5"));
}

test "derivatives use the selected variable and chain rule" {
    try expectTree("x*y", "x", "y");
    try expectTree("x/y", "x", "(y / (y ^ 2))");
    try expectTree("(3*x+1)^2", "x", "((2 * ((3 * x) + 1)) * 3)");
    try expectTree("x-y", "y", "-1");
    try expectTree("f(x)", "x", "f'(x)");
    try expectTree("x^x", "x", "((x ^ x) * (ln(x) + 1))");
}

test "unused parameters and complete recursive cases" {
    try checkProgram("fixed(x) = 5");
    try checkProgram("apply(f,x)=f(x)");
    try checkProgram("f(x,y){x=0,y=1:2,y=2,x=3:4}=f(x-1,y-1)");
    try std.testing.expectError(error.IncompleteBaseCondition, checkProgram("f(x,y){x=0:1}=f(x,y)"));
    try std.testing.expectError(error.DuplicateBaseParameter, checkProgram("f(x,y){x=0,x=1:1}=f(x,y)"));
    try std.testing.expectError(error.MissingBaseCondition, checkProgram("f(x){x=0:1}=g(x)\ng(x)=f(x)"));
    try checkProgram("f(x){x=0:1}=g(x)\ng(x){x=1:0}=f(x)");
}

test "a callback cannot bypass the base condition check" {
    try std.testing.expectError(error.MissingBaseCondition, checkProgram("at(fn)=fn(2)\nf(x)=at(f)+x"));
    try checkProgram("at(fn)=fn(2)\nf(x)=x+1\nat(f)");
}

test "independent calls preserve the relationship between a callback and its argument" {
    const definitions =
        \\relay(f,x) = use(f,x)
        \\use(f,x) = f(x)
        \\square(x) = x^2
        \\atTwo(f) = f(2)
        \\sum(x,y) = x+y
        \\both(x) = relay(square,x) + relay(atTwo,square)
        \\
    ;
    try checkProgram(definitions ++ "use(square,3)\nuse(atTwo,square)");
    try checkProgram(definitions ++ "relay(atTwo,square)\nrelay(square,3)");
    try std.testing.expectError(error.IdentExpectedToBeFunctionUsage, checkProgram(definitions ++ "use(square,3)\nrelay(atTwo,3)"));
    try std.testing.expectError(error.IdentExpectedToBeValueUsage, checkProgram(definitions ++ "use(square,square)"));
    try std.testing.expectError(error.FunctionCallParamCountMismatch, checkProgram(definitions ++ "use(atTwo,sum)"));
}

test "a function passed as an argument gets a fresh signature on each use" {
    const definitions =
        \\use(f,x) = f(x)
        \\forward(op,f,x) = op(f,x)
        \\square(x) = x*x
        \\atTwo(f) = f(2)
        \\
    ;
    try checkProgram(definitions ++ "forward(use,square,3)\nforward(use,atTwo,square)");
    try std.testing.expectError(error.IdentExpectedToBeFunctionUsage, checkProgram(definitions ++ "forward(use,atTwo,3)"));
    try std.testing.expectError(error.FunctionCallParamCountMismatch, checkProgram("bad(f,x)=f(x)+f(x,x)"));
}

test "primes preserve order and differentiate the original definition" {
    const code =
        \\f(x,y) = x^2*y
        \\f'x'y(2,3)
        \\f'y'x(2,3)
        \\f'x'x'y(2,3)
        \\f'y(2,3)
        \\square(t) = t^2
        \\square'(3)
        \\square''(3)
    ;
    const expected = [_][]const u8{ "(2 * x)", "(2 * x)", "2", "(x ^ 2)", "(2 * t)", "2" };
    try expectBodies(code, &expected);
    try expectTree("f'x'y(2,3)", null, "f'x'y(2, 3)");
    try expectTree("f'y'x(2,3)", null, "f'y'x(2, 3)");
    try expectTree("f'x'x'y(2,3)", null, "f'x'x'y(2, 3)");
}

test "prime notation validates declared numeric parameters" {
    const fails = std.testing.expectError;
    try checkProgram("speed(time,rate)=time*rate\nspeed'time(2,3)+speed'rate(2,3)");
    try checkProgram("rate(fn,x)=fn'(x)\nsquare(t)=t^2\nrate(square,2)");
    try checkProgram("f(x,y)=x\nf'y(2,3)");
    try fails(error.ExpectedDerivativeParameter, checkProgram("f(x,y)=x*y\nf'(2,3)"));
    try fails(error.ExpectedDerivativeParameter, checkProgram("f(x,y)=x*y\nf''x'y(2,3)"));
    try fails(error.ExpectedDerivativeParameter, checkProgram("f(x,y)=x*y\nf'x''y(2,3)"));
    try fails(error.ExpectedDerivativeParameter, checkProgram("f(x,y)=x*y\nf'x'(2,3)"));
    try fails(error.UnknownDerivativeParameter, checkProgram("f(x,y)=x*y\nf'x'z(2,3)"));
    try fails(error.NoDerivativeParameter, checkProgram("f()=2\nf'()"));
    try fails(error.DerivativeParameterMustBeNumeric, checkProgram("f(fn,x)=fn(x)\nsquare(t)=t^2\nf'fn(square,3)"));
    try fails(error.FunctionCallParamCountMismatch, checkProgram("f(x,y)=x*y\nf'x(2)"));
    try fails(error.UnexpectedUndefinedFunction, checkProgram("missing'(2)"));
    try fails(error.UnexpectedToken, checkProgram("f'x + 1"));
}

test "logarithm signatures and callbacks" {
    try checkProgram("g(x) = ln(x)+log(x)+log(x,2)\nh(f,x)=f(x)\nh(ln,3)\nh(log,4)\ng(2)");
    try checkProgram("binary(f)=f(8,2)\nbinary(log)\nlog'base(8,2)\nlog'x(8,2)");
    try checkProgram("shadow(ln,x)=ln(x,2)\nshadow(log,3)");
    try std.testing.expectError(error.FunctionCallParamCountMismatch, checkProgram("ln(1,2)"));
    try std.testing.expectError(error.FunctionCallParamCountMismatch, checkProgram("log()"));
    try std.testing.expectError(error.FunctionCallParamCountMismatch, checkProgram("log(1,2,3)"));
    try std.testing.expectError(error.IdentExpectedToBeValueUsage, checkProgram("ln(log)"));
    try std.testing.expectError(error.ReservedIntrinsicName, checkProgram("ln(x)=x"));
    try std.testing.expectError(error.ExpectedDerivativeParameter, checkProgram("log'(2,3)"));
}

test "symbolic powers and logarithms" {
    try expectTree("x^(2+3)", "x", "(5 * (x ^ 4))");
    try expectTree("x^y", "x", "(y * (x ^ (y - 1)))");
    try expectTree("x^y", "y", "((x ^ y) * ln(x))");
    try expectTree("2^x", "x", "((2 ^ x) * ln(2))");
    try expectTree("x^(x+1)", "x", "((x ^ (x + 1)) * (ln(x) + ((x + 1) / x)))");
    try expectTree("ln(x^2)", "x", "((2 * x) / (x ^ 2))");
    try expectTree("log(x)", "x", "(1 / (x * ln(10)))");
    try expectTree("log(x,2)", "x", "(1 / (x * ln(2)))");
    try expectTree("log(2,x)", "x", "((0 - (ln(2) * (1 / x))) / (ln(x) ^ 2))");
    try expectTree("log(x,x+1)", "x", "((((1 / x) * ln((x + 1))) - (ln(x) * (1 / (x + 1)))) / (ln((x + 1)) ^ 2))");
    try expectTree("f(g(x))", "x", "(f'(g(x)) * g'(x))");
    try expectTree("f'(x^2)", "x", "(f''((x ^ 2)) * (2 * x))");
}

test "derivative bodies retain named partials, local callbacks and intrinsic names" {
    const code =
        \\surface(a,b) = a*b
        \\path(t) = surface(t^2,t+1)
        \\mixed(t) = surface'a(3,t)
        \\compose(f,g,x) = f(g(x))
        \\shadow(ln,t) = ln(t)
        \\square(t) = t*t
        \\combine(fn,t) = fn(t,2)
        \\path'(3)
        \\mixed'(3)
        \\compose'x(ln,square,3)
        \\shadow't(square,3)
        \\combine't(surface,3)
        \\ln'(2)
        \\log'(2)
        \\log'x(8,2)
        \\log'base(8,2)
    ;
    const expected = [_][]const u8{
        "((surface'a((t ^ 2), (t + 1)) * (2 * t)) + surface'b((t ^ 2), (t + 1)))",
        "surface'a'b(3, t)",
        "(f'(g(x)) * g'(x))",
        "ln'(t)",
        "fn'a(t, 2)",
        "(1 / x)",
        "(1 / (x * ln(10)))",
        "(1 / (x * ln(base)))",
        "((0 - (ln(x) * (1 / base))) / (ln(base) ^ 2))",
    };
    try expectBodies(code, &expected);
}

fn expectBodies(code: []const u8, expected: []const []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var output = std.Io.Writer.Allocating.init(a);
    var tokens = TokenUtil.init(try tokenizer.tokenize(a, code, &output.writer));
    var logger = log_mod.Logger.init(&tokens, code);
    var ctx = try Context.init(a, &tokens, &logger, code);
    defer ctx.deinit(a);
    const statements = try parser.parse(a, &ctx, &output.writer);
    try scanner.scan_statements(a, &ctx, statements);
    try std.testing.expectEqual(expected.len, statements.len);
    for (statements, expected) |statement, result| {
        const body = try @import("derive.zig").derivative_body(a, &ctx, statement.Expr.variant.FuncCall);
        defer ctx.deinit_tree(body);
        var printed = std.Io.Writer.Allocating.init(a);
        try body.write(&printed.writer);
        try std.testing.expectEqualStrings(result, printed.written());
    }
}

test "call targets resolve once and survive cloning and simplification" {
    const code =
        \\apply(ln,x) = ln(x)
        \\apply(log,ln(2))
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var output = std.Io.Writer.Allocating.init(allocator);
    var tokens = TokenUtil.init(try tokenizer.tokenize(allocator, code, &output.writer));
    var logger = log_mod.Logger.init(&tokens, code);
    var context = try Context.init(allocator, &tokens, &logger, code);
    defer context.deinit(allocator);
    const statements = try parser.parse(allocator, &context, &output.writer);
    const root = statements[0].Expr;
    try std.testing.expectEqualStrings("apply", root.variant.FuncCall.target.unresolved);
    try std.testing.expectError(error.UnresolvedCallTarget, root.derive(&context, "x"));

    try scanner.scan_statements(allocator, &context, statements);
    const body = context.function_registry.functions.get("apply").?.expr;
    try std.testing.expectEqualStrings("ln", body.variant.FuncCall.target.parameter);
    const copy = try context.clone_tree(root);
    defer context.deinit_tree(copy);
    const simplified = try copy.simplify(allocator, &context);
    defer context.deinit_tree(simplified);
    const call = simplified.variant.FuncCall;
    try std.testing.expectEqualStrings("apply", call.target.function);
    try std.testing.expect(call.params[0].variant.FunctionRef.intrinsic == .log);
    try std.testing.expect(call.params[1].variant.FuncCall.target.intrinsic == .ln);
    try simplified.write(&output.writer);
    try std.testing.expectEqualStrings("apply(log, ln(2))", output.written());
}

test "cloned and simplified calls own their derivative steps" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const code = "f'x'y(1, 2)";
    var output = std.Io.Writer.Allocating.init(allocator);
    var tokens = TokenUtil.init(try tokenizer.tokenize(allocator, code, &output.writer));
    var logger = log_mod.Logger.init(&tokens, code);
    var context = try Context.init(allocator, &tokens, &logger, code);
    defer context.deinit(allocator);

    const original = try parser.parse_expr(allocator, &context, &output.writer);
    const clone = try context.clone_tree(original);
    const simplified = try clone.simplify(allocator, &context);

    clone.variant.FuncCall.derivatives[0] = .{ .variable = "y" };
    simplified.variant.FuncCall.derivatives[1] = .{ .variable = "x" };

    for ([_]*@import("node.zig").Node{ original, clone, simplified }) |node| {
        try node.write(&output.writer);
        try output.writer.writeByte('\n');
        context.deinit_tree(node);
    }
    try std.testing.expectEqualStrings("f'x'y(1, 2)\nf'y'y(1, 2)\nf'x'x(1, 2)\n", output.written());
}
