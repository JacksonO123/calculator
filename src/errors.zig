const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

pub const ParserError = error{
    UnexpectedToken,
    DivideByZero,
    UnexpectedEqInExpr,
    UnexpectedPrimeInExpr,
    ExpectedExprBeforeSemicolon,
    ExpectedIdentifierForParamName,
    UnexpectedCommaInExpr,
} || Allocator.Error || TokenError || Writer.Error;

pub const ScanError = error{
    IdentExpectedToBeFunctionUsage,
    IdentExpectedToBeValueUsage,
};

pub const TokenizeError = error{
    NumberHasTwoPeriods,
    ExpectedCharacterFoundNothing,
    UnexpectedCharacter,
};

pub const TokenError = error{
    ExpectedTokenFoundNothing,
    UnexpectedToken,
};
