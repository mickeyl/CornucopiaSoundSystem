# libresidfp in this target

`libresidfp/` is a copy of https://github.com/libsidplayfp/libresidfp at tag
`v1.3.0`, commit `5393471a02a505ff43aa710148b2d35289b72c31`, licensed
GPL-2.0-or-later (`libresidfp/COPYING`, authors in `libresidfp/AUTHORS`).

Copied without change: `src/`, `COPYING`, `AUTHORS`, `README.md`, `NEWS.md`.
Left out: the autotools build, `m4/`, `docs/` and `tests/`.

Written for this project:

- `generated/siddefs-fp.h` and `generated/residfp/sidversion.h` are what
  upstream's `configure` makes from `src/siddefs-fp.h.in` and
  `src/residfp/sidversion.h.in`, with these values: branch hints on,
  `__builtin_expect` available, inlining on, version 1.3.0.
- `include/CResidfp.h` and `CResidfp.cpp` are the C interface Swift calls.

`Package.swift` does not compile `src/resample/test.cpp`, a stand-alone test
program.

## Updating

1. Replace `libresidfp/src` and the four top-level files with the new tag's.
2. Compare the two `.in` templates with the generated headers and carry over
   any change, including the version numbers.
3. Update tag and commit above, in `THIRD_PARTY_NOTICES.md` and in
   `SID_TARGET_PLAN.md`.
4. Run `swift test --filter 'Residfp'`. The chip's output may change between
   releases; the tests check properties, not sample values.
