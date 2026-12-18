const std = @import("std");
const Allocator = std.mem.Allocator;

const logMod = @import("logger.zig");
const NodeAllocator = @import("NodeAllocator.zig");
const parser = @import("parser.zig");
const tokenizer = @import("tokenizer.zig");
const Node = @import("node.zig").Node;
const FunctionRegistry = @import("FunctionRegistry.zig");
const AstStatement = @import("ast.zig").AstStatement;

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

    fn deinit_tree(self: *Self, node: *Node) void {
        if (node.* == .Expr) {
            self.deinit_tree(node.Expr.left);
            self.deinit_tree(node.Expr.right);
        }

        self.node_allocator.free_node(node);
    }

    pub fn cloneTree(self: *Self, node: *Node) !*Node {
        const new_node = try self.node_allocator.new_node(node.*);
        if (new_node.* == .Expr) {
            new_node.Expr.left = try self.cloneTree(new_node.Expr.left);
            new_node.Expr.right = try self.cloneTree(new_node.Expr.right);
        }
        return new_node;
    }

    pub fn token_to_str(self: Self, token: tokenizer.Token) []const u8 {
        return self.code[token.start..token.end];
    }
};
