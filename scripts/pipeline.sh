#!/usr/bin/env bash
# Drive the app repo for the demo, so every run looks the same.
#   pipeline.sh release [message]   commit a small change to main and watch the build
#   pipeline.sh seed [n]            n releases in a row (default 3): version history
#   pipeline.sh pr                  open a PR, watch it, print the guardrail results
#   pipeline.sh pr-clean            close demo PRs and delete their branches
#   pipeline.sh promote [version]   promote to prod (default: newest version in dev)
#   pipeline.sh versions            dev and prod side by side, with image digests
#   pipeline.sh reset-images        delete the app's images from dev and prod
source "$(dirname "$0")/lib.sh"
require_env GITHUB_APP_REPO APP_REPO_DIR JFROG_URL
R=$GITHUB_APP_REPO
IMAGE=hello-registry-app
g() { git -C "$APP_REPO_DIR" "$@"; }
op_curl() { curl -s -m 20 -H "Authorization: Bearer $(kc_get "$KC_JFROG_OPERATOR")" "$@"; }

on_clean_main() {
  [[ -z "$(g status --porcelain)" ]] || fail "$APP_REPO_DIR has uncommitted changes"
  g checkout -q main && g pull -q --ff-only origin main
}

# A real (if small) change, so each version has a distinct commit.
commit_change() {
  printf -- '- %s: %s\n' "$(date -u +%FT%TZ)" "$1" >> "$APP_REPO_DIR/CHANGES.md"
  g add CHANGES.md
  g commit -q -m "$1${DEMO_COMMIT_TRAILER:+

$DEMO_COMMIT_TRAILER}"
}

# wait_run <workflow file> <sha>; prints the run id
wait_run() {
  local id i
  for i in $(seq 1 30); do
    id=$(gh run list -R "$R" --workflow "$1" --commit "$2" -L 1 --json databaseId --jq '.[0].databaseId // empty')
    [[ -n "$id" ]] && { echo "$id"; return; }
    sleep 2
  done
  fail "no $1 run appeared for $2 (is the runner online? make doctor)"
}

watch() { gh run watch "$1" -R "$R" --exit-status --interval 5 >/dev/null || { gh run view "$1" -R "$R" --log-failed | tail -30; fail "run $1 failed"; }; }

release() {
  on_clean_main
  commit_change "${1:-Routine update}"
  g push -q origin main
  local sha id; sha=$(g rev-parse HEAD); id=$(wait_run build.yml "$sha")
  info "build run $id for ${sha:0:12}"
  watch "$id"
  ok "published 1.0.$(gh run view "$id" -R "$R" --json number --jq .number)"
}

versions_of() {   # <repo>: version tags only, newest last
  op_curl "$JFROG_URL/artifactory/api/docker/$1/v2/$IMAGE/tags/list" \
    | jq -r '.tags // [] | .[]' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -t. -k3,3n || true
}

digest_of() {     # <repo> <tag>
  local d f
  for f in manifest.json list.manifest.json; do
    d=$(op_curl "$JFROG_URL/artifactory/api/storage/$1/$IMAGE/$2/$f" | jq -r '.checksums.sha256 // empty')
    [[ -n "$d" ]] && { echo "${d:0:12}"; return; }
  done
  echo '-'
}

case "${1:-}" in
  release) release "${2:-}" ;;
  seed)
    n=${2:-3}
    for i in $(seq 1 "$n"); do release "Update $i of $n"; done ;;
  pr)
    "$0" pr-clean
    on_clean_main
    branch="demo/change-$(date +%s)"
    g checkout -q -b "$branch"
    commit_change "Proposed change from a feature branch"
    g push -q -u origin "$branch" 2>/dev/null
    gh pr create -R "$R" --head "$branch" --base main --title "Proposed change" \
      --body "A change that has not been reviewed yet." >/dev/null
    sha=$(g rev-parse HEAD); g checkout -q main
    id=$(wait_run build.yml "$sha")
    info "PR run $id"
    watch "$id"
    gh run view "$id" -R "$R" --log | grep -E 'PR identity asking|push with the pull-only' | sed 's/.*Z //' | grep -v 'echo "'
    ok "guardrails held. PR left open to show; 'make pr-clean' closes it." ;;
  pr-clean)
    for n in $(gh pr list -R "$R" --state open --json number,headRefName --jq '.[] | select(.headRefName|startswith("demo/")) | .number'); do
      gh pr close "$n" -R "$R" --delete-branch >/dev/null 2>&1 || true
      ok "closed PR #$n"
    done
    g fetch -q --prune origin
    for b in $(g for-each-ref --format='%(refname:short)' refs/heads/demo/); do g branch -q -D "$b"; done ;;
  promote)
    ver=${2:-$(versions_of app-docker-dev | tail -1)}
    [[ -n "$ver" ]] || fail "no versions in app-docker-dev: run 'make seed'"
    before=$(gh run list -R "$R" --workflow promote.yml -L 1 --json databaseId --jq '.[0].databaseId // 0')
    gh workflow run promote.yml -R "$R" --ref main -f tag="$ver"
    for i in $(seq 1 30); do
      id=$(gh run list -R "$R" --workflow promote.yml -L 1 --json databaseId --jq '.[0].databaseId // 0')
      [[ "$id" != "$before" ]] && break; sleep 2
    done
    [[ "$id" != "$before" ]] || fail "promote run never appeared"
    info "promote run $id: $ver"
    watch "$id"
    ok "$ver is in app-docker-prod" ;;
  versions)
    printf '%-10s %-14s %-14s %-14s\n' VERSION GIT-SHA DEV-DIGEST PROD-DIGEST
    prod=$(versions_of app-docker-prod)
    for v in $(versions_of app-docker-dev); do
      sha=$(op_curl "$JFROG_URL/artifactory/api/storage/app-docker-dev/$IMAGE/$v?properties=vcs.sha" | jq -r '.properties["vcs.sha"][0] // "-"')
      p='-'; grep -qx "$v" <<<"$prod" && p=$(digest_of app-docker-prod "$v")
      printf '%-10s %-14s %-14s %-14s\n' "$v" "${sha:0:12}" "$(digest_of app-docker-dev "$v")" "$p"
    done ;;
  reset-images)
    read -r -p "Delete $IMAGE from app-docker-dev and app-docker-prod? Type 'delete': " a
    [[ "$a" == delete ]] || { echo aborted; exit 0; }
    for repo in app-docker-dev app-docker-prod; do
      code=$(op_curl -o /dev/null -w '%{http_code}' -X DELETE "$JFROG_URL/artifactory/$repo/$IMAGE")
      ok "$repo: HTTP $code"
    done ;;
  *) sed -n '2,9p' "$0"; exit 1 ;;
esac
