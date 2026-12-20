#!/usr/bin/env bash
# Docker tests for the image audits. Needs Docker, a static qemu-x86_64 and, on the
# host, readelf, objdump and file. Builds the fixture and removes its images on exit.
set -uo pipefail
KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARCH="$("$KIT/arch.sh")"
ok=0
ko=0
OUT="$(mktemp)"
BUILT=()

cleanup() {
  [ "${#BUILT[@]}" -eq 0 ] || docker rmi -f "${BUILT[@]}" >/dev/null 2>&1
  rm -f "$OUT" "$OUT.build"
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

for spec in good:baseline bad:baseline pkg-only:baseline suid:baseline; do
  build "${spec%%:*}" "${spec##*:}" || { echo "build failed: $spec"; exit 1; }
done
tests=(test_good_baseline_audit test_bad_audit_fails test_pkg_only_passes test_suid_fails
  test_audit_missing_path_fails test_harden_no_su_applets)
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
