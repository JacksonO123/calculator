const std = @import("std");
const logger = @import("logger.zig");
const tokenizer = @import("tokenizer.zig");
const utils = @import("utils.zig");
const TokenUtil = tokenizer.TokenUtil;
const Writer = std.Io.Writer;

const LineBounds = struct {
    start: usize,
    end: usize,
};

const SurroundingBounds = struct {
    before: LineBounds,
    after: LineBounds,
};

pub const Logger = struct {
    const Self = @This();

    tokens: *TokenUtil,
    code: []const u8,

    pub fn init(tokens: *TokenUtil, code: []const u8) Self {
        return Self{
            .tokens = tokens,
            .code = code,
        };
    }

    pub fn logError(self: *Self, err: anyerror, writer: *Writer) anyerror {
        const err_str = @errorName(err);
        const num_surrounding_lines = 1;
        const context_block = find_surrounding_lines(
            self.code,
            self.tokens.pos.current_line,
            num_surrounding_lines,
        );
        const before_lines = self.code[context_block.before.start..context_block.before.end];
        const after_lines = self.code[context_block.after.start..context_block.after.end];

        const line_bounds = find_line_bounds(self.code, self.tokens.pos.current_line);
        const line = self.code[line_bounds.start..line_bounds.end];

        const start_offset = get_start_offset(
            self.tokens.tokens[self.tokens.pos.index].start,
            self.code,
        );

        try writer.writeAll("Error: ");
        try writer.writeAll(err_str);
        try writer.writeByte('\n');

        if (before_lines.len > 0) {
            try writer.writeAll(before_lines);
            try writer.writeByte('\n');
        }

        try writer.writeAll(line);
        try writer.writeByte('\n');

        var i: usize = 0;
        while (i < start_offset) : (i += 1) {
            try writer.writeByte(' ');
        }
        try writer.writeAll(&[_]u8{ '^', '\n' });

        if (after_lines.len > 0) {
            try writer.writeAll(after_lines);
            try writer.writeByte('\n');
        }

        return err;
    }
};

fn get_start_offset(loc: usize, code: []const u8) usize {
    var offset: usize = 0;

    for (code, 0..) |char, index| {
        if (index == loc) return offset;
        if (char == '\n') {
            offset = 0;
        } else {
            offset += 1;
        }
    }

    return offset;
}

fn find_surrounding_lines(code: []const u8, line: usize, numSurroundingLines: usize) SurroundingBounds {
    var surrounding_before = numSurroundingLines;

    if (line < numSurroundingLines) {
        surrounding_before = line;
    }

    var current_line: usize = 0;
    var before_start: ?usize = null;
    var before_end: usize = 0;
    var after_start: ?usize = null;
    var after_end: usize = 0;

    for (code, 0..) |char, index| {
        if (index == code.len - 1) {
            after_end = index;
            break;
        }

        if (current_line + surrounding_before + 1 == line and before_start == null) {
            before_start = index;
        } else if (current_line + 1 == line and char == '\n') {
            before_end = index;
        } else if (current_line == line + 1 and after_start == null) {
            after_start = index;
        } else if (line + numSurroundingLines == current_line and char == '\n') {
            after_end = index;
            break;
        }

        if (char == '\n') current_line += 1;
    }

    if (before_start != null) {
        while (code[before_start.?] == '\n') before_start = before_start.? + 1;
    }

    if (after_start) |start| {
        while (code[after_start.?] == '\n') after_start = after_start.? + 1;

        if (start + 1 == after_end) {
            after_end = start;
        }
    }

    return .{
        .before = .{
            .start = if (before_start) |start| start else 0,
            .end = before_end,
        },
        .after = .{
            .start = if (after_start) |start| start else 0,
            .end = if (after_start == null) 0 else after_end,
        },
    };
}

fn find_line_bounds(code: []const u8, line: usize) LineBounds {
    var start: ?usize = null;
    var end: usize = 0;
    var current_line: usize = 0;

    for (code, 0..) |char, index| {
        if (index == code.len - 1) {
            end = index;
            break;
        }

        if (current_line == line) {
            if (start == null) {
                start = index;
            } else if (char == '\n') {
                end = index;
                break;
            }
        }

        if (char == '\n') current_line += 1;
    }

    return .{
        .start = if (start) |s| s else 0,
        .end = end,
    };
}
