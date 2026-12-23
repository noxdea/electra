# Changelog

## Unreleased

- Read and write `OpSwitch` literals with the type of the selector, including negative and 64-bit values.
- Support 8-bit integer constants, and sign-extend negative 16-bit constants as SPIR-V requires.
- Speed up building and disassembly by looking up enumerants by value.

## 0.1.1 — 2026-09-21

- Add a deterministic shader-output demo image and regeneration task.

## 0.1.0 — 2026-09-11

- Initial release.
