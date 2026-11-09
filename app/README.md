# hello-registry-app

A small static site, shipped as a container image.

| Event | Workflow | Registry access | Result |
|---|---|---|---|
| Pull request | `build.yml` | pull only | image built, not pushed |
| Push to `main` | `build.yml` | push to `app-docker-dev` | `:1.0.<run>`, `:<sha>` and `:main` |
| Manual | `promote.yml` | promote dev → prod | `app-docker-prod/<image>:<version>` |

There are no registry credentials in this repository or its GitHub secrets.
Each job signs in to Vault with its GitHub identity and receives a registry
token that lives only as long as the job.

Repository variable required: `JFROG_DOCKER_HOST` (e.g. `acme123.jfrog.io`).
