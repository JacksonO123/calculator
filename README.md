# Calculator

A general purpose calculator that can do calculus.

This calculator will be able to do basic math, differentiate, integrate, and possibly simplify functions

By _Jackson Otto_

## Build and test

Use Zig 0.16.0 and LLVM 18 with its development headers, shared library and
native backend. Make sure `llvm-config` on your `PATH` points to LLVM 18.

```sh
zig build
zig build test
zig build run -- input/test.txt
```

If you have several LLVM installations, pass
`-Dllvm-config=/absolute/path/to/llvm-config` to select one.
The test suite checks that the linked library and headers have the same version.

The build targets the host CPU. It has been tested on Apple silicon with LLVM 18.1.8.
