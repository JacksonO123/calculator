const std = @import("std");
const Allocator = std.mem.Allocator;
const builtin = @import("builtin");

const constants = @import("constants.zig");
const Context = @import("context.zig").Context;
const log_mod = @import("logger.zig");
const parser = @import("parser.zig");
const tokenizer = @import("tokenizer.zig");
const TokenUtil = tokenizer.TokenUtil;
const utils = @import("utils.zig");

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

    var context = Context.init(&token_util, &logger_util);

    const tree = try parser.parse(init.arena.allocator(), &context, writer);
    const simple = try tree.simplify(init.arena.allocator());

    try tree.write(writer);
    try writer.writeAll("\n");

    try simple.write(writer);
    try writer.writeAll("\n");
    try writer.flush();
}

fn read_relative_file(allocator: Allocator, io: std.Io, path: []const u8) ![]const u8 {
    return try std.Io.Dir.readFileAlloc(std.Io.Dir.cwd(), io, path, allocator, .unlimited);
}
