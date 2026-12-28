#!/usr/bin/env bash
# Docker tests for the image audits. Needs Docker, a static qemu-x86_64 and, on the
# host, readelf, objdump and file. Builds the fixture and removes its images on exit.
set -uo pipefail
KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARCH="$("$KIT/arch.sh")"
ok=0
ko=0
OUT="$(mktemp)"
A64_OD="$(mktemp)"
BUILT=()

cleanup() {
  [ "${#BUILT[@]}" -eq 0 ] || docker rmi -f "${BUILT[@]}" >/dev/null 2>&1
  rm -f "$OUT" "$OUT.build" "$A64_OD"
}
trap cleanup EXIT

check() {
  if [ "$2" = 0 ]; then ok=$((ok + 1)); echo "ok   $1"; else ko=$((ko + 1)); echo "FAIL $1"; fi
}

build() {
  local target="$1" uarch="$2"
  docker buildx build --load --network host --pull=false \
    -f "$KIT/tests/fixture/Dockerfile" --target "$target" --build-arg "UARCH=$uarch" \
    -t "kit-fixture:$target-$uarch" "$KIT" >"$OUT.build" 2>&1 || { cat "$OUT.build"; return 1; }
  BUILT+=("kit-fixture:$target-$uarch")
}

test_good_baseline_audit() {
  "$KIT/elf-audit.sh" kit-fixture:good-baseline >"$OUT" 2>&1 || { cat "$OUT"; return 1; }
}

test_bad_audit_fails() {
  ! "$KIT/elf-audit.sh" kit-fixture:bad-baseline >"$OUT" 2>&1 \
    && grep -q 'not-PIE' "$OUT" && grep -q 'no-RELRO' "$OUT"
}

test_pkg_only_passes() {
  "$KIT/elf-audit.sh" kit-fixture:pkg-only-baseline >"$OUT" 2>&1 || { cat "$OUT"; return 1; }
  grep -Eq '[1-9][0-9]* Wolfi-packaged' "$OUT"
}

test_suid_fails() {
  ! "$KIT/elf-audit.sh" kit-fixture:suid-baseline >"$OUT" 2>&1 \
    && grep -q 'setuid/setgid files: 1' "$OUT"
}

test_audit_missing_path_fails() {
  ! "$KIT/elf-audit.sh" kit-fixture:good-baseline /no/such/path >"$OUT" 2>&1 \
    && grep -q 'cannot copy /no/such/path' "$OUT"
}

# llvm-objdump from the fixture, as the host objdump is usually built for x86 alone.
# The audit passes it `-d <file>`.
a64_audit() {
  # shellcheck disable=SC2016 # $2 belongs to the generated wrapper
  printf '#!/bin/sh\nexec docker run --rm --init --label claude.adhoc=1 --network none -v "$2:/f:ro" kit-fixture:a64-tools-baseline llvm-objdump -d /f\n' >"$A64_OD"
  chmod +x "$A64_OD"
  DISASSEMBLER="$A64_OD" "$KIT/elf-audit.sh" kit-fixture:a64-baseline "/usr/local/a64/$1" >"$OUT" 2>&1
}

# a64_passes DIR: the audit reads the one file there and finds nothing.
a64_passes() {
  if a64_audit "$1" && grep -q '1 ELF files, 0 failing' "$OUT"; then return 0; fi
  cat "$OUT"
  return 1
}

test_a64_stripped_without_pads_fails() {
  if ! a64_audit nopads && grep -q '1 ELF files, 1 failing' "$OUT" &&
    grep -q 'no-BTI/PAC(no exports, no landing pads)' "$OUT"; then return 0; fi
  cat "$OUT"
  return 1
}

test_a64_stripped_with_pads_passes() { a64_passes pads; }

test_a64_data_only_passes() { a64_passes data; }

test_uarch_v3_refused() {
  "$KIT/uarch.sh" kit-fixture:good-v3 v3 /usr/local/bin/hello >"$OUT" 2>&1 || { cat "$OUT"; return 1; }
}

test_uarch_baseline_runs() {
  "$KIT/uarch.sh" kit-fixture:good-baseline baseline /usr/local/bin/hello >"$OUT" 2>&1 || { cat "$OUT"; return 1; }
}

test_uarch_detects_missing_gate() {
  ! "$KIT/uarch.sh" kit-fixture:good-baseline v3 /usr/local/bin/hello >"$OUT" 2>&1
}

test_harden_no_su_applets() {
  docker run --rm --init --label claude.adhoc=1 --network none --entrypoint sh kit-fixture:good-baseline \
    -c 'test ! -e /bin/login && test ! -e /bin/mount && test -e /sbin/apk'
}

for spec in good:baseline bad:baseline pkg-only:baseline suid:baseline a64-tools:baseline a64:baseline; do
  build "${spec%%:*}" "${spec##*:}" || { echo "build failed: $spec"; exit 1; }
done
tests=(test_good_baseline_audit test_bad_audit_fails test_pkg_only_passes test_suid_fails
  test_audit_missing_path_fails test_harden_no_su_applets test_a64_stripped_without_pads_fails
  test_a64_stripped_with_pads_passes test_a64_data_only_passes)
if [ "$ARCH" = amd64 ]; then
  build good v3 || { echo "build failed: good:v3"; exit 1; }
  tests+=(test_uarch_baseline_runs test_uarch_detects_missing_gate test_uarch_v3_refused)
fi
for t in "${tests[@]}"; do
  rc=0
  "$t" || rc=$?
  check "$t" "$rc"
done

echo "$ok passed, $ko failed"
[ "$ko" = 0 ]
