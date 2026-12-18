const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

const errors = @import("errors.zig");

const INIT_TOK_CAPACITY = 1024;

fn tokenizeErrorToString(err: errors.TokenizeError) []const u8 {
    return switch (err) {
        errors.TokenizeError.NumberHasTwoPeriods => "number has two periods",
        errors.TokenizeError.ExpectedCharacterFoundNothing => "expected character found nothing",
        errors.TokenizeError.UnexpectedCharacter => "unexpected character",
    };
}

const TokenVariants = enum(u8) {
    NewLine,
    LParen,
    RParen,
    Operator,
    Number,
    Identifier,
    Prime,
    Eq,
    Comma,
};

pub const OperatorType = enum {
    const Self = @This();

    Mult,
    Div,
    Add,
    Sub,
    Pow,

    pub fn toChar(self: Self) u8 {
        return switch (self) {
            .Add => '+',
            .Sub => '-',
            .Mult => '*',
            .Div => '/',
            .Pow => '^',
        };
    }

    pub fn write(self: Self, writer: *Writer) !void {
        try writer.writeAll(&[_]u8{self.toChar()});
    }
};

const TokenType = union(TokenVariants) {
    NewLine,
    LParen,
    RParen,
    Operator: OperatorType,
    Number: i64,
    Identifier: []const u8,
    Prime,
    Eq,
    Comma,
};

pub const Token = struct {
    const Self = @This();

    tok_type: TokenType,
    start: usize,
    end: usize,

    pub fn init(tokType: TokenType, pos: usize) Self {
        return .{
            .tok_type = tokType,
            .start = pos,
            .end = pos + 1,
        };
    }

    pub fn init_range(tokType: TokenType, start: usize, end: usize) Self {
        return .{
            .tok_type = tokType,
            .start = start,
            .end = end,
        };
    }
};

pub fn tokenize(allocator: Allocator, code: []const u8, writer: *Writer) ![]Token {
    var char_util = CharUtil.init(code);
    var tokens = try std.ArrayList(Token).initCapacity(allocator, INIT_TOK_CAPACITY);

    while (char_util.has_next()) {
        const token = parse_next_token(&char_util) catch |e| {
            return char_util.log_error(e, writer);
        };
        if (token) |t| {
            try tokens.append(allocator, t);
        }
    }

    return tokens.items;
}

fn parse_next_token(char_util: *CharUtil) errors.TokenizeError!?Token {
    const pos = char_util.index;
    const char = try char_util.take();
    return switch (char) {
        ' ' => null,
        '\n' => Token.init(.{ .NewLine = {} }, pos),
        '(' => Token.init(.{ .LParen = {} }, pos),
        ')' => Token.init(.{ .RParen = {} }, pos),
        '+' => Token.init(.{ .Operator = .Add }, pos),
        '*' => Token.init(.{ .Operator = .Mult }, pos),
        '/' => Token.init(.{ .Operator = .Div }, pos),
        '^' => Token.init(.{ .Operator = .Pow }, pos),
        '\'' => Token.init(.{ .Prime = {} }, pos),
        '=' => Token.init(.{ .Eq = {} }, pos),
        '-' => {
            const next = try char_util.peak();
            if (std.ascii.isDigit(next)) {
                const data = try parseNumber(char_util);
                return Token.init_range(.{
                    .Number = -data.value,
                }, pos, pos + data.length - 1);
            }

            return Token.init(.{
                .Operator = .Sub,
            }, pos);
        },
        else => {
            if (std.ascii.isDigit(char)) {
                char_util.return_char();
                const data = try parseNumber(char_util);
                return Token.init_range(.{
                    .Number = data.value,
                }, pos, pos + data.length - 1);
            }

            if (std.ascii.isAlphabetic(char)) {
                var current = char;
                const start = char_util.index - 1;

                a: {
                    while (std.ascii.isAlphabetic(current)) {
                        if (!char_util.has_next()) break :a;
                        current = try char_util.take();
                    }
                    char_util.return_char();
                }

                const end = char_util.index;
                const chars = char_util.chars[start..end];
                return Token.init_range(.{ .Identifier = chars }, start, end);
            }

            return errors.TokenizeError.UnexpectedCharacter;
        },
    };
}

const ParsedNumber = struct {
    value: i64,
    length: usize,
};

fn parseNumber(charUtil: *CharUtil) !ParsedNumber {
    var data: i64 = 0;
    var length: usize = 0;

    var char = try charUtil.take();
    var found_period = false;
    while (std.ascii.isDigit(char) or char == '.') {
        if (char == '.') {
            if (found_period) return errors.TokenizeError.NumberHasTwoPeriods;
            found_period = true;
        }

        const char_data = char - '0';
        data *= 10;
        data += char_data;
        length += 1;

        char = try charUtil.take();
    }

    charUtil.return_char();

    return .{
        .value = data,
        .length = length,
    };
}

const CharUtil = struct {
    const Self = @This();

    index: usize,
    chars: []const u8,

    pub fn init(chars: []const u8) Self {
        return Self{
            .index = 0,
            .chars = chars,
        };
    }

    pub fn getSlice(self: Self) []const u8 {
        return self.chars[self.index..];
    }

    pub fn has_next(self: Self) bool {
        return self.index < self.chars.len;
    }

    pub fn advance(self: *Self, amount: usize) !void {
        if (self.index + amount > self.chars.len) {
            return errors.TokenizeError.ExpectedCharacterFoundNothing;
        }

        self.index += amount;
    }

    pub fn take(self: *Self) !u8 {
        if (self.index == self.chars.len) {
            return errors.TokenizeError.ExpectedCharacterFoundNothing;
        }

        const char = self.chars[self.index];
        self.index += 1;
        return char;
    }

    pub fn peak(self: Self) !u8 {
        if (self.index >= self.chars.len) {
            return errors.TokenizeError.ExpectedCharacterFoundNothing;
        }

        return self.chars[self.index];
    }

    pub fn return_char(self: *Self) void {
        self.index -= 1;
    }

    pub fn getChars(self: Self) []const u8 {
        return self.chars;
    }

    pub fn log_error(self: *Self, err: errors.TokenizeError, writer: *Writer) errors.TokenizeError {
        const err_str = tokenizeErrorToString(err);

        const index = self.index - 1;
        const bounds = get_line_bounds(self.chars, index);
        const char_index = index - bounds.start;
        const line = self.chars[bounds.start..bounds.end];

        writer.writeAll("Error: ") catch {};
        writer.writeAll(err_str) catch {};
        writer.writeAll("\n") catch {};
        writer.writeAll(line) catch {};
        writer.writeAll("\n") catch {};

        var i: usize = 0;
        while (i < char_index) : (i += 1) {
            writer.writeAll(" ") catch {};
        }

        writer.writeAll("^\n") catch {};

        return err;
    }
};

const LineBounds = struct {
    start: usize,
    end: usize,
};

fn get_line_bounds(chars: []const u8, index: usize) LineBounds {
    var line_start: usize = 0;
    var line_end: usize = 0;

    for (chars, 0..) |char, char_index| {
        if (char == '\n') {
            if (char_index < index) {
                line_start = char_index + 1;
            } else {
                line_end = char_index;

                return .{
                    .start = line_start,
                    .end = line_end,
                };
            }
        }
    }

    if (line_end < line_start) line_end = chars.len;

    return .{
        .start = line_start,
        .end = line_end,
    };
}

const TokenPosition = struct {
    index: usize,
    current_line: usize,
};

pub const TokenUtil = struct {
    const Self = @This();

    pos: TokenPosition,
    tokens: []Token,

    pub fn init(tokens: []Token) Self {
        return Self{
            .pos = .{
                .index = 0,
                .current_line = 0,
            },
            .tokens = tokens,
        };
    }

    pub fn reset(self: *Self) void {
        self.pos = .{
            .index = 0,
            .current_line = 0,
        };
    }

    pub fn take(self: *Self) !Token {
        const res = try self.take_fixed();

        if (res.tok_type == .NewLine) {
            return try self.take();
        }

        return res;
    }

    pub fn take_fixed(self: *Self) !Token {
        if (self.pos.index >= self.tokens.len) {
            self.pos.index = self.tokens.len - 1;
            return errors.TokenError.ExpectedTokenFoundNothing;
        }

        const res = self.tokens[self.pos.index];
        self.pos.index += 1;

        if (res.tok_type == .NewLine) {
            self.pos.current_line += 1;
        }

        return res;
    }

    pub fn peak_fixed(self: Self) !Token {
        if (self.pos.index >= self.tokens.len) {
            return errors.TokenError.ExpectedTokenFoundNothing;
        }

        return self.tokens[self.pos.index];
    }

    pub fn peak(self: *Self) !Token {
        const res = try self.peak_fixed();

        if (res.tok_type == .NewLine) {
            self.pos.index += 1;
            self.pos.current_line += 1;

            const newRes = self.peak();

            self.pos.index -= 1;
            self.pos.current_line -= 1;

            return newRes;
        }

        return res;
    }

    pub fn return_token(self: *Self) void {
        self.pos.index -= 1;
        while (self.tokens[self.pos.index].tok_type == .NewLine) : (self.pos.index -= 1) {}
    }

    pub fn expect_token(self: *Self, tokenType: TokenType) !void {
        const token = try self.take();
        if (std.meta.activeTag(token.tok_type) != std.meta.activeTag(tokenType)) {
            return errors.TokenError.UnexpectedToken;
        }
    }

    pub fn has_next(self: *Self) bool {
        _ = self.peak() catch {
            return false;
        };

        return true;
    }

    pub fn reset_to(self: *Self, pos: TokenPosition) void {
        self.pos = pos;
    }
};
