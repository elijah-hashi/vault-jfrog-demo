#!/usr/bin/env bash
# Self-hosted GitHub Actions runner on this Mac, for the app repo only.
#
#   runner.sh install   download (hash-checked), register, configure
#   runner.sh run       run in the foreground: job logs scroll in this terminal
#   runner.sh remove    deregister and delete
#
# Why self-hosted: GitHub-hosted runners cannot reach a Vault on a laptop. Here
# the runner calls Vault on 127.0.0.1, and Vault only needs OUTBOUND access to
# GitHub (to fetch the OIDC signing keys). Nothing on this Mac is exposed.
source "$(dirname "$0")/lib.sh"
require_env GITHUB_APP_REPO

RUNNER_DIR="$HOME/.local/share/vault-jfrog-demo/actions-runner"
LABEL=vault-jfrog-demo
NAME="$(hostname -s)-vault-jfrog"

assert_private() {
  local vis; vis=$(gh repo view "$GITHUB_APP_REPO" --json visibility --jq .visibility 2>/dev/null) \
    || fail "cannot see $GITHUB_APP_REPO (run 'make app-repo' first)"
  # A self-hosted runner on a public repo would execute any stranger's PR on this Mac.
  [[ "$vis" == PRIVATE ]] || fail "$GITHUB_APP_REPO is $vis; self-hosted runners are only safe on private repos"
}

install_runner() {
  assert_private
  local rel ver hash tgz
  rel=$(gh api repos/actions/runner/releases/latest)
  ver=$(jq -r .tag_name <<<"$rel"); ver=${ver#v}
  hash=$(jq -r '.body | capture("BEGIN SHA osx-arm64 -->(?<h>[0-9a-f]{64})").h' <<<"$rel")
  tgz="actions-runner-osx-arm64-${ver}.tar.gz"
  mkdir -p "$RUNNER_DIR"; cd "$RUNNER_DIR"
  if [[ ! -x ./config.sh ]]; then
    info "Downloading actions runner $ver"
    curl -fsSL -o "$tgz" "https://github.com/actions/runner/releases/download/v${ver}/${tgz}"
    [[ "$(shasum -a 256 "$tgz" | awk '{print $1}')" == "$hash" ]] || fail "runner tarball hash mismatch"
    ok "hash matches the release notes"
    tar xzf "$tgz" && rm -f "$tgz"
  fi

  info "Registering with $GITHUB_APP_REPO (label: $LABEL)"
  local tok; tok=$(gh api -X POST "repos/$GITHUB_APP_REPO/actions/runners/registration-token" --jq .token)
  ./config.sh --unattended --replace --url "https://github.com/$GITHUB_APP_REPO" \
    --token "$tok" --name "$NAME" --labels "$LABEL" --work _work >/dev/null
  ok "registered as $NAME"

  # Runner environment. A minimal PATH on purpose: it leaves out Docker
  # Desktop's credential helpers in /usr/local/bin, so `docker login` in a job
  # writes to that job's own DOCKER_CONFIG and never to the macOS keychain.
  printf '%s\n' "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin" > .path
  local dhost; dhost=$(docker context inspect "$DOCKER_CONTEXT" --format '{{.Endpoints.docker.Host}}')
  [[ -n "$dhost" ]] || fail "cannot resolve the docker endpoint for context $DOCKER_CONTEXT"
  cat > .env <<ENV
DOCKER_HOST=$dhost
LANG=en_US.UTF-8
ENV
  ok "configured: docker -> $DOCKER_CONTEXT, minimal PATH"
}

case "${1:-}" in
  install) install_runner ;;
  run)
    [[ -x "$RUNNER_DIR/run.sh" ]] || fail "not installed: make runner-install"
    assert_private
    info "Runner online for $GITHUB_APP_REPO. Ctrl-C to stop."
    cd "$RUNNER_DIR" && exec ./run.sh ;;
  remove)
    [[ -x "$RUNNER_DIR/config.sh" ]] || { ok "nothing to remove"; exit 0; }
    tok=$(gh api -X POST "repos/$GITHUB_APP_REPO/actions/runners/remove-token" --jq .token)
    (cd "$RUNNER_DIR" && ./config.sh remove --token "$tok") || warn "deregistration failed; remove it in repo settings"
    rm -rf "$RUNNER_DIR"; ok "runner removed" ;;
  *) echo "usage: $0 install|run|remove"; exit 1 ;;
esac
