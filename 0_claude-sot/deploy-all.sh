#!/usr/bin/env bash
# deploy-all.sh: THE entry point of the Claude Code dotfiles source of truth.
# SoT = this directory (0_claude-sot/ in _git-repos-master). Owner order 2026-11-25.
#   deploy-all.sh           regenerate this repo's mirrors, sync cloud-u-linux's
#                           da_my-ai/data/claude, then for every repo in mirror-repos.txt
#                           with a clone under $BASE: write the minimal _dotfiles skeleton
#                           when the repo has none, run the engine, restore .mcp.json,
#                           stage the mirror paths only, commit, push origin main; all of
#                           it under the repo's .git/agents.lock, fetch + merge only.
#   deploy-all.sh --check-child   only the cloud-u-linux mirror (see check-child.sh)
#   deploy-all.sh --check   change nothing; exit 1 when any mirror differs from the SoT.
#   Every mode exits 3 when this checkout is behind origin/main (#2380).
# Env: BASE (clone root, default /home/user), MSG (commit subject), NO_PUSH=1 (commit only).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
set -u
SOT="$(cd "$(dirname "$0")" && pwd)"
HOME_REPO="$(cd "$SOT/.." && pwd)"
BASE="${BASE:-$(cd "$HOME_REPO/.." && pwd)}"
ENGINE="$SOT/engine/deploy-dotfiles.sh"
MSG="${MSG:-claude mirrors: source of truth is _git-repos-master/0_claude-sot}"
TRAILER="${TRAILER:-Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_0172rQF2sCRHaeMtr1E7pzQ8}"
CHILD="${CLOUD_U_LINUX_REPO:-$BASE/cloud-u-linux}/da_my-ai/data/claude"
# engine/ and deploy-all.sh only make sense inside the SoT repo: not copied to the child mirror.
# Paths a mirror run may stage (nothing else).
MIRROR_PATHS=(.claude/agents .claude/skills/c3-infra .claude/skills/c3-worker .claude/skills/c3-orchestrate .claude/skills/c3-android .claude/skills/c3-fleet .claude/skills/c3-containers .claude/skills/c3-mail .claude/hooks/c3 .claude/agents-memory .claude/settings.json
  .claude/mcp-auth-headers.sh .claude/mcp-connect.mjs .claude/mcp-optin.json
  _dotfiles/apps/src/claude _dotfiles/apps/dist/dotfiles/claude
  .mcp.json _dotfiles/apps/src/root/mcp.json _dotfiles/apps/dist/dotfiles/root/mcp.json
  _dotfiles/apps/src/root/mcp.optin.json
  4___ASSETS___/4.2.Config/claude 4___ASSETS___/4.2.Config/mcp.json)
# Single owner of the opt-in catalog (_dotfiles/apps/src/root/mcp.optin.json): the cloudy-t-infra deriver
# (derive-mcp-json.ts -> 1_cloud-configs/dist/mcp.optin.json). Never hand-edit the copies; deploy-all copies it.
# .mcp.json and src/root/mcp.json are owned by the engine (router-only render from mcp-policy.json .router).
FLEET_REPO="${FLEET_REPO:-$BASE/cloudy-t-infra}"; FLEET_OPTIN_PATH=1_cloud-configs/dist/mcp.optin.json
owner_optin() { # print the owner's catalog as pushed (origin/main), not a possibly stale working tree
  git -C "$FLEET_REPO" fetch -q origin main >/dev/null 2>&1
  git -C "$FLEET_REPO" show "origin/main:$FLEET_OPTIN_PATH" 2>/dev/null
}
sync_optin() { # <repo>  copy the owner's catalog into the repo (no-op without the owner or src/root)
  [ -d "$FLEET_REPO/.git" ] && [ -d "$1/_dotfiles/apps/src/root" ] || return 0
  [ -f "$1/$FLEET_OPTIN_PATH" ] && return 0   # cloudy-t-infra itself: the dist IS the owner
  local t; t="$(mktemp)"; owner_optin > "$t"
  [ -s "$t" ] && ! cmp -s "$t" "$1/_dotfiles/apps/src/root/mcp.optin.json" && cp "$t" "$1/_dotfiles/apps/src/root/mcp.optin.json"
  rm -f "$t"; return 0
}
# #2110: .mcp.json is a mirror path now (router only, rendered by the engine from mcp-policy.json .router).

# #2380 a source behind origin/main would regenerate every mirror from an old SoT and revert what others pushed: refuse, in
# every mode. An unreachable origin is judged by the last fetched origin/main. Guard: engine/test-deploy-all-stale.sh.
source_current() {
  local n
  git -C "$HOME_REPO" fetch -q origin main >/dev/null 2>&1 || echo "deploy-all: origin not reachable, comparing with the last fetch" >&2
  git -C "$HOME_REPO" rev-parse -q --verify refs/remotes/origin/main >/dev/null 2>&1 || return 0
  n="$(git -C "$HOME_REPO" rev-list --count HEAD..refs/remotes/origin/main)" || return 1
  [ "$n" = 0 ] && return 0
  echo "deploy-all: the source ($HOME_REPO) is $n commit(s) behind origin/main; merge origin/main and run again. Nothing was changed." >&2
  return 1
}
source_current || exit 3

# A worktree's .git is a file: the lock and the identity of a repo are those of its common git dir.
common_dir() { (cd "$1" && cd "$(git rev-parse --git-common-dir)" && pwd -P) 2>/dev/null; }

repos() { # repo dirs, this repo first, then mirror-repos.txt entries with a clone, cloud-u-linux last: its push starts
  # mirror-drift CI, which clones every other repo, so those must already be pushed
  # mirror-repos.txt line: <github-name> [<clone-dir-name>]  (second column only when the
  # local clone keeps an older folder name, e.g. cloudy-u-linux cloud-u-linux)
  echo "$HOME_REPO"
  grep -vE '^\s*(#|$)' "$SOT/mirror-repos.txt" | while read -r name alias _; do
    r="${alias:-${name##*/}}"
    d="$BASE/$r"; [ -e "$d/.git" ] && [ "$(common_dir "$d")" != "$(common_dir "$HOME_REPO")" ] && echo "$d"
  done | awk -v c="${CHILD%/da_my-ai/data/claude}" '$0 == c {l = $0; next} 1; END {if (l != "") print l}'
}

# Paths staged in addition to MIRROR_PATHS for a repo whose skeleton this run created.
BOOT_PATHS=(_dotfiles/apps/src/manifest.json _dotfiles/apps/src/root _dotfiles/apps/dist/dotfiles/root .mcp.json)

bootstrap() { # <repo>  a repo with no _dotfiles/apps/src gets the minimal skeleton (claude + root mcp)
  local src="$1/_dotfiles/apps/src"
  mkdir -p "$src/root" "$src/claude" || return 1   # the engine refreshes src/claude only when the dir exists
  [ -f "$src/manifest.json" ] || cp "$SOT/bootstrap/manifest.json" "$src/manifest.json" || return 1
  for f in mcp.json mcp.optin.json; do
    [ -f "$src/root/$f" ] || cp "$HOME_REPO/_dotfiles/apps/src/root/$f" "$src/root/$f" || return 1
  done
}

# Every repo-scoped settings.json copy, declared once in settings-copies.txt (test-claude-sot.sh reads the same file).
copies() { awk -v f="${1:-}" '!/^[[:space:]]*(#|$)/ && (f == "" || $2 == f) {print $1}' "$SOT/settings-copies.txt"; }
sync_copies() { # <repo>  refresh the copies that exist (never creates one)
  local rel
  while read -r rel; do
    [ -f "$1/$rel" ] && ! cmp -s "$SOT/settings.project.json" "$1/$rel" && cp "$SOT/settings.project.json" "$1/$rel"
  done < <(copies)
  return 0
}
check_copies() { # <repo>...
  local d rel bad=0
  for d in "$@"; do
    while read -r rel; do
      [ ! -f "$d/$rel" ] || cmp -s "$SOT/settings.project.json" "$d/$rel" || { echo "DRIFT $(basename "$d"): $rel differs from settings.project.json"; bad=1; }
    done < <(copies)
  done
  return $bad
}

header() { printf '<!-- GENERATED from _git-repos-master/0_claude-sot, DO NOT EDIT. Edit the source and run `sh 0_claude-sot/deploy-all.sh`. -->\n\n'; }

sync_child() { # cloud-u-linux da_my-ai/data/claude = SoT + README header
  [ -d "$(dirname "$CHILD")" ] || { echo "child: no cloud-u-linux clone, skipped"; return 0; }
  mkdir -p "$CHILD" && find "$CHILD" -mindepth 1 -delete || return 1
  ( cd "$SOT" && tar chf - --exclude=./engine --exclude=./deploy-all.sh --exclude=./README.md . ) | ( cd "$CHILD" && tar xf - ) || return 1
  { header; cat "$SOT/README.md"; } > "$CHILD/README.md"
  sync_engine
  sync_account
}

# cloudy-u-linux also holds the SoT in da_my-account/claude (the my-account canon entry, whose own `manifest` is the only
# file that is not a copy) and a nested da_dtk project with its own dotfile layout (0_apps/src, 0_apps/dist/dotfiles).
# Both are generated from here, never edited (#2132).
ACCOUNT="${CHILD%/da_my-ai/data/claude}/da_my-account/claude"
sync_account() {
  [ -d "$ACCOUNT" ] || return 0
  find "$ACCOUNT" -mindepth 1 ! -name manifest -delete 2>/dev/null
  ( cd "$CHILD" && tar cf - . ) | ( cd "$ACCOUNT" && tar xf - )
}
DTK_PATHS=(da_dtk/.claude da_dtk/0_apps/src/claude da_dtk/0_apps/dist/dotfiles/claude da_dtk/.mcp.json
  da_dtk/0_apps/src/root da_dtk/0_apps/dist/dotfiles/root)
nested_engine() { # <cloud-u-linux repo dir>  the da_dtk project's engine run
  [ -d "$1/da_dtk/0_apps/src" ] || return 0
  ( cd "$1/da_dtk" && CLAUDE_SOT_DIR="$SOT" sh "$ENGINE" 0_apps/src 0_apps/dist/dotfiles . >/dev/null 2>&1 ) || return 1
}

# The engine copy lint-pipeline's CI wrapper (cloudy-t-infra 9_others/src/deploy-dotfiles.sh) runs lives
# in the child too (da_my-ai/engines/dotfiles/deploy-dotfiles.sh): a generated byte copy of engine/.
CHILD_ENGINE="${CHILD%/data/claude}/engines/dotfiles/deploy-dotfiles.sh"
sync_engine() { [ -d "$(dirname "$CHILD_ENGINE")" ] && cp "$ENGINE" "$CHILD_ENGINE"; }

check_child() {
  [ -d "$CHILD" ] || { echo "child: no clone, skipped"; return 0; }
  local bad=0
  diff -rq -x engine -x deploy-all.sh -x README.md "$SOT" "$CHILD" >/dev/null 2>&1 || bad=1
  cmp -s "$CHILD/README.md" <({ header; cat "$SOT/README.md"; }) || bad=1
  [ ! -d "$ACCOUNT" ] || diff -rq -x manifest "$CHILD" "$ACCOUNT" >/dev/null 2>&1 || { echo "DRIFT cloud-u-linux: da_my-account/claude differs from da_my-ai/data/claude"; bad=1; }
  cmp -s "$ENGINE" "$CHILD_ENGINE" || { echo "DRIFT cloud-u-linux: $CHILD_ENGINE differs from engine/deploy-dotfiles.sh"; bad=1; }
  [ $bad = 0 ] || echo "DRIFT cloud-u-linux: da_my-ai/data/claude differs from SoT"
  return $bad
}

if [ "${1:-}" = "--check-child" ]; then check_child && echo "cloud-u-linux mirror: clean"; exit $?; fi
if [ "${1:-}" = "--check" ]; then
  fail=0
  check_child || fail=1
  list=(); while read -r d; do list+=("$d"); done < <(repos)
  "$SOT/check-mirrors.sh" "${list[@]}" || fail=1
  check_copies "${list[@]}" || fail=1
  [ $fail = 0 ] && echo "deploy-all --check: clean" || echo "deploy-all --check: DRIFT"
  exit $fail
fi

# A repo with its own declared dotfile layout (cloud-me-pvt-my-ai: 4___ASSETS___/4.2.Config/layout.json, whose
# gen-dotfiles.sh emits .claude and .mcp.json FROM 4.2.Config/claude and 4.2.Config/mcp.json and whose guard fails
# when the root differs) keeps those two sources equal to what the engine just rendered: the mirror is the
# source there, so the layout guard and the SoT can never disagree.
sync_layout_sources() { # <repo>
  local c="$1/4___ASSETS___/4.2.Config" f
  [ -f "$c/layout.json" ] || return 0
  rm -rf "$c/claude"; mkdir -p "$c/claude"
  while IFS= read -r -d '' f; do
    mkdir -p "$c/claude/$(dirname "${f#.claude/}")"; cp -p "$1/$f" "$c/claude/${f#.claude/}"
  done < <(git -C "$1" ls-files -co --exclude-standard -z -- .claude)
  [ -f "$1/.mcp.json" ] && cp "$1/.mcp.json" "$c/mcp.json"
  return 0
}

# The engine lays .claude/ over what is there, so a hook removed from the SoT would linger in every mirror (#2332): drop what
# the refreshed src/claude no longer holds, in the two trees that are wholly this SoT's.
prune_mirror() { # <repo>
  local d f
  for d in hooks/c3 skills/c3-infra; do
    [ -d "$1/_dotfiles/apps/src/claude/$d" ] && [ -d "$1/.claude/$d" ] || continue
    ( cd "$1/.claude" && find "$d" -type f ) | while IFS= read -r f; do [ -e "$1/_dotfiles/apps/src/claude/$f" ] || rm -f "$1/.claude/$f"; done
  done
}

run_engine() { # <repo>  regenerate the mirrors of one repo from the SoT
  sync_optin "$1"
  ( cd "$1" && CLAUDE_SOT_DIR="$SOT" sh "$ENGINE" _dotfiles/apps/src _dotfiles/apps/dist/dotfiles . >/dev/null 2>&1 ) || return 1
  # #2110: .mcp.json is no longer restored; with mcp-policy.json .router.only it is the router-only render.
  [ "$(jq -r '.router.only // false' "$SOT/mcp-policy.json" 2>/dev/null)" = true ] || git -C "$1" checkout -q -- .mcp.json 2>/dev/null
  prune_mirror "$1"
  sync_layout_sources "$1"
  return 0
}

# The per-repo lock every agent uses (.git/agents.lock), held until unlock_repo. A caller that already holds it
# (deploy-all run inside flock) passes the descriptor down: reuse it. Refuses an open rebase or merge.
LOCK=""; OWN_LOCK=""
lock_repo() { # <repo>
  local f g
  LOCK=""; OWN_LOCK=""; g="$(common_dir "$1")"
  for f in /proc/$$/fd/*; do [ "$f" -ef "$g/agents.lock" ] && LOCK="${f##*/}"; done
  [ -n "$LOCK" ] || { exec {LOCK}>>"$g/agents.lock" && OWN_LOCK=1; } || return 1
  flock -w "${LOCK_WAIT:-300}" "$LOCK" || return 1
  g="$(cd "$1" && cd "$(git rev-parse --git-dir)" && pwd -P)"
  [ ! -e "$g/rebase-merge" ] && [ ! -e "$g/rebase-apply" ] && [ ! -e "$g/MERGE_HEAD" ]
}
unlock_repo() { [ -z "$OWN_LOCK" ] || exec {LOCK}>&-; OWN_LOCK=""; }
update_repo() { # <repo>  fetch + merge; a conflicting merge is aborted (1). An unreachable origin is left to the push.
  git -C "$1" fetch -q origin main >/dev/null 2>&1 || return 0
  git -C "$1" merge -q --no-edit FETCH_HEAD >/dev/null 2>&1 && return 0
  git -C "$1" merge --abort >/dev/null 2>&1; return 1
}

# >>> agents-lock
# Take <repo>/.git/agents.lock (the lock of every git write) of every repo named, for the life of this process. One order for every
# caller (sorted by path), so two multi-repo runs cannot deadlock. A lock this process or an ancestor already holds is not taken again.
_agents_lock_held() {   # <lockfile>  (Linux: fdinfo lists the flocks of a descriptor)
    local p=$$ fd
    while [ "${p:-0}" -gt 1 ]; do
        for fd in /proc/"$p"/fd/*; do
            [ "$fd" -ef "$1" ] || continue   # builtins: a fork per descriptor took seconds on a loaded machine
            grep -q '^lock:.*FLOCK' "/proc/$p/fdinfo/${fd##*/}" 2>/dev/null && return 0
        done
        while read -r pk pv; do [ "$pk" != PPid: ] || { p="$pv"; break; }; done < "/proc/$p/status"
    done
    return 1
}
agents_lock() {   # <repo>...
    local r l fd
    command -v flock >/dev/null 2>&1 || return 0
    while IFS= read -r l; do
        _agents_lock_held "$l" && continue
        exec {fd}>>"$l" || return 1
        flock -w "${LOCK_WAIT:-600}" "$fd" || { echo "agents-lock: $l is still held after ${LOCK_WAIT:-600} s" >&2; return 1; }
    done < <(for r in "$@"; do [ -e "$r/.git" ] && echo "$(common_dir "$r")/agents.lock"; done | LC_ALL=C sort -u)
}
# <<< agents-lock
# every repo this run writes, locked before the first write and held to the end (lock_repo below then reuses the descriptor)
mapfile -t targets < <(repos; echo "${CHILD%/da_my-ai/data/claude}")
LOCK_WAIT="${LOCK_WAIT:-600}" agents_lock "${targets[@]}" || { echo "deploy-all: a repo stayed locked; nothing was changed"; exit 1; }

ok=0; fail=""
# 1. this repo
run_engine "$HOME_REPO" || fail="$fail $(basename "$HOME_REPO")(engine)"
# 2. cloud-u-linux child (generated copy of this SoT)
sync_child || fail="$fail cloud-u-linux(sync)"
# 3. every other repo with a clone
while read -r d; do
  r=$(basename "$d")
  unlock_repo
  lock_repo "$d" || { fail="$fail $r(locked-or-unfinished-merge)"; continue; }
  if [ "$d" != "$HOME_REPO" ]; then
    update_repo "$d" || { fail="$fail $r(merge)"; continue; }
    boot=0   # skeleton repo = no manifest yet, or the bootstrap manifest unchanged
    m="$d/_dotfiles/apps/src/manifest.json"
    if [ ! -f "$m" ] && git -C "$d" cat-file -e ":_dotfiles/apps/src/manifest.json" 2>/dev/null; then
      # sparse clone: the skeleton is tracked but outside the cone. Write out the tracked
      # files the engine reads; never replace them with the bootstrap ones.
      for f in manifest.json root/mcp.json root/mcp.optin.json; do
        mkdir -p "$(dirname "$d/_dotfiles/apps/src/$f")"
        git -C "$d" show ":_dotfiles/apps/src/$f" > "$d/_dotfiles/apps/src/$f" 2>/dev/null || rm -f "$d/_dotfiles/apps/src/$f"
      done
      mkdir -p "$d/_dotfiles/apps/src/claude"
    elif [ ! -f "$m" ] || cmp -s "$m" "$SOT/bootstrap/manifest.json"; then
      bootstrap "$d" || { fail="$fail $r(bootstrap)"; continue; }
      boot=1
    fi
    run_engine "$d" || { fail="$fail $r(engine)"; continue; }
    [ "$r" = cloud-u-linux ] && { nested_engine "$d" || fail="$fail $r(da_dtk)"; }
  fi
  sync_copies "$d"
  paths=(); [ "$r" = cloud-u-linux ] && paths+=(da_my-ai/data/claude da_my-ai/engines/dotfiles/deploy-dotfiles.sh da_my-account/claude "${DTK_PATHS[@]}")
  [ "${boot:-0}" = 1 ] && for p in "${BOOT_PATHS[@]}"; do [ -e "$d/$p" ] && paths+=("$p"); done
  # the SoT repo also commits the source itself (0_claude-sot/ and its CLAUDE.md) with its mirrors
  [ "$d" = "$HOME_REPO" ] && paths+=("${SOT#"$HOME_REPO"/}" CLAUDE.md)
  for p in "${MIRROR_PATHS[@]}"; do [ -e "$d/$p" ] && paths+=("$p"); done
  while read -r rel; do git -C "$d" ls-files --error-unmatch -- "$rel" >/dev/null 2>&1 && paths+=("$rel"); done < <(copies)
  git -C "$d" add --sparse -A -- "${paths[@]}" 2>/dev/null   # --sparse: a sparse clone (cloud-u-linux) still stages its mirror
  if git -C "$d" diff --cached --quiet -- "${paths[@]}"; then ok=$((ok+1)); continue; fi
  msg="$MSG"; mapfile -t quiet < <(copies skip-ci)
  git -C "$d" diff --cached --quiet -- "${quiet[@]}" || msg="$msg [skip ci]"
  # commit only the mirror paths, even if other files are already staged
  git -C "$d" commit -q -m "$msg

$TRAILER" -- "${paths[@]}" >/dev/null 2>&1 || { fail="$fail $r(commit)"; continue; }
  if [ "${NO_PUSH:-}" = 1 ]; then ok=$((ok+1)); continue; fi
  if git -C "$d" push -q origin HEAD:main >/dev/null 2>&1; then ok=$((ok+1)); else fail="$fail $r(push)"; fi
done < <(repos)
unlock_repo
# 4. cloud-u-linux child: commit + push the generated mirror (not in mirror-repos.txt)
C="${CHILD%/da_my-ai/data/claude}"
if [ -d "$C/.git" ] && { lock_repo "$C" || { fail="$fail cloud-u-linux(locked-or-unfinished-merge)"; false; }; }; then
  git -C "$C" add -A -- da_my-ai/data/claude da_my-ai/engines/dotfiles/deploy-dotfiles.sh 2>/dev/null
  if ! git -C "$C" diff --cached --quiet -- da_my-ai/data/claude da_my-ai/engines/dotfiles/deploy-dotfiles.sh; then
    git -C "$C" commit -q -m "$MSG

$TRAILER" -- da_my-ai/data/claude da_my-ai/engines/dotfiles/deploy-dotfiles.sh >/dev/null 2>&1 || fail="$fail cloud-u-linux(commit)"
    [ "${NO_PUSH:-}" = 1 ] || git -C "$C" push -q origin main >/dev/null 2>&1 || fail="$fail cloud-u-linux(push)"
  fi
fi
echo "deploy-all: ok=$ok fail=[${fail# }]"
[ -z "$fail" ]
