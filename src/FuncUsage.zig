const Usage = @import("ast.zig").ParamUsage;
const ScanError = @import("errors.zig").ScanError;

// detects signature containing itself (f(f))
fn contains(signature: *Usage, needle: *Usage) bool {
    const root = signature.resolve();
    if (root == needle) return true;
    if (root.* == .function) {
        for (root.function) |*arg| {
            if (contains(&arg.usage, needle)) return true;
        }
    }
    return false;
}

fn bind(variable: *Usage, other: *Usage) ScanError!void {
    if (contains(other, variable)) return error.DetectedNonConstrainableRecursiveFunction;
    variable.* = if (other.* == .unknown) .{ .link = other } else other.*;
}

pub fn unify_usages(expected: *Usage, actual: *Usage) ScanError!void {
    const resolved_expected = expected.resolve();
    const resolved_actual = actual.resolve();

    if (resolved_expected == resolved_actual) {
        return;
    }

    if (resolved_expected.* == .unknown) return bind(resolved_expected, resolved_actual);
    if (resolved_actual.* == .unknown) return bind(resolved_actual, resolved_expected);

    if (resolved_expected.* == .value) {
        if (resolved_actual.* != .value) {
            return error.IdentExpectedToBeValueUsage;
        }
        return;
    }

    if (resolved_actual.* != .function) {
        return error.IdentExpectedToBeFunctionUsage;
    }
    if (resolved_expected.function.len != resolved_actual.function.len) {
        return error.FunctionCallParamCountMismatch;
    }

    for (resolved_expected.function, resolved_actual.function) |*left, *right| {
        try unify_usages(&left.usage, &right.usage);
    }
}
