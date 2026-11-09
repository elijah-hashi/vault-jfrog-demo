# Presenter script: Vault + JFrog in a CI/CD pipeline (~25 min)

**Message in one line:** the pipeline holds no registry credential. It proves
*who it is* to Vault, gets a JFrog token scoped to exactly one group, and that
token dies with the job.

Before the call:
- `./scripts/switch.sh 2.0` in vault-ent-local if another cluster is active. **Nothing
  else may switch the lab during the call**: Vault and the runner's Docker both live
  on the `vl-20` VM, and the pipeline fails at sign-in without them.
- `make runner` in its own terminal, then `make doctor` all ✓.
- `make versions` should show a few versions, at least one in prod (`make seed N=3`,
  `make promote V=<version>` if not). `make pr-clean` to clear an old PR.
- Browser tabs: JFrog *Application → Artifactory → Packages* (project **CI Demo**,
  or All Projects), *Administration → Access Tokens*, the app repo on GitHub.

Terminals: **A** this repo · **B** runner (scrolling) · **C** app repo clone.

---

## 0. The problem (2 min, talk only)

The usual pattern: someone creates a JFrog token, pastes it into CI secrets,
and it lives for a year, shared by every pipeline, visible to anyone who can
edit a workflow. Rotating it breaks builds, so nobody does.

> What we'll show: no stored token, one identity per repository, least
> privilege per pipeline stage, and every credential revocable in one command.

## 1. Vault side: the plugin (4 min)

`platform/vault/main.tf`:

- **The plugin is pinned by SHA-256** from JFrog's signed release checksums
  (`plugin.auto.tfvars`, written by `make plugin`). Vault refuses to execute a
  binary that doesn't match, on every node.
- **Registered once in the root catalog, mounted inside the `ci-platform`
  namespace** at an explicit `plugin_version`, so upgrades are deliberate.
- **Mount TTL ceiling (15m default, 1h max):** whatever a role says, nothing
  this engine issues outlives an hour.

> Key point: on a cluster, *every node* needs the binary in `plugin_directory`.
> Show `make doctor` → "vault-1/2/3 sees the binary". Performance-replication
> secondaries need it too.

## 2. The admin handoff (3 min): `make connect`, or show `scripts/connect-jfrog.sh`

1. The operator mints a **seed** admin token for `vault-secrets-engine`.
2. It goes straight into `artifactory/config/admin`, not to disk and not into Terraform state.
3. `config/rotate`: Vault mints its own replacement and revokes the seed.
4. The script proves the seed is now **rejected by JFrog**.

```bash
VAULT_NAMESPACE=ci-platform vault read artifactory/config/admin
```

> Key points:
> - After rotation, **no human knows the admin token.** Rotate it on a schedule
>   with the same call.
> - `use_expiring_tokens=true` stamps a real `exp` on every issued token *and*
>   makes it revocable. Without it, JFrog doesn't treat tokens under 6h as
>   revocable. This is the setting practitioners ask about.
> - `revoke_on_delete=true`: deleting the config (or the mount) kills Vault's
>   admin token too.

## 3. Roles = JFrog groups (3 min)

`platform/vault/roles.tf` next to `platform/jfrog/main.tf`.

- Each Vault role maps to **one JFrog group** via
  `scope = applied-permissions/groups:<group>`.
- **JFrog stays the authority on *what* a group can do** (permission targets).
  **Vault decides *who* gets a token for that group, for how long, and keeps
  the lease.** Clean separation of duties between the platform and registry teams.
- Users are transient (`v-ci-publish-xxxx`): nothing to clean up in JFrog.

Live:

```bash
make issue ROLE=ci-pull      # lease, username, scope + the decoded JFrog JWT (exp, revocable)
make jfrog-tokens            # it's in JFrog too
make revoke-all              # ...and now it isn't (refresh the JFrog UI)
```

> Be precise here. Revocation removes the token from Vault and from JFrog's token
> list at once, but Artifactory keeps honoring an already-validated token for a
> short time: measured once on this SaaS trial at 80-113 seconds. Say "revoked
> now, rejected within about two minutes," not "dead instantly."

## 4. Pipeline identity (4 min)

`platform/vault/auth.tf`:

- **GitHub OIDC, no secret in GitHub.** Vault validates the JWT against GitHub's
  published keys.
- **`user_claim = repository`**: one Vault entity per repo, asserted by GitHub,
  not chosen by the workflow.
- **`bound_claims`** pin each stage:
  - PRs get only `pr-build`.
  - Publishing requires `ref=refs/heads/main` **and** `workflow_ref=build.yml@main`.
    Only reviewed workflow code can publish.
  - Promotion requires `promote.yml@main` via `workflow_dispatch`.
- **`token_max_ttl = 15m`**, service tokens. A token lifted from a runner is useless
  shortly after, and revoking it revokes its JFrog tokens.

## 5. Run it (5 min)

In the app repo (terminal C): show there are **no secrets** in repo settings, only
the `JFROG_DOCKER_HOST` variable. Walk `build.yml`: `id-token: write`, vault-action,
the `jfrog-token` composite action, `revoke-self` in `if: always()`.

```bash
make release MSG="Update the landing page"
```

While it runs (terminal A):

```bash
make leases          # the job's token, with its expiry
make audit           # login: repo, actor, ref, run id → token issued
```

Afterwards:
- JFrog UI → `app-docker-dev/hello-registry-app/1.0.<run>`, *Properties* tab (build.version, vcs.sha, ci.run, ci.actor).
- `make leases` → 0. `make jfrog-tokens` → gone. **The token was revoked when the job ended**
  (Artifactory stops accepting it within about two minutes; its own `exp` is the backstop).

## 6. Guardrails (3 min)

`make pr` opens a PR and prints the result of its guardrail step, which proves both layers:
- **Vault** refuses the PR identity a publish token (403): *policy*. `make audit`
  shows the `permission denied` against role `pr-build`.
- **JFrog** refuses a push with the pull-only token: *permission target*.

## 6b. Versions and release (3 min)

Each `main` build is tagged `1.0.<run>`, its git SHA, and a moving `:main`. The
version also lands as a `build.version` property next to the git SHA and CI run.

```bash
make versions                # dev vs prod, with image digests
make promote V=<an older version>
make versions                # same digest in dev and prod: the tested image, not a rebuild
```

Show it in JFrog: *Packages → hello-registry-app* for the list of versions, the
**CI Demo** project for the scoped view, and the prod copy's *Properties* for
`release.by` and `release.run`.

> Key points:
> - Promotion is a server-side copy under a separate, manual identity (`release`, `promote.yml@main`).
> - Dev keeps every build; prod holds only what was released.
> - The promotion group has no DELETE on prod, so the release pipeline can't overwrite or remove a released version.

## 7. Incident response (1 min)

"A runner is compromised."

```bash
make revoke-all                 # every live JFrog token Vault issued: revoked now, rejected within ~2 min
make entity                     # or disable just this repo's entity:
# vault write -namespace=ci-platform identity/entity/id/<id> disabled=true
```

Disabling the entity blocks one repo's existing and future tokens; other
pipelines are untouched.

---

## Questions you'll get

**"JFrog supports GitHub OIDC natively. Why Vault?"**
For one CI system talking to one registry, native OIDC is fine. Vault is the
broker when you have several CI systems (Jenkins, GitLab, GitHub) and several
targets (JFrog, databases, cloud, PKI): one identity model, one policy
language, one audit trail, one place to revoke. Enterprise adds namespaces per
business unit, Sentinel EGPs (e.g. "no publish tokens outside change windows"),
and replication so the CI path survives a region loss.

**"Is this an Enterprise-only plugin?"**
No. The plugin is maintained by JFrog and runs on Community Edition too. The
Enterprise value is in namespaces/delegation, Sentinel, replication,
and control groups.

**"Jenkins?"**
Same engine and roles; the login method changes (JWT from a Jenkins OIDC
provider plugin, or AppRole with response-wrapped SecretIDs). JFrog
publishes a Jenkins + Vault guide.

**"What about signing keys?"**
Two options. JFrog can read GPG/RSA signing keys from Vault via a Vault
connector (JFrog Enterprise X/+; self-managed Vault only, no HCP Vault). Or
sign images with cosign using a Vault Transit key, so the private key never
leaves Vault.

**"How fast does revocation take effect?"**
Immediately in Vault and in JFrog's token list. Artifactory then rejects the
token once its validation cache lapses: 80-113 seconds in one measurement on
this trial. That's why the TTLs are short and the tokens carry a real `exp`.

**"Do performance standbys change anything?"**
Yes, for one operation: run `config/rotate` against the leader. Through a
performance standby, the plugin minted a JFrog admin token, hit read-only
storage, and the forwarded request minted a second, leaving an orphan (seen
on this cluster with plugin v1.9.0).

**"What if Vault is down?"**
Builds can't get new tokens; running jobs keep the ones they hold until they
expire. Same posture as any credential broker. Mitigate with HA (this is a
3-node Raft cluster: stop a node live) and performance replication.
