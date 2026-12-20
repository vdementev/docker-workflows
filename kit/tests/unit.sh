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

test_bad_level() {
  local rc=0
  "$KIT/cflags.sh" v4 c >/dev/null 2>&1 || rc=$?
  [ "$rc" = 1 ] || return 1
  rc=0
  "$KIT/cflags.sh" x ld >/dev/null 2>&1 || rc=$?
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

nginx_build() {
  env -i PATH="$PATH" KIT_ARCH=amd64 COMPILER=gcc "$@" bash "$KIT/nginx-build.sh" "${PRODUCT:-nginx}" 2>&1
}

test_nginx_build_bad_product() {
  local rc=0
  PRODUCT=apache nginx_build >/dev/null || rc=$?
  [ "$rc" = 1 ]
}

test_nginx_build_needs_version() {
  grep -q 'VERSION is required' < <(nginx_build TARBALL_URL=file:///x TARBALL_SHA256="$(printf 'a%.0s' {1..64})")
}

test_nginx_build_bad_sha() {
  grep -q 'TARBALL_SHA256 must be 64' < <(nginx_build VERSION=1 TARBALL_URL=file:///x TARBALL_SHA256=abc)
}

test_nginx_build_bad_uarch() {
  grep -q 'UARCH must be' < <(nginx_build VERSION=1 TARBALL_URL=file:///x TARBALL_SHA256="$(printf 'a%.0s' {1..64})" UARCH=v4)
}

test_nginx_build_v3_needs_gate_image() {
  grep -q 'ISA_GATE_IMAGE is required' < <(nginx_build VERSION=1 TARBALL_URL=file:///x TARBALL_SHA256="$(printf 'a%.0s' {1..64})" UARCH=v3)
}

T="$(mktemp -d "${TMPDIR:-/tmp}/kit-XXXXXX")"
trap 'rm -rf "$T"' EXIT
GIT=(git -c core.fsmonitor=false -c user.name=t -c user.email=t@t -c commit.gpgsign=false)

mk_dw() {
  rm -rf "$T/dw" "$T/repo"
  mkdir -p "$T/dw" "$T/repo"
  cp -R "$KIT" "$T/dw/kit"
  git -C "$T/dw" init -q -b main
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

test_check_nested_kit_dir_scanned() {
  mk_vendored
  mkdir -p "$T/repo/images/kit"
  echo "FROM cgr.dev/chainguard/wolfi-base:latest@sha256:$(printf 'b%.0s' {1..64})" >"$T/repo/images/kit/Dockerfile"
  local out rc=0
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || rc=$?
  [ "$rc" = 1 ] && case "$out" in *images/kit/Dockerfile*) ;; *) return 1 ;; esac
}

test_check_markdown_digest_ignored() {
  mk_vendored
  echo "was cgr.dev/chainguard/wolfi-base:latest@sha256:$(printf 'b%.0s' {1..64})" >"$T/repo/CHANGELOG.md"
  "$KIT/check.sh" "$T/repo" "$T/dw" >/dev/null 2>&1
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

test_check_kit_without_ref_fails() {
  mk_vendored
  rm "$T/repo/kit/KIT_REF"
  local out rc=0
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || rc=$?
  [ "$rc" = 1 ] && case "$out" in *"without kit/KIT_REF"*) ;; *) return 1 ;; esac
}

test_check_only_ref_no_spurious_error() {
  mk_dw
  mkdir -p "$T/repo/kit"
  git -C "$T/dw" rev-parse HEAD >"$T/repo/kit/KIT_REF"
  local out rc=0
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || rc=$?
  [ "$rc" = 1 ] && case "$out" in *"not part of kit"*) return 1 ;; esac
}

test_check_symlink_fails() {
  mk_vendored
  ln -s cflags.sh "$T/repo/kit/link.sh"
  local out rc=0
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || rc=$?
  [ "$rc" = 1 ] && case "$out" in *kit/link.sh*) ;; *) return 1 ;; esac
}

test_check_branch_ref_fails() {
  mk_vendored
  echo main >"$T/repo/kit/KIT_REF"
  local out rc=0
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || rc=$?
  [ "$rc" = 1 ] && case "$out" in *"40-hex"*) ;; *) return 1 ;; esac
}

test_check_unmerged_ref_fails() {
  mk_vendored
  "${GIT[@]}" -C "$T/dw" checkout -q -b side
  echo "# s" >>"$T/dw/kit/cflags.sh"
  "${GIT[@]}" -C "$T/dw" commit -q -am side
  git -C "$T/dw" rev-parse HEAD >"$T/repo/kit/KIT_REF"
  "${GIT[@]}" -C "$T/dw" checkout -q main
  local out rc=0
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || rc=$?
  [ "$rc" = 1 ] && case "$out" in *"not on the kit repo's main"*) ;; *) return 1 ;; esac
}

test_check_ahead_of_v1_warns_differs() {
  mk_dw
  "${GIT[@]}" -C "$T/dw" checkout -q -b other
  echo "# o" >>"$T/dw/kit/cflags.sh"
  "${GIT[@]}" -C "$T/dw" commit -q -am o
  "${GIT[@]}" -C "$T/dw" tag v1
  "${GIT[@]}" -C "$T/dw" checkout -q main
  echo "# b" >>"$T/dw/kit/cflags.sh"
  "${GIT[@]}" -C "$T/dw" commit -q -am b
  "$T/dw/kit/sync.sh" "$T/repo" >/dev/null
  local out
  out="$("$KIT/check.sh" "$T/repo" "$T/dw" 2>&1)" || return 1
  case "$out" in *"::warning::kit differs from v1"*) ;; *) return 1 ;; esac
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

test_sync_off_main_refuses() {
  mk_dw
  "${GIT[@]}" -C "$T/dw" checkout -q -b side
  echo "# s" >>"$T/dw/kit/cflags.sh"
  "${GIT[@]}" -C "$T/dw" commit -q -am side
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

A64="$(printf 'a%.0s' {1..64})"

profile_of() {
  local product="$1"
  shift
  PRODUCT="$product" nginx_build PRINT_PROFILE=1 VERSION=1 TARBALL_URL=file:///x TARBALL_SHA256="$A64" "$@"
}

# line_has LINE CMD...: some output line of CMD equals LINE. msg_has TEXT CMD...: the output contains TEXT.
line_has() {
  local want="$1" out
  shift
  out="$("$@" || true)"
  grep -qxF -- "$want" <<<"$out"
}

msg_has() {
  local want="$1" out
  shift
  out="$("$@" || true)"
  grep -qF -- "$want" <<<"$out"
}

test_nginx_build_bin_default() {
  line_has 'bin=/usr/bin/nginx' profile_of nginx && line_has 'bin=/usr/bin/angie' profile_of angie
}

test_nginx_build_bin_override() {
  line_has 'bin=/opt/nginx/bin/nginx' profile_of nginx CONFIGURE_EXTRA='--user=x --sbin-path=/opt/nginx/bin/nginx'
}

test_nginx_build_refuses_usr_sbin() {
  local out rc=0
  out="$(profile_of angie CONFIGURE_EXTRA=--sbin-path=/usr/sbin/angie)" || rc=$?
  [ "$rc" = 1 ] && grep -q 'symlink to /usr/bin' <<<"$out"
}

test_nginx_build_extra_not_globbed() {
  mkdir -p "$T/glob"
  : >"$T/glob/--with-x=a"
  cd "$T/glob"
  line_has '--with-x=*' profile_of nginx CONFIGURE_EXTRA='--with-x=* --with-y'
}

# Option names of an argument list: path values dropped, `=dynamic` kept.
parity_names() {
  sed -e '/^#/d' -e '/^$/d' -e 's/=dynamic$/@DYN/' -e 's/=.*//' -e 's/@DYN$/=dynamic/' | sort -u
}

parity_check() {
  local product="$1" opt missing=0
  while IFS= read -r opt; do
    grep -qxF "$product|$opt" < <(cut -d'|' -f1,2 "$KIT/tests/parity/drops.txt") && continue
    echo "not in the $product profile and not in drops.txt: $opt" >&2
    missing=1
  done < <(parity_names <"$KIT/tests/parity/$product.args" | comm -23 - <(profile_of "$product" | sed 1d | parity_names))
  [ "$missing" = 0 ]
}

test_parity_nginx() { parity_check nginx; }
test_parity_angie() { parity_check angie; }

test_parity_drops_are_real() {
  local product opt
  while IFS='|' read -r product opt _; do
    case "$product" in '' | '#'*) continue ;; esac
    grep -qxF -- "$opt" < <(parity_names <"$KIT/tests/parity/$product.args") || { echo "stale drop: $product $opt" >&2; return 1; }
  done <"$KIT/tests/parity/drops.txt"
}

test_parity_pcre_jit() {
  line_has --with-pcre-jit profile_of nginx && line_has --with-pcre-jit profile_of angie
}

# A tiny nginx source tarball (file://) carrying only src/core/nginx.h.
mk_src_tarball() {
  mkdir -p "$T/srctree/nginx-9.9.9/src/core"
  printf '#define NGINX_VERSION      "9.9.9"\n' >"$T/srctree/nginx-9.9.9/src/core/nginx.h"
  tar -C "$T/srctree" -cf "$T/nginx.tar" nginx-9.9.9
  SRC_SHA="$(sha256sum "$T/nginx.tar" | cut -d' ' -f1)"
}

src_build() {
  nginx_build TMPDIR="$T" TARBALL_URL="file://$T/nginx.tar" TARBALL_SHA256="$SRC_SHA" "$@"
}

test_nginx_build_sha_mismatch_extracts_nothing() {
  local out rc=0
  mk_src_tarball
  mkdir -p "$T/stub"
  printf '#!/bin/sh\ntouch "%s/tar-ran"\nexit 1\n' "$T" >"$T/stub/tar"
  chmod +x "$T/stub/tar"
  rm -f "$T/tar-ran"
  out="$(env -i PATH="$T/stub:$PATH" KIT_ARCH=amd64 COMPILER=gcc TMPDIR="$T" VERSION=9.9.9 \
    TARBALL_URL="file://$T/nginx.tar" TARBALL_SHA256="$A64" bash "$KIT/nginx-build.sh" nginx 2>&1)" || rc=$?
  [ "$rc" = 1 ] && grep -q 'sha256 mismatch' <<<"$out" && [ ! -e "$T/tar-ran" ]
}

test_nginx_build_version_mismatch() {
  mk_src_tarball
  msg_has 'tarball carries nginx 9.9.9, VERSION says 1.2.3' src_build VERSION=1.2.3
}

test_nginx_build_malformed_module_spec() {
  local out rc=0
  mk_src_tarball
  out="$(src_build VERSION=9.9.9 MODULES='no-equals-sign')" || rc=$?
  [ "$rc" = 1 ] && grep -q 'module spec must be name=url@sha256' <<<"$out" &&
    msg_has 'module spec must be name=url@sha256' src_build VERSION=9.9.9 MODULES="m=file:///x@short"
}

test_nginx_build_module_name_dotdot() {
  mk_src_tarball
  local name
  for name in .. . .hidden a/b; do
    msg_has 'module spec must be name=url@sha256' src_build VERSION=9.9.9 MODULES="$name=file:///x@$A64" || return 1
  done
}

# The license helpers of nginx-build.sh, sourced alone (a full build needs the Wolfi toolchain).
license_env() {
  local fn
  fn="$(sed -n '/^license_files() {/,/^}/p;/^ship_licenses() {/,/^}/p' "$KIT/nginx-build.sh")"
  [ -n "$fn" ] || return 1
  # shellcheck disable=SC1090
  source <(printf 'die() { echo "nginx-build: $*" >&2; return 1; }\n%s\n' "$fn")
}

test_nginx_build_ships_licenses() {
  mkdir -p "$T/lic/core" "$T/lic/mod" "$T/lic/bare"
  echo core >"$T/lic/core/LICENSE"
  echo mod >"$T/lic/mod/COPYING.txt"
  echo notice >"$T/lic/mod/notice"
  echo readme >"$T/lic/bare/README"
  (
    ROOT="$T/lic/root"
    license_env || exit 1
    ship_licenses nginx "$T/lic/core" && ship_licenses brotli "$T/lic/mod" || exit 1
    [ -f "$ROOT/usr/share/licenses/nginx/LICENSE" ] && [ -f "$ROOT/usr/share/licenses/brotli/COPYING.txt" ] &&
      [ -f "$ROOT/usr/share/licenses/brotli/notice" ] || exit 1
    ! out="$(ship_licenses bare "$T/lic/bare" 2>&1)" && grep -q 'no license file.*in bare sources' <<<"$out"
  )
}

test_nginx_build_wires_licenses() {
  # shellcheck disable=SC2016
  grep -q '^ship_licenses "\$PRODUCT" "\$SRC"$' "$KIT/nginx-build.sh" &&
    grep -q 'for name in "\${!MODULE_DIRS\[@\]}"' "$KIT/nginx-build.sh"
}

for t in test_cflags_amd64_baseline test_cflags_amd64_v3 test_cflags_arm64_v3 test_cflags_cxx \
  test_cflags_clang test_ldflags test_bad_args test_bad_level test_digest_format test_fixture_digest_matches \
  test_check_not_vendored test_check_clean test_check_edited_fails test_check_extra_file_fails \
  test_check_missing_file_fails test_check_foreign_digest_fails test_check_family_digest_passes \
  test_check_nested_kit_dir_scanned test_check_markdown_digest_ignored \
  test_check_behind_v1_warns test_check_ahead_of_v1_warns_differs test_check_no_v1_warns \
  test_check_unknown_ref_fails test_check_kit_without_ref_fails test_check_only_ref_no_spurious_error \
  test_check_symlink_fails test_check_branch_ref_fails test_check_unmerged_ref_fails \
  test_sync_dirty_refuses test_sync_off_main_refuses test_sync_contents \
  test_nginx_build_bad_product test_nginx_build_needs_version test_nginx_build_bad_sha \
  test_nginx_build_bad_uarch test_nginx_build_v3_needs_gate_image \
  test_nginx_build_bin_default test_nginx_build_bin_override test_nginx_build_refuses_usr_sbin \
  test_nginx_build_extra_not_globbed test_parity_nginx test_parity_angie test_parity_drops_are_real \
  test_parity_pcre_jit test_nginx_build_sha_mismatch_extracts_nothing test_nginx_build_version_mismatch \
  test_nginx_build_malformed_module_spec test_nginx_build_module_name_dotdot \
  test_nginx_build_ships_licenses test_nginx_build_wires_licenses; do
  rc=0
  "$t" || rc=$?
  check "$t" "$rc"
done

echo "$ok passed, $ko failed"
[ "$ko" = 0 ]
