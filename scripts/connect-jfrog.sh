#!/usr/bin/env bash
# The one-time handoff that gives Vault its own JFrog admin identity.
#
#   1. The operator's token mints a SEED admin token for user vault-secrets-engine.
#   2. The seed goes to artifactory/config/admin (never to disk, never to TF state).
#   3. Vault rotates it: mints a replacement only Vault knows, revokes the seed.
#   4. We prove the seed is dead.
#
# Skips itself if already connected. FORCE=1 reconfigures from a fresh seed; the
# admin token Vault held until then is left in JFrog and must be revoked by hand.
source "$(dirname "$0")/lib.sh"
require_env JFROG_URL

OPERATOR=$(kc_get "$KC_JFROG_OPERATOR")
[[ -n "$OPERATOR" ]] || fail "no operator token in Keychain ($KC_JFROG_OPERATOR): run 'make jfrog-token'"
VAULT_TOKEN=$(vault_root_token); export VAULT_TOKEN
[[ -n "$VAULT_TOKEN" ]] || fail "no root token for the $VAULT_CLUSTER cluster"
export VAULT_NAMESPACE="$VAULT_NAMESPACE_NAME"

# Talk to the LEADER, not a performance standby. On a standby the plugin mints
# the JFrog admin token, then hits read-only storage; Vault forwards the request
# to the leader, which mints another. The first is orphaned: admin, non-expiring,
# held by nobody. Seen on this cluster 2026-11-09.
for port in 8200 8210 8220; do
  if curl -s -m 3 "http://127.0.0.1:$port/v1/sys/health" | jq -e '.standby == false' >/dev/null; then
    export VAULT_ADDR="http://127.0.0.1:$port"; break
  fi
done
ok "using the active node: $VAULT_ADDR"

if [[ -z "${FORCE:-}" ]] && vault read artifactory/config/admin >/dev/null 2>&1; then
  ok "already connected; nothing to do (FORCE=1 to reconnect)"
  exit 0
fi

info "Minting a seed admin token for vault-secrets-engine (operator token)"
SEED=$(curl -fsS -X POST "$JFROG_URL/access/api/v1/tokens" \
  -H "Authorization: Bearer $OPERATOR" -H 'Content-Type: application/json' \
  -d '{"username":"vault-secrets-engine","scope":"applied-permissions/admin","expires_in":0,"description":"seed for Vault; rotated immediately"}' \
  | jq -r .access_token)
[[ -n "$SEED" && "$SEED" != null ]] || fail "could not mint the seed token"
ok "seed minted"

info "Handing it to Vault: $VAULT_NAMESPACE/artifactory/config/admin"
vault write artifactory/config/admin \
  url="$JFROG_URL" access_token="$SEED" \
  use_expiring_tokens=true revoke_on_delete=true >/dev/null
ok "configured (use_expiring_tokens=true: Artifactory-side expiry + revocable under 6h)"

info "Rotating: Vault mints its own admin token and revokes the seed"
vault write -f artifactory/config/rotate \
  username=vault-secrets-engine description="Vault artifactory secrets engine ($VAULT_NAMESPACE)" >/dev/null
ok "rotated"
echo "    next: make vault-apply (creates the engine roles, now that the connection exists)"

code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $SEED" \
  "$JFROG_URL/access/api/v1/tokens" || true)
unset SEED
if [[ "$code" == 401 || "$code" == 403 ]]; then
  ok "the seed token is now rejected by JFrog ($code): only Vault holds a working admin token"
else
  warn "seed token check returned $code (expected 401); check Artifactory version >= 7.42.1"
fi

echo
vault read artifactory/config/admin | grep -E 'url|version|token_id|username|use_expiring|revoke_on_delete|sha256'
