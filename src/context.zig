const std = @import("std");
const Allocator = std.mem.Allocator;

const AstStatement = @import("ast.zig").AstStatement;
const FunctionRegistry = @import("FunctionRegistry.zig");
const logMod = @import("logger.zig");
const Derivative = @import("node.zig").Derivative;
const Node = @import("node.zig").Node;
const NodeAllocator = @import("NodeAllocator.zig");
const parser = @import("parser.zig");
const tokenizer = @import("tokenizer.zig");

pub const Context = struct {
    const Self = @This();

    node_allocator: NodeAllocator,
    function_registry: FunctionRegistry,
    tokens: *tokenizer.TokenUtil,
    logger: *logMod.Logger,
    code: []const u8,

    pub fn init(
        allocator: Allocator,
        tokens: *tokenizer.TokenUtil,
        logger: *logMod.Logger,
        code: []const u8,
    ) !Self {
        return .{
            .node_allocator = try NodeAllocator.init(allocator),
            .function_registry = FunctionRegistry.init(allocator),
            .tokens = tokens,
            .logger = logger,
            .code = code,
        };
    }

    pub fn deinit(self: *Self, allocator: Allocator) void {
        self.node_allocator.deinit(allocator);
    }

    pub fn deinit_statements(self: *Self, statements: []AstStatement) void {
        for (statements) |statement| {
            switch (statement) {
                .FuncDec => |dec| {
                    self.deinit_tree(dec.expr);
                },
                .Expr => |node| {
                    self.deinit_tree(node);
                },
            }
        }
    }

    pub fn deinit_tree(self: *Self, node: *Node) void {
        if (node.variant == .Expr) {
            self.deinit_tree(node.variant.Expr.left);
            self.deinit_tree(node.variant.Expr.right);
        }

        if (node.variant == .FuncCall) {
            for (node.variant.FuncCall.params) |arg| self.deinit_tree(arg);
        }

        self.node_allocator.free_node(node);
    }

    pub fn clone_tree(self: *Self, node: *Node) !*Node {
        const new_node = try self.node_allocator.new_node(node.*);
        if (new_node.variant == .Expr) {
            new_node.variant.Expr.left = try self.clone_tree(new_node.variant.Expr.left);
            new_node.variant.Expr.right = try self.clone_tree(new_node.variant.Expr.right);
        }

        if (new_node.variant == .FuncCall) {
            const call = &new_node.variant.FuncCall;
            call.params = try self.clone_params(call.params);
            call.derivatives = try self.node_allocator.allocator.dupe(Derivative, call.derivatives);
        }
        return new_node;
    }

    pub fn clone_params(self: *Self, params: []const *Node) Allocator.Error![]*Node {
        const copies = try self.node_allocator.allocator.alloc(*Node, params.len);
        for (params, copies) |param, *copy| {
            copy.* = try self.clone_tree(param);
        }
        return copies;
    }

    pub fn token_to_str(self: Self, token: tokenizer.Token) []const u8 {
        return self.code[token.start..token.end];
    }
};
