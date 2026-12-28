# Changelog

## Unreleased

- Add `repeat` for loops that carry values, as blurs need, and `texture_size`.
- Accept a number on the left of a vector in arithmetic and comparisons, such as `f.sub(1.0, color)`.
- Accept a combined bit mask given as a number together with its parameters, such as `3, 16` for `Volatile|Aligned`.
- Read a whole number such as `1` as a float where an operand is a float, as `spirv-dis` writes it.

## 0.1.3 — 2026-12-28

- Assemble names such as `%main`, which `spirv-dis` writes by default, and the former names of instructions and enumerants.
- Read and write constants of the 4, 6, and 8-bit float formats and of bfloat16.
- Name the instructions of OpenCL.std, NonSemantic.DebugPrintf, NonSemantic.Shader.DebugInfo.100, and the AMD sets.
- Update the tables to SPIRV-Headers of December 2026, with 22 more instructions. One unknown instruction stopped the disassembly.
- Write infinity and NaN as `spirv-dis` does.
- Raise an error when a value made in one branch of `if_else` is used where that branch does not lead. The shader was invalid without a warning.
- Assemble the names of GLSL.std.450 instructions in `OpExtInstWithForwardRefsKHR`, which the disassembler writes.

## 0.1.2 — 2026-12-24

- Add `dfdx`, `dfdy`, and `fwidth` for antialiased shapes.
- Add `Value#swizzle`, shorter vectors in `construct`, and scalar literals that apply to every vector component.
- Index arrays and matrices with `member`, by constant or by `:int`/`:uint` value.
- Add `any`, `all`, integer `min`/`max`/`clamp`/`abs`/`sign`, packed-color unpacking, and more GLSL.std.450 operations.
- Read and write `OpSwitch` literals with the type of the selector, including negative and 64-bit values.
- Support 8-bit integer constants, and sign-extend negative 16-bit constants as SPIR-V requires.
- Speed up building and disassembly by looking up enumerants by value.

## 0.1.1 — 2026-09-21

- Add a deterministic shader-output demo image and regeneration task.

## 0.1.0 — 2026-09-11

- Initial release.
