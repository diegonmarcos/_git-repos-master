#!/usr/bin/env bash
# deploy-all.sh writes into many repos: it holds each one's agents.lock for the whole run, in one order. Kept under engine/ so it is
# not copied into the child mirror. flock; no network.
set -uo pipefail
SOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB="$(mktemp)"
{ grep '^common_dir() ' "$SOT/deploy-all.sh"; sed -n '/^# >>> agents-lock$/,/^# <<< agents-lock$/p' "$SOT/deploy-all.sh"; } > "$LIB"
FAILURES=0
ok()   { printf 'ok     %s\n' "$1"; }
fail() { printf 'FAIL   %s\n' "$1"; FAILURES=$((FAILURES + 1)); }
T="$(mktemp -d)"; trap 'rm -rf "$T" "$LIB"' EXIT
git init -q "$T/a"; git init -q "$T/b"   # common_dir asks git where each repo's lock lives
# a stand-in run: lock, mark start, work, mark end. $@ = repos in the order given
printf '%s\n' '. "$LIB"' 'agents_lock "$@" || exit 1' 'echo start >> "$LOG"; sleep 1; echo end >> "$LOG"' > "$T/run.sh"
export LIB LOG="$T/log"
timeout 30 bash "$T/run.sh" "$T/a" "$T/b" & one=$!; timeout 30 bash "$T/run.sh" "$T/b" "$T/a" & two=$!
wait "$one"; r1=$?; wait "$two"; r2=$?
{ [ "$r1$r2" = 00 ] && [ "$(tr '\n' ' ' < "$LOG")" = "start end start end " ]; } && ok "two concurrent runs serialise, whatever order they name the repos in (no deadlock)" || fail "rc=$r1/$r2 $(tr '\n' ' ' < "$LOG")"
: > "$LOG"
LOCK_WAIT=5 timeout 20 flock "$T/a/.git/agents.lock" bash "$T/run.sh" "$T/a" "$T/b"; rc=$?
{ [ "$rc" -eq 0 ] && [ "$(wc -l < "$LOG")" -eq 2 ]; } && ok "a caller holding one of the locks is not asked for it again" || fail "nested flock: rc=$rc"
: > "$LOG"
flock -o "$T/b/.git/agents.lock" sleep 60 & holder=$!   # -o: killing flock releases it
while flock -n "$T/b/.git/agents.lock" true; do sleep 0.1; done   # until the holder really holds it
LOCK_WAIT=1 bash "$T/run.sh" "$T/a" "$T/b" 2>/dev/null; rc=$?; kill "$holder"; wait
{ [ "$rc" -ne 0 ] && [ ! -s "$LOG" ]; } && ok "one lock held elsewhere past the wait fails the run before any work" || fail "ran without a lock: rc=$rc"
D="$SOT/deploy-all.sh"
l="$(grep -n 'agents_lock "${targets\[@\]}"' "$D" | cut -d: -f1)"; w="$(grep -n '^run_engine "\$HOME_REPO"' "$D" | cut -d: -f1)"
{ [ -s "$LIB" ] && [ -n "$l" ] && [ -n "$w" ] && [ "$l" -lt "$w" ]; } && ok "deploy-all locks every target before its first write" || fail "deploy-all writes before it holds the locks"
[ "$FAILURES" -eq 0 ] || exit 1
echo "all ok"
