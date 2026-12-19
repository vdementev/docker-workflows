#!/usr/bin/env bash
set -euo pipefail
repo="${1:?usage: check.sh REPO_DIR KIT_SRC_DIR}"
src="${2:?usage: check.sh REPO_DIR KIT_SRC_DIR}"

if [ ! -f "$repo/kit/KIT_REF" ]; then
  echo "kit: not vendored, skipping"
  exit 0
fi

ref="$(tr -d '[:space:]' <"$repo/kit/KIT_REF")"
if ! git -C "$src" cat-file -e "$ref^{commit}" 2>/dev/null; then
  echo "::error file=kit/KIT_REF::kit: $ref not found in $src"
  exit 1
fi

fail=0
err() {
  echo "::error file=$1::kit: $2"
  fail=1
}

want="$(git -C "$src" ls-tree -r --name-only "$ref" -- kit/ | grep -v '^kit/tests/')"
have="$(cd "$repo" && find kit -type f ! -path kit/KIT_REF | sort)"

while IFS= read -r f; do
  if [ ! -f "$repo/$f" ]; then
    err "$f" "missing from vendored copy"
  elif ! git -C "$src" show "$ref:$f" | cmp -s - "$repo/$f"; then
    err "$f" "differs from kit at $ref"
  fi
done <<<"$want"

while IFS= read -r f; do
  grep -qxF "$f" <<<"$want" || err "$f" "not part of kit at $ref"
done <<<"$have"

family="$(sed -n 's/.*@\(sha256:[0-9a-f]\{64\}\).*/\1/p' "$repo/kit/wolfi-base.digest" | head -n1)"
while IFS=: read -r file line text; do
  found="$(grep -oE 'wolfi-base[^[:space:]"'"'"']*@sha256:[0-9a-f]{64}' <<<"$text" | sed 's/.*@//')"
  while IFS= read -r d; do
    [ "$d" = "$family" ] || err "${file#"$repo"/}" "line $line pins wolfi-base $d, family is $family"
  done <<<"$found"
done < <(grep -rInE 'wolfi-base[^[:space:]"'"'"']*@sha256:[0-9a-f]{64}' "$repo" --exclude-dir=.git --exclude-dir=kit || true)

[ "$fail" = 0 ] || exit 1

if git -C "$src" rev-parse -q --verify 'v1^{commit}' >/dev/null; then
  git -C "$src" diff --quiet "$ref" v1 -- kit/ || echo "::warning::kit is behind v1"
else
  echo "::warning::kit: v1 not found in $src"
fi
echo "kit: ok"
