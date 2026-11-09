#!/usr/bin/env bash
# Pre-demo checks. Read-only. Every line is ✓ or says how to fix it.
source "$(dirname "$0")/lib.sh"
set +e
fails=0
chk() { local msg=$1; shift; if "$@" >/dev/null 2>&1; then ok "$msg"; else warn "$msg"; fails=$((fails+1)); return 1; fi; }
hint() { printf '      -> %s\n' "$*"; }

info "Tools"
for t in vault terraform docker gh jq colima; do chk "$t installed" command -v $t; done

info "Vault cluster ($VAULT_CLUSTER at $VAULT_ADDR, docker context $DOCKER_CONTEXT)"
h=$(curl -s -m 3 "$VAULT_ADDR/v1/sys/health?standbyok=true&perfstandbyok=true")
chk "reachable, initialized, unsealed" jq -e '.initialized and (.sealed|not)' <<<"$h" \
  || hint "cd $VAULT_LAB_DIR && DOCKER_CONTEXT=colima ./scripts/start.sh $VAULT_CLUSTER"
chk "Enterprise, license autoloaded" jq -e '.enterprise and .license.state=="autoloaded"' <<<"$h"
VAULT_TOKEN=$(vault_root_token); export VAULT_TOKEN
chk "root token from vault-ent-local works" vault token lookup
peers=$(vault operator raft list-peers -format=json 2>/dev/null | jq '[.data.config.servers[] | select(.voter)] | length')
chk "3 raft voters (found ${peers:-0})" test "${peers:-0}" -eq 3

chk "file audit device enabled" bash -c 'vault audit list -detailed -format=json | jq -e "[.[] | select(.type==\"file\")] | length > 0"' \
  || hint "cd $VAULT_LAB_DIR && ./scripts/bootstrap.sh $VAULT_CLUSTER  (enables it; idempotent)"

info "Plugin"
chk "binary present in $CLUSTER_DIR/plugins" test -x "$CLUSTER_DIR/plugins/$PLUGIN_CMD" || hint "make plugin"
for n in vault-1 vault-2 vault-3; do
  chk "$n sees the binary" docker exec "$n" test -x "/vault/plugins/$PLUGIN_CMD"
done
want=$(awk -F'"' '/plugin_sha256/ {print $2}' "$DEMO_ROOT/platform/vault/plugin.auto.tfvars" 2>/dev/null)
got=$(vault plugin info -format=json -version="v$PLUGIN_VERSION" secret artifactory 2>/dev/null | jq -r .sha256)
chk "registered in catalog with the release SHA-256" test -n "$want" -a "$want" = "$got" || hint "make vault-apply"

info "Namespace $VAULT_NAMESPACE_NAME"
export VAULT_NAMESPACE="$VAULT_NAMESPACE_NAME"
chk "artifactory/ mounted" bash -c 'vault secrets list -format=json | jq -e ".\"artifactory/\""'
chk "github-actions/ auth enabled" bash -c 'vault auth list -format=json | jq -e ".\"github-actions/\""'
chk "3 artifactory roles" bash -c '[ "$(vault list -format=json artifactory/roles | jq length)" -eq 3 ]'
chk "config/admin set (JFrog connected)" bash -c 'vault read -format=json artifactory/config/admin | jq -e ".data.url != \"\""' \
  || hint "make connect"
unset VAULT_NAMESPACE

info "JFrog"
chk "JFROG_URL set" test -n "${JFROG_URL:-}"
chk "operator token in Keychain" test -n "$(kc_get "$KC_JFROG_OPERATOR")" || hint "make jfrog-token"
chk "platform reachable" curl -fsS -m 5 "${JFROG_URL:-http://invalid}/artifactory/api/system/ping"

OP=$(kc_get "$KC_JFROG_OPERATOR")
chk "project cidemo holds the 3 demo repos" bash -c "curl -fsS -m 10 -H 'Authorization: Bearer $OP' '${JFROG_URL:-http://invalid}/artifactory/api/repositories?project=cidemo' | jq -e '[.[].key] | contains([\"app-docker-dev\",\"app-docker-prod\",\"dockerhub-remote\"])'" \
  || hint "make jfrog-apply"
unset OP

info "GitHub"
chk "app repo exists and is private" bash -c "set -o pipefail; gh repo view '$GITHUB_APP_REPO' --json visibility --jq .visibility | grep -qx PRIVATE" \
  || hint "make app-repo"
chk "repo variable JFROG_DOCKER_HOST set" bash -c "gh variable list -R '$GITHUB_APP_REPO' | grep -q JFROG_DOCKER_HOST"
chk "self-hosted runner online" bash -c "set -o pipefail; gh api repos/$GITHUB_APP_REPO/actions/runners --jq '.runners[] | select(.status==\"online\") | .name' | grep -q ." \
  || hint "make runner   (in its own terminal)"

echo
if [[ $fails -eq 0 ]]; then ok "ready"; else warn "$fails check(s) need attention"; exit 1; fi
