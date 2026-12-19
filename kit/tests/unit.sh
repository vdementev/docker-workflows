#!/usr/bin/env bash
set -euo pipefail
KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ok=0
ko=0

check() {
  if [ "$2" = 0 ]; then ok=$((ok + 1)); echo "ok   $1"; else ko=$((ko + 1)); echo "FAIL $1"; fi
}

has() {
  local out="$1" want
  shift
  for want in "$@"; do
    case " $out " in *" $want "*) ;; *) return 1 ;; esac
  done
}

test_cflags_amd64_baseline() {
  local out
  out="$(KIT_ARCH=amd64 COMPILER=gcc "$KIT/cflags.sh" baseline c)" || return 1
  has "$out" -march=x86-64-v2 -mtune=generic -fcf-protection=full -D_FORTIFY_SOURCE=3 -std=gnu17
}

test_cflags_amd64_v3() {
  local out
  out="$(KIT_ARCH=amd64 COMPILER=gcc "$KIT/cflags.sh" v3 c)" || return 1
  has "$out" -march=x86-64-v3
}

test_cflags_arm64_v3() {
  local out
  out="$(KIT_ARCH=arm64 COMPILER=gcc "$KIT/cflags.sh" v3 c)" || return 1
  has "$out" -march=armv9-a -mtune=neoverse-v2 -mbranch-protection=standard
}

test_cflags_cxx() {
  local out
  out="$(KIT_ARCH=amd64 COMPILER=gcc "$KIT/cflags.sh" baseline cxx)" || return 1
  has "$out" -D_GLIBCXX_ASSERTIONS || return 1
  ! has "$out" -std=gnu17
}

test_cflags_clang() {
  local out
  out="$(KIT_ARCH=amd64 COMPILER=clang "$KIT/cflags.sh" baseline c)" || return 1
  ! has "$out" -fzero-init-padding-bits=all
}

test_ldflags() {
  local out
  out="$("$KIT/cflags.sh" baseline ld)" || return 1
  [ "$out" = "-pie -Wl,-z,relro -Wl,-z,now -Wl,-z,noexecstack" ]
}

test_bad_args() {
  local rc=0
  "$KIT/cflags.sh" baseline rust >/dev/null 2>&1 || rc=$?
  [ "$rc" = 1 ]
}

test_digest_format() {
  grep -Eq '^cgr\.dev/chainguard/wolfi-base:latest@sha256:[0-9a-f]{64}$' "$KIT/wolfi-base.digest"
}

test_fixture_digest_matches() {
  local pinned
  pinned="$(sed -n 's/^ARG WOLFI_BASE=//p' "$KIT/tests/fixture/Dockerfile")"
  [ -n "$pinned" ] && [ "$pinned" = "$(cat "$KIT/wolfi-base.digest")" ]
}

for t in test_cflags_amd64_baseline test_cflags_amd64_v3 test_cflags_arm64_v3 test_cflags_cxx \
  test_cflags_clang test_ldflags test_bad_args test_digest_format test_fixture_digest_matches; do
  rc=0
  "$t" || rc=$?
  check "$t" "$rc"
done

echo "$ok passed, $ko failed"
[ "$ko" = 0 ]
