# vault-jfrog-demo (operator notes)

Vault Enterprise + JFrog Artifactory secrets engine in a GitHub Actions pipeline.
See README.md for setup and `demo/script.md` for the talk track.

- Vault is the **vault-ent-local 2.0 cluster** (`~/Documents/Repos/vault-ent-local`),
  not a dev server, on its own colima VM (context `colima-vl-20`; `scripts/lib.sh` resolves it). Scripts read its root token from
  `clusters/2.0/.secrets/cluster-init.txt` at runtime; never copy it anywhere.
- Never put a JFrog token in a file, a tfvars, or Terraform state. (Scripts do pass tokens to curl/vault/security as arguments, briefly visible in `ps`: acceptable on this single-user lab Mac, not a pattern for production.)
  The operator token lives in the Keychain (`vault-jfrog-demo-jfrog-operator`);
  Vault's admin token exists only inside Vault after `make connect` rotates it.
- `artifactory/config/admin` is deliberately NOT in Terraform (state would hold the
  token, and a re-apply would overwrite the rotated token with a revoked one).
- `app/` is the template for the audience-facing app repo. Keep it free of
  demo/platform references and of secrets; it should read like a real team's repo.
- The app repo must stay PRIVATE (self-hosted runner). `runner.sh` enforces this.
- Never run `terraform apply`/`destroy` or `make connect` without the operator's go-ahead.
