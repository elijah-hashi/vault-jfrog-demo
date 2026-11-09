# Vault Enterprise + JFrog: registry credentials for CI/CD

A GitHub Actions pipeline builds a container image, pushes it to JFrog
Artifactory, and promotes it to production, **with no JFrog credential stored
anywhere**. Each job proves its identity to Vault with GitHub's OIDC token, and
Vault's JFrog secrets engine mints a group-scoped Artifactory token that lives
only as long as the job.

```
GitHub (private app repo)                 this Mac                                  JFrog SaaS
┌────────────────────────┐     job      ┌───────────────────────────┐
│ build.yml / promote.yml│ ───────────▶ │ self-hosted runner         │
└────────────────────────┘              │  1. GitHub OIDC JWT ─┐     │
                                        │                      ▼     │
                                        │ Vault Ent 2.0 (3 nodes)    │   admin token
                                        │  ns ci-platform/           │   (rotated: only
                                        │   auth github-actions/ ────┤    Vault knows it)
                                        │   artifactory/ (plugin) ───┼───────────────▶ Access API
                                        │  2. token, scope=group  ◀──┤
                                        │  3. docker build/push ─────┼───────────────▶ app-docker-dev
                                        │  4. revoke-self ───────────┼──revokes──────▶ (token gone)
                                        └───────────────────────────┘
```

| Who | Vault JWT role | Vault policy → engine role | JFrog group | Can |
|---|---|---|---|---|
| any PR | `pr-build` | `ci-pull` | `ci-readers` | pull base images through `dockerhub-remote` |
| push to `main`, `build.yml@main` | `main-build` | `ci-publish` | `ci-publishers` | + push/tag/annotate in `app-docker-dev` |
| manual, `promote.yml@main` | `release` | `release-promote` | `release-managers` | read dev, write `app-docker-prod` |

## Layout

| Path | What |
|---|---|
| `platform/vault/` | Terraform: namespace, plugin catalog entry (pinned SHA-256), mount, engine roles, GitHub JWT auth and roles, policies |
| `platform/jfrog/` | Terraform: Docker Hub remote, dev/prod locals, three groups, permission targets, JFrog Project `cidemo` |
| `scripts/connect-jfrog.sh` | The one-time admin-token handoff + rotation (kept out of Terraform state on purpose) |
| `scripts/fetch-plugin.sh` | Downloads the plugin, verifies it against JFrog's release checksums, installs it for all nodes |
| `scripts/runner.sh` | Self-hosted runner on this Mac (private repos only) |
| `scripts/pipeline.sh` | Drives the app repo: releases, PR test, promotion, version listing |
| `scripts/demo.sh` | Live helpers: `issue`, `leases`, `jfrog-tokens`, `audit`, `entity`, `revoke-all` |
| `app/` | The app repo the audience sees: Dockerfile + `build.yml` + `promote.yml` + a composite action |
| `demo/script.md` | Presenter script and talking points |

## Prerequisites

- **vault-ent-local 2.0 cluster** running, with `plugin_directory = "/vault/plugins"`
  (added 2026-11-09; the compose file bind-mounts `clusters/2.0/plugins/` into all three nodes).
- **Its VM must be the active one.** The lab runs one cluster VM at a time
  (`vl-20` here); scripts find its Docker context themselves, and the runner
  builds images on that VM.
- **JFrog SaaS trial** (Enterprise tier trial is fine; Artifactory ≥ 7.50.3 for
  `use_expiring_tokens`). Create one admin **operator** token in
  *Administration → User Management → Access Tokens* (scope Admin). It's used for
  Terraform and to mint Vault's seed token. Vault never receives it.
- `gh` logged in as the owner of `GITHUB_APP_REPO`.

## Setup (once, ~15 min)

```bash
cp .env.example .env          # set JFROG_URL, JFROG_DOCKER_HOST, GITHUB_APP_REPO
# Everything below, in order, is also `make setup` (then `make runner` in its own terminal)
make plugin                   # fetch + verify plugin → cluster plugin_directory
make vault-apply              # Vault side
make jfrog-token              # operator token → Keychain
make jfrog-apply              # JFrog side
make connect                  # admin handoff + rotate
make vault-apply              # again: the engine roles need the connection to exist
make app-repo                 # private GitHub repo + JFROG_DOCKER_HOST variable
make runner-install
make runner                   # leave running in its own terminal
make doctor                   # all ✓
git -C "$APP_REPO_DIR" push -u origin main   # first pipeline run
make seed N=3                 # version history for the Packages view
make promote                  # newest version → app-docker-prod
```

## What lives where

To rebuild this on a fresh cluster and JFrog instance, you need this repo, the
vault-ent-local repo, and the `make setup` steps.

| Item | Where it's defined | Why there |
|---|---|---|
| Namespace, plugin catalog entry + SHA, mount, JWT auth and roles, policies, engine roles | `platform/vault/` Terraform | |
| JFrog repos, groups, permissions, Project | `platform/jfrog/` Terraform | |
| `plugin_directory`, plugins bind mount | vault-ent-local `clusters/2.0/` | Server config, set before the cluster boots |
| File audit device | vault-ent-local `scripts/bootstrap.sh` | Cluster-level, shared by every demo on the cluster |
| Plugin binary | `make plugin` (`scripts/fetch-plugin.sh`) | Verified download, too large and not ours to commit |
| `artifactory/config/admin` + rotation | `make connect` (`scripts/connect-jfrog.sh`) | Terraform state would hold the token, and a re-apply would restore a revoked one |
| App repo and its one variable, runner | `make app-repo`, `make runner-install` | GitHub and host setup; `app/` is the source of truth for the app repo |
| Operator token | macOS Keychain | Created by hand in JFrog, once per instance (`make jfrog-token`) |
| `.env`, Terraform state | Local, gitignored | Per-machine; state is rebuilt by re-applying on a fresh cluster |

## Running it

| Command | What it does |
|---|---|
| `make release MSG="..."` | Commit a small change to `main`, watch the build |
| `make seed N=3` | Several releases in a row |
| `make pr` / `make pr-clean` | PR with guardrail results / close demo PRs |
| `make promote V=1.0.3` | Promote a version (default: newest in dev) |
| `make versions` | Dev and prod side by side, with image digests |
| `make reset-images` | Delete the app's images from dev and prod (asks first) |

## Teardown

`make destroy` (runner, then JFrog config, then Vault config). The Vault
destroy deletes the mount, which revokes every outstanding JFrog token, and
`revoke_on_delete=true` revokes Vault's own admin token on its way out.
Delete the GitHub repo by hand if you want it gone.

## Lab shortcuts (call them out if asked)

- Terraform and `connect` run with the **lab root token** from vault-ent-local.
  In production that's a namespace-admin token or HCP Terraform's Vault-backed
  dynamic credentials.
- Vault listens on plain HTTP on localhost. Production: TLS everywhere, and the
  runner reaches Vault over a private network.
- The runner is a single long-lived macOS host. Production runners are
  ephemeral (one job per runner, e.g. ARC on Kubernetes); the Vault/JFrog
  config doesn't change.
