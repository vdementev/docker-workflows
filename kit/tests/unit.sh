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

T="$(mktemp -d "${TMPDIR:-/tmp}/kit-XXXXXX")"
trap 'rm -rf "$T"' EXIT
GIT=(git -c core.fsmonitor=false -c user.name=t -c user.email=t@t -c commit.gpgsign=false)

mk_dw() {
  rm -rf "$T/dw" "$T/repo"
  mkdir -p "$T/dw" "$T/repo"
  cp -R "$KIT" "$T/dw/kit"
  git -C "$T/dw" init -q
  "${GIT[@]}" -C "$T/dw" add -A
  "${GIT[@]}" -C "$T/dw" commit -q -m a
}

mk_vendored() {
  mk_dw
  "$T/dw/kit/sync.sh" "$T/repo" >/dev/null
}

test_check_not_vendored() {
  mk_dw
  local out
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || return 1
  case "$out" in *"not vendored"*) ;; *) return 1 ;; esac
}

test_check_clean() {
  mk_vendored
  "${GIT[@]}" -C "$T/dw" tag v1
  local out
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || return 1
  case "$out" in *"::warning::"*) return 1 ;; esac
}

test_check_edited_fails() {
  mk_vendored
  echo "# x" >>"$T/repo/kit/cflags.sh"
  local out rc=0
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || rc=$?
  [ "$rc" = 1 ] && case "$out" in *kit/cflags.sh*) ;; *) return 1 ;; esac
}

test_check_extra_file_fails() {
  mk_vendored
  echo x >"$T/repo/kit/extra.sh"
  local out rc=0
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || rc=$?
  [ "$rc" = 1 ] && case "$out" in *kit/extra.sh*) ;; *) return 1 ;; esac
}

test_check_missing_file_fails() {
  mk_vendored
  rm "$T/repo/kit/arch.sh"
  local rc=0
  "$KIT/check.sh" "$T/repo" "$T/dw" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 1 ]
}

test_check_foreign_digest_fails() {
  mk_vendored
  echo "FROM cgr.dev/chainguard/wolfi-base:latest@sha256:$(printf 'b%.0s' {1..64})" >"$T/repo/Dockerfile"
  local out rc=0
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || rc=$?
  [ "$rc" = 1 ] && case "$out" in *Dockerfile*) ;; *) return 1 ;; esac
}

test_check_family_digest_passes() {
  mk_vendored
  echo "FROM $(cat "$KIT/wolfi-base.digest")" >"$T/repo/Dockerfile"
  "$KIT/check.sh" "$T/repo" "$T/dw" >/dev/null 2>&1
}

test_check_behind_v1_warns() {
  mk_vendored
  echo "# b" >>"$T/dw/kit/cflags.sh"
  "${GIT[@]}" -C "$T/dw" commit -q -am b
  "${GIT[@]}" -C "$T/dw" tag v1
  local out
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || return 1
  case "$out" in *"::warning::kit is behind v1"*) ;; *) return 1 ;; esac
}

test_check_no_v1_warns() {
  mk_vendored
  local out
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || return 1
  case "$out" in *"::warning::kit: v1 not found"*) ;; *) return 1 ;; esac
}

test_check_unknown_ref_fails() {
  mk_vendored
  echo 0000000000000000000000000000000000000000 >"$T/repo/kit/KIT_REF"
  local rc=0
  "$KIT/check.sh" "$T/repo" "$T/dw" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 1 ]
}

test_sync_dirty_refuses() {
  mk_dw
  echo "# x" >>"$T/dw/kit/cflags.sh"
  local rc=0
  "$T/dw/kit/sync.sh" "$T/repo" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 1 ]
}

test_sync_contents() {
  mk_dw
  mkdir -p "$T/repo/kit"
  echo stale >"$T/repo/kit/stale.sh"
  "$T/dw/kit/sync.sh" "$T/repo" >/dev/null || return 1
  [ ! -e "$T/repo/kit/stale.sh" ] && [ ! -e "$T/repo/kit/tests" ] && [ -f "$T/repo/kit/cflags.sh" ] &&
    [ "$(cat "$T/repo/kit/KIT_REF")" = "$(git -C "$T/dw" rev-parse HEAD)" ]
}

for t in test_cflags_amd64_baseline test_cflags_amd64_v3 test_cflags_arm64_v3 test_cflags_cxx \
  test_cflags_clang test_ldflags test_bad_args test_digest_format test_fixture_digest_matches \
  test_check_not_vendored test_check_clean test_check_edited_fails test_check_extra_file_fails \
  test_check_missing_file_fails test_check_foreign_digest_fails test_check_family_digest_passes \
  test_check_behind_v1_warns test_check_no_v1_warns test_check_unknown_ref_fails \
  test_sync_dirty_refuses test_sync_contents; do
  rc=0
  "$t" || rc=$?
  check "$t" "$rc"
done

echo "$ok passed, $ko failed"
[ "$ko" = 0 ]
