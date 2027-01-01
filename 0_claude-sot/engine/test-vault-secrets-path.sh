#!/bin/sh
# #2517 parity: mcp-auth-headers finds the vault token under Secrets/ (new) and Shared/ (old), new first.
set -eu
H="$(cd "$(dirname "$0")/.." && pwd)/mcp-auth-headers.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo/.claude"; cp "$H" "$T/repo/.claude/h.sh"
S=Providers/B_SERVICES-CLOUD/b12-authelia/signed-bearer_jwt/tokens
put() { mkdir -p "$T/$1/$S"; printf '{"access_token":"%s"}' "$2" > "$T/$1/$S/claude-admin.json"; }
run() { env -i PATH="$PATH" HOME="$T/home" "$@" sh "$T/repo/.claude/h.sh" 2>/dev/null; }
want() { [ "$1" = "$2" ] || { echo "FAIL $3: got $1"; exit 1; }; }
for root in repo/IV_vault home/cloud-shared-store/git/cloud-me-pvt-vault home/cloud-shared-store/git/cloud-me_vault; do
  rm -rf "$T/home" "$T/repo/IV_vault"
  put "$root/Shared" old
  want "$(run)" '{"Authorization":"Bearer old"}' "$root Shared/"
  put "$root/Secrets" new
  want "$(run)" '{"Authorization":"Bearer new"}' "$root Secrets/ first"
  rm -rf "$T/$root/Shared"
  want "$(run)" '{"Authorization":"Bearer new"}' "$root Secrets/ only"
  # a settings env still naming the old dir falls through once the files have moved
  want "$(run AUTHELIA_OIDC_TOKENS_DIR="$T/$root/Shared/$S")" '{"Authorization":"Bearer new"}' "$root stale env"
done
echo "test-vault-secrets-path: ok"
