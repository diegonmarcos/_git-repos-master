#!/usr/bin/env bash
# #2380 deploy-all.sh exits 3 and changes nothing when its source checkout is behind origin/main. Fixture repos, no network.
set -uo pipefail
SOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILURES=0
ok()   { printf 'ok     %s\n' "$1"; }
fail() { printf 'FAIL   %s\n' "$1"; FAILURES=$((FAILURES + 1)); }
T="$(mktemp -d)"; trap 'rm -rf "${T:?}"' EXIT
g() { git -c user.name=t -c user.email=t@t "$@"; }
git init -q --bare -b main "$T/origin.git"
git init -q -b main "$T/up"
mkdir -p "$T/up/0_claude-sot"
cp "$SOT/deploy-all.sh" "$SOT/mirror-repos.txt" "$T/up/0_claude-sot/"
g -C "$T/up" add 0_claude-sot; g -C "$T/up" commit -qm one; g -C "$T/up" push -q "$T/origin.git" main
git clone -q "$T/origin.git" "$T/src"
run() { BASE="$T/none" NO_PUSH=1 LOCK_WAIT=5 timeout 60 bash "${1:-$T/src/0_claude-sot/deploy-all.sh}" "${@:2}" > "$T/out" 2>&1; echo $?; }
state() { echo "$(git -C "$T/src" rev-parse HEAD) $(git -C "$T/src" status --porcelain | wc -l)"; }

[ "$(run "" --check)" != 3 ] && ok "a current source is not refused" || fail "current source refused: $(cat "$T/out")"
echo x > "$T/up/new"; g -C "$T/up" add new; g -C "$T/up" commit -qm two; g -C "$T/up" push -q "$T/origin.git" main
before="$(state)"
for mode in "" --check --check-child; do
  rc="$(run "" $mode)"
  { [ "$rc" = 3 ] && grep -q '1 commit(s) behind origin/main' "$T/out" && [ "$(state)" = "$before" ]; } \
    && ok "a source behind origin/main is refused, nothing changed (mode '${mode:-write}')" || fail "mode '${mode:-write}': rc=$rc $(cat "$T/out")"
done
grep -v '^source_current || exit 3$' "$SOT/deploy-all.sh" > "$T/src/0_claude-sot/mutant.sh"
rc="$(run "$T/src/0_claude-sot/mutant.sh" --check)"
[ "$rc" != 3 ] && ok "mutant 'the refusal not called' is red" || fail "mutant survived: rc=$rc"
git -C "$T/src" merge -q --ff-only origin/main
[ "$(run "" --check)" != 3 ] && ok "after merging origin/main it runs again" || fail "still refused: $(cat "$T/out")"
[ "$FAILURES" -eq 0 ] || exit 1
echo "all ok"
