#!/usr/bin/env bash
# Presenter helpers: show what Vault and JFrog know, live.
#   demo.sh issue <role>     mint a token by hand (as the platform team) and decode it
#   demo.sh leases           Artifactory tokens Vault is tracking right now
#   demo.sh jfrog-tokens     the same tokens, as JFrog sees them
#   demo.sh audit [n]        last n CI logins + token issuances from the audit log
#   demo.sh entity           the repository's Vault identity (one entity per repo)
#   demo.sh revoke-all       break glass: kill every Artifactory token Vault issued
source "$(dirname "$0")/lib.sh"
VAULT_TOKEN=$(vault_root_token); export VAULT_TOKEN
export VAULT_NAMESPACE="$VAULT_NAMESPACE_NAME"

active_node() {
  local n; for n in vault-1 vault-2 vault-3; do
    docker exec -e VAULT_TOKEN= "$n" sh -c 'wget -qO- http://127.0.0.1:8200/v1/sys/health 2>/dev/null' \
      | jq -e '.standby == false' >/dev/null 2>&1 && { echo "$n"; return; }
  done; fail "no active node found"
}

decode_jwt() { cut -d. -f2 | tr '_-' '/+' | awk '{l=length($0)%4; if(l) $0=$0 substr("===",1,4-l); print}' | base64 -d 2>/dev/null; }

case "${1:-}" in
  issue)
    role=${2:-ci-pull}
    resp=$(vault read -format=json "artifactory/token/$role")
    jq '{lease_id, lease_duration, renewable, username: .data.username, scope: .data.scope, token_id: .data.token_id}' <<<"$resp"
    echo "-- JFrog JWT claims:"
    jq -r .data.access_token <<<"$resp" | decode_jwt | jq '{sub, scp, exp, iat, ext}'
    echo "-- revoke with:  vault lease revoke -namespace=$VAULT_NAMESPACE $(jq -r .lease_id <<<"$resp")" ;;
  leases)
    for r in ci-pull ci-publish release-promote; do
      ids=$(vault list -format=json "sys/leases/lookup/artifactory/token/$r" 2>/dev/null | jq -r '.[]' || true)
      printf '%-16s %s active\n' "$r" "$(grep -c . <<<"$ids" || true)"
      for id in $ids; do
        # A lease can vanish between list and lookup while a revocation finishes.
        vault write -format=json sys/leases/lookup lease_id="artifactory/token/$r/$id" 2>/dev/null \
          | jq -r '"    \(.data.id | split("/") | last)  expires \(.data.expire_time)"' || true
      done
    done ;;
  jfrog-tokens)
    require_env JFROG_URL
    op=$(kc_get "$KC_JFROG_OPERATOR")
    curl -fsS -H "Authorization: Bearer $op" "$JFROG_URL/access/api/v1/tokens" \
      | jq -r '.tokens[] | select(.subject | test("/users/(v-|vault-)")) | "\(.subject | split("/") | last)\t\(.scope)\texpiry=\(.expiry // "none")"' \
      | column -t -s $'\t' ;;
  audit)
    n=${2:-10}
    log=$(VAULT_NAMESPACE= vault audit list -detailed -format=json | jq -r '[.[] | select(.type=="file")][0].options.file_path')
    [[ -n "$log" && "$log" != null ]] || fail "no file audit device enabled on this cluster"
    # Performance standbys serve reads and audit locally, so one request can be
    # on any node (or on two, if it was forwarded). Merge them and dedupe by id.
    for node in vault-1 vault-2 vault-3; do docker exec "$node" sh -c "tail -n 2000 '$log'" 2>/dev/null; done | jq -c --argjson n "$n" -s '
      map(select(.type=="response" and (.request.path|test("^auth/github-actions/login|^artifactory/token/"))))
      | unique_by(.request.id) | sort_by(.time) | .[-$n:][] | {
          time, ns: .request.namespace.path, path: .request.path,
          repo: (.auth.display_name // null),
          role: (.auth.metadata.role // null),
          actor: (.auth.metadata.actor // null), ref: (.auth.metadata.ref // null),
          event: (.auth.metadata.event_name // null), run: (.auth.metadata.run_id // null),
          error: (.error // null)}' ;;
  entity)
    require_env GITHUB_APP_REPO
    vault write -format=json identity/lookup/entity alias_name="$GITHUB_APP_REPO" \
      alias_mount_accessor="$(vault auth list -format=json | jq -r '."github-actions/".accessor')" 2>/dev/null \
      | jq '{id: .data.id, name: .data.name, aliases: [.data.aliases[] | {name, metadata}], disabled: .data.disabled}' \
      || warn "no entity yet: it appears after the first pipeline login" ;;
  revoke-all)
    # -sync: return only once the plugin has revoked each token in JFrog.
    vault lease revoke -sync -prefix artifactory/token/
    ok "every Artifactory token issued by $VAULT_NAMESPACE/artifactory is revoked, in Vault and in JFrog" ;;
  *) sed -n '2,8p' "$0"; exit 1 ;;
esac
