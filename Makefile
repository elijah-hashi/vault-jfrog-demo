# vault-jfrog-demo: run `make help` for targets.
SHELL := /bin/bash
S := scripts

.PHONY: setup release seed pr pr-clean promote versions reset-images help doctor plugin vault-plan vault-apply jfrog-token jfrog-plan jfrog-apply connect \
        app-repo runner-install runner runner-remove issue leases jfrog-tokens audit entity \
        revoke-all destroy test

help: ## List targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-15s %s\n", $$1, $$2}'

setup: plugin vault-apply jfrog-apply connect vault-apply-roles app-repo runner-install doctor ## Full setup in order (after .env and jfrog-token); runner is a separate terminal

vault-apply-roles:
	@$(S)/tf.sh vault apply

doctor: ## Pre-demo checks: cluster, plugin, namespace, JFrog, repo, runner
	@$(S)/doctor.sh

# --- platform: Vault --------------------------------------------------------
plugin: ## Download + verify the JFrog plugin into the lab cluster's plugin_directory
	@$(S)/fetch-plugin.sh

vault-plan: ## terraform plan for the Vault side
	@$(S)/tf.sh vault plan

vault-apply: ## Namespace, plugin catalog + mount, JWT auth, policies (+ engine roles once connected)
	@$(S)/tf.sh vault apply

# --- platform: JFrog --------------------------------------------------------
jfrog-token: ## Store your JFrog operator (admin) token in the macOS Keychain
	@[ -t 0 ] || { echo "No terminal here: run this in a regular Terminal window (the hidden prompt needs one)."; exit 1; }
	@read -r -s -p "JFrog admin access token: " t && echo && \
	  source $(S)/lib.sh && kc_put "$$KC_JFROG_OPERATOR" "JFrog operator (vault-jfrog-demo)" "$$t" && ok "stored"

jfrog-plan: ## terraform plan for the JFrog side
	@$(S)/tf.sh jfrog plan

jfrog-apply: ## Docker repos (remote cache, dev, prod), groups, permissions, JFrog Project
	@$(S)/tf.sh jfrog apply

connect: ## One-time handoff: seed admin token -> Vault -> rotate (only Vault knows it)
	@$(S)/connect-jfrog.sh

# --- pipeline ---------------------------------------------------------------
app-repo: ## Create the PRIVATE GitHub app repo from app/ and set its variable
	@$(S)/app-repo.sh

runner-install: ## Download, verify and register the self-hosted runner
	@$(S)/runner.sh install

runner: ## Run the runner in the foreground (own terminal; Ctrl-C to stop)
	@$(S)/runner.sh run

runner-remove: ## Deregister and delete the runner
	@$(S)/runner.sh remove

# --- run the pipeline -------------------------------------------------------
release: ## Commit a small change to main and watch the build: make release MSG="..."
	@$(S)/pipeline.sh release "$(MSG)"

seed: ## Build version history: make seed N=3
	@$(S)/pipeline.sh seed $(or $(N),3)

pr: ## Open a PR, watch it, print the guardrail results
	@$(S)/pipeline.sh pr

pr-clean: ## Close demo PRs and delete their branches
	@$(S)/pipeline.sh pr-clean

promote: ## Promote to prod: make promote V=1.0.3 (default: newest in dev)
	@$(S)/pipeline.sh promote $(V)

versions: ## Dev and prod versions side by side, with image digests
	@$(S)/pipeline.sh versions

reset-images: ## Delete the app's images from dev and prod (asks first)
	@$(S)/pipeline.sh reset-images

# --- live demo helpers ------------------------------------------------------
issue: ## Mint a token by hand and decode it: make issue ROLE=ci-pull
	@$(S)/demo.sh issue $(or $(ROLE),ci-pull)

leases: ## Artifactory tokens Vault is tracking right now
	@$(S)/demo.sh leases

jfrog-tokens: ## The same tokens, as JFrog sees them
	@$(S)/demo.sh jfrog-tokens

audit: ## Recent CI logins and token issuances from the audit log: make audit N=20
	@$(S)/demo.sh audit $(or $(N),10)

entity: ## The app repo's Vault identity
	@$(S)/demo.sh entity

revoke-all: ## Break glass: revoke every Artifactory token Vault has issued
	@$(S)/demo.sh revoke-all

# --- housekeeping -----------------------------------------------------------
test: ## fmt + validate both stacks, shellcheck-ish syntax check of scripts
	@terraform fmt -check -recursive platform && \
	  for d in vault jfrog; do terraform -chdir=platform/$$d init -backend=false -input=false >/dev/null && \
	  terraform -chdir=platform/$$d validate -no-color | grep -i success; done && \
	  for f in $(S)/*.sh; do bash -n $$f; done && echo "scripts: syntax ok"

destroy: ## Remove runner, then JFrog and Vault config (asks before each apply)
	-@$(S)/runner.sh remove
	@$(S)/tf.sh jfrog destroy
	@$(S)/tf.sh vault destroy
