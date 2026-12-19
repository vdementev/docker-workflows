# kit

Shared build kit for the image family. Edit only in docker-workflows; image repos run `kit/sync.sh` to vendor it.

| File | Interface |
|---|---|
| `arch.sh` | Prints `amd64` or `arm64`. `KIT_ARCH` overrides it, for tests. |
| `cflags.sh` | `cflags.sh [baseline\|v3] [c\|cxx\|ld]`. Prints compiler flags (`c`, `cxx`) or linker flags (`ld`). `COMPILER=gcc\|clang` selects the compiler. |
| `wolfi-base.digest` | One line: the family Wolfi base reference, pinned by digest. |
| `isa-gate-x86-64-v3.c` | `.preinit_array` gate for v3 executables: exits 127 with a message on a CPU without x86-64-v3. Set the image name with `-DISA_GATE_IMAGE='"name"'`. |
| `tests/unit.sh` | No-Docker unit tests. |
| `harden.sh` | Final-stage hardening, run as root and last: strips setuid/setgid, removes login/privilege/namespace/network busybox applets (only links that point at busybox; `HARDEN_KEEP_APPLETS="a b"` exempts), clears apk cache, docs, `/tmp`. |
| `elf-audit.sh` | `elf-audit.sh IMAGE [PATH...]`. ELF hardening audit; Wolfi-packaged files are reported, not failed. `ELF_AUDIT_PAC_ONLY="<glob>..."` accepts PAC-only landing pads on arm64. |
| `uarch.sh` | `uarch.sh IMAGE baseline\|v3 BINARY [ARGS...]`. Runs under `qemu-x86_64-static -cpu Nehalem`, then natively. `QEMU` overrides the path. |
| `tests/docker.sh` | Docker tests (AMS or CI) over `tests/fixture/Dockerfile`, built with context `kit/`. |
