# kit

Shared build kit for the image family. Edit only in docker-workflows; image repos run `kit/sync.sh` to vendor it.

| File | Interface |
|---|---|
| `arch.sh` | Prints `amd64` or `arm64`. `KIT_ARCH` overrides it, for tests. |
| `cflags.sh` | `cflags.sh [baseline\|v3] [c\|cxx\|ld]`. Prints compiler flags (`c`, `cxx`) or linker flags (`ld`). `COMPILER=gcc\|clang` selects the compiler. |
| `wolfi-base.digest` | One line: the family Wolfi base reference, pinned by digest. |
| `isa-gate-x86-64-v3.c` | `.preinit_array` gate for v3 executables: exits 127 with a message on a CPU without x86-64-v3. Set the image name with `-DISA_GATE_IMAGE='"name"'`. |
| `tests/unit.sh` | No-Docker unit tests. |
