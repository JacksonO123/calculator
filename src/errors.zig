const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

pub const ParserError = error{
    UnexpectedToken,
    DivideByZero,
    UnexpectedEqInExpr,
    UnexpectedPrimeInExpr,
    UnexpectedBraceInExpr,
    UnexpectedColonInExpr,
    ExpectedExprBeforeSemicolon,
    ExpectedIdentifierForParamName,
    UnexpectedCommaInExpr,
    ExpectedIdentifierForBaseCondition,
} || Allocator.Error || TokenError || Writer.Error;

pub const ScanError = error{
    IdentExpectedToBeFunctionUsage,
    IdentExpectedToBeValueUsage,
    FunctionNotFound,
    UnexpectedUndefinedFunction,
    UnresolvedCallTarget,
    UnexpectedUndefinedVar,
    MissingBaseCondition,
    IncompleteBaseCondition,
    DuplicateBaseParameter,
    BaseConditionIdentIsNotParam,
    BaseConditionInputExprCannotContainItsOwnFunction,
    BaseConditionResultExprCannotContainItsOwnFunction,
    DetectedNonConstrainableRecursiveFunction,
    FunctionCallParamCountMismatch,
    NoDerivativeParameter,
    ExpectedDerivativeParameter,
    UnknownDerivativeParameter,
    DerivativeParameterMustBeNumeric,
} || Allocator.Error;

pub const TokenizeError = error{
    NumberOutOfRange,
    ExpectedCharacterFoundNothing,
    UnexpectedCharacter,
};

pub const TokenError = error{
    ExpectedTokenFoundNothing,
    UnexpectedToken,
};
