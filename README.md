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
2. Review Docker/CI files. Existing Dockerfiles/Compose and unrelated
   workflows are preserved; existing app wiring needs its own reviewed build.
3. Choose a Coolify dashboard, server label, and app domain for an unverified
   session preview. Enter runtime environment/secret **names only**.
4. Review the full diff and SHA, confirm ownership, and apply locally or cancel.

## Generated files (new starter only)

- `Dockerfile`, `.dockerignore`
- `.github/workflows/build-only.yml` (manual private-main OCI candidate)
- `deploy/coolify/deploy-only.yml.example` (inactive)
- `deploy/coolify.env.example` (runtime names, no values)

## Connect after setup

In Coolify, choose the authorized server and Docker Image resource, configure
the app domain/DNS, runtime values, and reviewed immutable registry image.
In GitHub's protected `coolify` environment, set `COOLIFY_URL` and
`COOLIFY_APP_UUID` variables and the scoped `COOLIFY_API_TOKEN` secret
yourself. Keep `COOLIFY_DEPLOY_ENABLED` absent/false until release approval.

Use separately reviewed GitHub Actions to publish the real image, promote the
deploy example, verify health and retain rollback. The starter does not publish
an image. Setup itself changes no remotes, credentials, GitHub/Coolify
settings, DNS, servers, builds, commits or deployments.
