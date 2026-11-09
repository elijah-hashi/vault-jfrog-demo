#!/usr/bin/env bash
# Create the PRIVATE app repo on GitHub from app/, and set its one variable.
# The app repo is what the audience sees: no Vault config, no tokens, no
# secrets. Just a Dockerfile and two workflows.
source "$(dirname "$0")/lib.sh"
require_env GITHUB_APP_REPO APP_REPO_DIR JFROG_DOCKER_HOST

if [[ ! -d "$APP_REPO_DIR/.git" ]]; then
  info "Scaffolding $APP_REPO_DIR from app/"
  mkdir -p "$APP_REPO_DIR"
  cp -R "$DEMO_ROOT/app/." "$APP_REPO_DIR/"
  git -C "$APP_REPO_DIR" init -q -b main
  git -C "$APP_REPO_DIR" add -A
  git -C "$APP_REPO_DIR" commit -q -m "Initial commit${DEMO_COMMIT_TRAILER:+

$DEMO_COMMIT_TRAILER}"
fi

if gh repo view "$GITHUB_APP_REPO" >/dev/null 2>&1; then
  ok "$GITHUB_APP_REPO exists"
else
  info "Creating PRIVATE repo $GITHUB_APP_REPO (no push yet: the runner must be online first)"
  gh repo create "$GITHUB_APP_REPO" --private --source "$APP_REPO_DIR" --remote origin >/dev/null
  ok "created"
fi
gh variable set JFROG_DOCKER_HOST -R "$GITHUB_APP_REPO" -b "$JFROG_DOCKER_HOST"
ok "repo variable JFROG_DOCKER_HOST=$JFROG_DOCKER_HOST (not a secret; there are none)"
echo "    push when the runner is online:  git -C $APP_REPO_DIR push -u origin main"
