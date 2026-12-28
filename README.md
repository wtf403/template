# Coolify setup

From your actual application repository:

```bash
curl -fsSL https://raw.githubusercontent.com/wtf403/template/main/setup.sh | bash
```

Requires Bash, Python 3.10+ and Git. Review the script or pin its URL to a reviewed commit before running it.

## Workflow

- **Local (US2):** run `npm run dev` in the plugin repository. Serve the real app only while the dev process runs, with its own HTTPS URL, owner login and Local MCP connection. Keep local secrets in an ignored `.env`; no placeholder dashboards or production credentials.
- **Production (US1):** GitHub `main` → Coolify builds the existing Dockerfile or Compose → deploy → HTTPS and real health check. GitHub Actions requests deployment; it does not build/publish the image again.

## Setup

1. In Coolify, create a Git-backed Application on US1 for the exact repository and `main`. Select Dockerfile or Docker Compose, correct build context and file, internal port, health check, runtime variables and storage. Authorize private repository access normally.
2. Assign the intended production hostname and valid HTTPS route. Keep the existing ingress and native Coolify admin intact; where Nginx owns ports 80/443, configure the qualified upstream there instead of starting a competing proxy.
3. Create the protected GitHub Environment `coolify` with owner review, main-only branch rules and these **Environment Secrets**:

   - `COOLIFY_URL`, `COOLIFY_HOSTNAME`.
   - `COOLIFY_APP_UUID`, `COOLIFY_API_TOKEN` (only the required resource inspection and deployment authority).
   - `COOLIFY_RECOVERY_RECEIPT`.
   - `COOLIFY_DEPLOY_ENABLED` (absent/false until the release is reviewed).

4. Use the setup wizard to prepare the inactive source-build example (`--include-source-deploy-example`). Review it before installing it as an Actions workflow. Disable duplicate auto-deploy. Pin the reviewed main SHA in the Coolify Application before protected manual dispatch; the deploy API uses the configured source ref, not the workflow SHA.
5. Verify the actual deployed revision, real HTTPS and health, browser/MCP login and data, and recovery/rollback readiness. A deployment request is not a completed deployment.

## What the script does

- Confirms the Git root and existing GitHub origin; preserves Dockerfiles, Compose, CI, and remotes.
- Prepares runtime variable names and optional inactive deployment files. Shows a diff and requires the exact reviewed plan before writing. Never overwrites different existing files, creates Coolify resources, reads secrets, builds, or deploys.
- The legacy `--include-deploy-example` remains available for intentionally prebuilt immutable images; only the Git source-build path is recommended for new integrations.

Local syntax check: `bash -n setup.sh`.
