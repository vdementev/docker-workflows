# kit

Shared build kit for the image family. Edit only in docker-workflows; image repos run `kit/sync.sh` to vendor it.

| File | Interface |
|---|---|
| `arch.sh` | Prints `amd64` or `arm64`. `KIT_ARCH` overrides it, for tests. |
| `cflags.sh` | `cflags.sh [baseline\|v3] [c\|cxx\|ld]`. Prints compiler flags (`c`, `cxx`) or linker flags (`ld`); any other level or language exits 1. `COMPILER=gcc\|clang` selects the compiler. |
| `wolfi-base.digest` | One line: the family Wolfi base reference, pinned by digest. |
| `isa-gate-x86-64-v3.c` | `.preinit_array` gate for v3 executables: exits 127 with a message on a CPU without x86-64-v3. Set the image name with `-DISA_GATE_IMAGE='"name"'`. |
| `harden.sh` | Final-stage hardening, run as root and last: strips setuid/setgid, removes login/privilege/namespace/network busybox applets (only links that point at busybox; `HARDEN_KEEP_APPLETS="a b"` exempts), clears apk cache, docs, `/tmp`. |
| `elf-audit.sh` | `elf-audit.sh IMAGE [PATH...]`. ELF hardening audit; Wolfi-packaged files are reported, not failed, and an `$ORIGIN` RPATH is allowed. Fails when an explicit `PATH` cannot be copied or no ELF file is found. `ELF_AUDIT_PAC_ONLY="<glob>..."` accepts PAC-only landing pads on arm64. |
| `uarch.sh` | `uarch.sh IMAGE baseline\|v3 BINARY [ARGS...]`. Runs under `qemu-x86_64-static -cpu Nehalem`, then natively. `QEMU` overrides the path. |
| `KIT_REF` | Written by `sync.sh` into the vendoring repo only: the kit commit (40-hex) the copy was taken from. Not part of the kit source. |
| `sync.sh` | `sync.sh REPO_DIR`. Run from a clean docker-workflows checkout whose `HEAD` is on `main`: copies every kit file except `tests/` into `REPO_DIR/kit/`, deletes vendored files no longer in the kit, writes `kit/KIT_REF` (the checkout's `HEAD`). Refuses when `kit/` has uncommitted changes or `HEAD` is not an ancestor of `main`/`origin/main`. |
| `check.sh` | `check.sh REPO_DIR KIT_SRC_DIR`. CI check; `KIT_SRC_DIR` is a docker-workflows clone with `KIT_REF` and `v1`. Skips when `REPO_DIR/kit` is absent; fails when it exists without `kit/KIT_REF`, when `KIT_REF` is not a 40-hex commit on the kit repo's `main`, on vendored files that differ from `KIT_REF` (symlinks included), extra or missing files, and any `wolfi-base@sha256:` pin outside the top-level `kit/` (Markdown files excluded) that is not the family digest. Warns when `KIT_REF` is behind `v1` or differs from it. |
