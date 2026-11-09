# Shared helpers for vault-jfrog-demo scripts. Source, don't run.
set -euo pipefail

DEMO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -f "$DEMO_ROOT/.env" ]]; then set -a; source "$DEMO_ROOT/.env"; set +a; fi

: "${VAULT_LAB_DIR:=$HOME/Documents/Repos/vault-ent-local}"
: "${VAULT_CLUSTER:=2.0}"
: "${VAULT_ADDR:=http://127.0.0.1:8200}"
: "${VAULT_NAMESPACE_NAME:=ci-platform}"
: "${PLUGIN_VERSION:=1.9.0}"
export VAULT_ADDR
# Each lab cluster has its own colima VM (profile vl-20 for cluster 2.0), and only
# one runs at a time. Bare `docker` follows whichever context was last used, so
# always pin this cluster's. Clusters not yet migrated use the shared `colima` one.
VAULT_LAB_PROFILE="vl-${VAULT_CLUSTER//./}"
if [[ -z "${DOCKER_CONTEXT:-}" ]]; then
  if docker context inspect "colima-$VAULT_LAB_PROFILE" >/dev/null 2>&1; then
    DOCKER_CONTEXT="colima-$VAULT_LAB_PROFILE"
  else
    DOCKER_CONTEXT=colima; VAULT_LAB_PROFILE=default
  fi
fi
export DOCKER_CONTEXT

CLUSTER_DIR="$VAULT_LAB_DIR/clusters/$VAULT_CLUSTER"
PLUGIN_NAME=artifactory                      # catalog name, and the mount type
PLUGIN_CMD=artifactory-secrets-plugin        # binary name inside plugin_directory

# Keychain items (service names). Nothing secret is written to disk by this demo.
KC_JFROG_OPERATOR=vault-jfrog-demo-jfrog-operator

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m  ✓\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m  !\033[0m %s\n' "$*" >&2; }
fail() { printf '\033[1;31m  ✗\033[0m %s\n' "$*" >&2; exit 1; }

# Root token of the lab cluster. Lab-only shortcut: a real platform team runs
# this with an admin token scoped to the namespace, never root.
vault_root_token() {
  awk '/Initial Root Token:/ {print $NF}' "$CLUSTER_DIR/.secrets/cluster-init.txt" 2>/dev/null \
    || true
}

kc_get() { security find-generic-password -a "$USER" -s "$1" -w 2>/dev/null || true; }
kc_put() { security add-generic-password -U -a "$USER" -s "$1" -l "$2" -w "$3"; }

require_env() {
  local v; for v in "$@"; do [[ -n "${!v:-}" ]] || fail "$v is not set (see .env.example)"; done
}
