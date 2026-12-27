# Coolify setup

Run in your application repository:

```bash
curl -fsSL https://raw.githubusercontent.com/wtf403/coolify/main/setup.sh | bash
```

Requires Bash, Python 3.10+ and Git. Inspect the script first or replace
`main` with a reviewed commit SHA to pin the download.

## Setup wizard

1. Confirm the existing Git root and GitHub `origin`. No remote is added,
   changed, or removed; optionally check existing `gh` sign-in.
2. Review Docker/CI files. Existing Dockerfiles/Compose and workflows are
   preserved. The wizard lists declared environment names from tracked Compose
   source (including examples); it never reads environment files or values.
3. Choose a Coolify dashboard, server label, and app domain for an unverified
   session preview. Enter runtime environment/secret **names only**.
4. Review the full diff and SHA, confirm ownership, and apply locally or cancel.
   For an existing app, only a names-only `deploy/coolify.env.example` can be
   created. Existing app-declared `COOLIFY_*` names are allowed; CI control
   names such as `COOLIFY_API_TOKEN` remain reserved. No files are overwritten.

## Generated files (new starter only)

- `Dockerfile`, `.dockerignore`
- `.github/workflows/build-only.yml` (manual private-main OCI candidate)
- `deploy/coolify/deploy-only.yml.example` (inactive)
- `deploy/coolify.env.example` (runtime names, no values)

## Connect after setup

In Coolify, choose the authorized server and reviewed Docker Image or Compose
resource, configure app domain/DNS, health check, runtime values and immutable
registry image. Disable automatic deploy and source builds.
In GitHub's protected `coolify` environment, set `COOLIFY_URL` and
`COOLIFY_APP_UUID` variables and the scoped `COOLIFY_API_TOKEN` secret
yourself. Keep `COOLIFY_DEPLOY_ENABLED` absent/false until release approval.

Use separately reviewed GitHub Actions to publish the real image, promote the
deploy example, verify health and retain rollback. The starter does not publish
an image. Setup itself changes no remotes, credentials, GitHub/Coolify
settings, DNS, servers, builds, commits or deployments.
