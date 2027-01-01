# Calculator

A general purpose calculator that can do calculus.

This calculator will be able to do basic math, differentiate, integrate, and possibly simplify functions

By _Jackson Otto_

## Build and test

Use Zig 0.16.0. The default build does not require LLVM.

```sh
zig build
zig build test
zig build run -- input/test.txt
```

### Optional LLVM build

Install LLVM 18 with its development headers, shared library and native backend.
The build uses `llvm-config` from your PATH. To select a specific installation,
pass `-Dllvm-config=/absolute/path/to/llvm-config` with `-Dllvm=true`.

```sh
zig build -Dllvm=true
zig build test -Dllvm=true
```

The LLVM test checks that the linked library and headers have the same version.
This option currently adds the LLVM dependency. The calculator still runs the
symbolic commands. The LLVM build requires a native target and has been tested
on Apple silicon with LLVM 18.1.8.
