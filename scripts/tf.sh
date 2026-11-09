#!/usr/bin/env bash
# terraform wrapper: supplies credentials from the lab / Keychain via env vars,
# so no token appears in a terraform command line, a tfvars file, or make output.
#   tf.sh vault plan|apply|destroy     tf.sh jfrog plan|apply|destroy
source "$(dirname "$0")/lib.sh"
stack=${1:?vault|jfrog}; shift
dir="$DEMO_ROOT/platform/$stack"

case "$stack" in
  vault)
    require_env GITHUB_APP_REPO
    [[ -f "$dir/plugin.auto.tfvars" ]] || fail "run 'make plugin' first"
    VAULT_TOKEN=$(vault_root_token); export VAULT_TOKEN
    [[ -n "$VAULT_TOKEN" ]] || fail "no root token for cluster $VAULT_CLUSTER"
    # Roles can only be written once the engine has its JFrog connection.
    connected=false
    VAULT_NAMESPACE="$VAULT_NAMESPACE_NAME" vault read artifactory/config/admin >/dev/null 2>&1 && connected=true
    vars=(-var "github_repo=$GITHUB_APP_REPO" -var "namespace=$VAULT_NAMESPACE_NAME" -var "jfrog_connected=$connected") ;;
  jfrog)
    require_env JFROG_URL
    JFROG_ACCESS_TOKEN=$(kc_get "$KC_JFROG_OPERATOR"); export JFROG_ACCESS_TOKEN
    [[ -n "$JFROG_ACCESS_TOKEN" ]] || fail "no operator token: run 'make jfrog-token'"
    vars=(-var "jfrog_url=$JFROG_URL") ;;
  *) fail "unknown stack $stack" ;;
esac

terraform -chdir="$dir" init -input=false -upgrade >/dev/null
terraform -chdir="$dir" "$@" "${vars[@]}"
