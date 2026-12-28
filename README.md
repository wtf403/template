# Coolify setup

Run in your application repository:

```bash
curl -fsSL https://raw.githubusercontent.com/wtf403/template/main/setup.sh | bash
```

Requires Bash, Python 3.10+ and Git. Inspect the script first or replace
`main` with a reviewed commit SHA to pin the download.

## Setup wizard

1. Confirm the existing Git root and GitHub `origin`. No remote is added,
   changed, or removed; optionally check existing `gh` sign-in.
2. Review Docker/CI files. Existing Dockerfiles/Compose and workflows are
   preserved. The wizard lists declared environment names from tracked Compose
   source (including examples); it never reads environment files or values.
3. Review the protected GitHub environment secret **names only**. The wizard does not ask for or print deployment destination, token, or approval values. Enter runtime environment/secret names only.
4. Review the full diff and SHA, confirm ownership, and apply locally or cancel.
   For an existing app, a names-only `deploy/coolify.env.example` and optional
   inactive deployment example can be created. Existing app-declared `COOLIFY_*` names are allowed; CI control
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

## Protected deployment contract (inactive by default)

The deployment example is not an Actions workflow until separately reviewed
and intentionally copied into `.github/workflows/`. For existing applications,
use `--include-deploy-example` on the reviewed plan and apply to add only
the inactive `deploy/coolify/deploy-only.yml.example` alongside the names-only
runtime example. Existing Dockerfiles, Compose files and workflows are not
changed; an existing different example is a conflict, not an overwrite.

In your application's private GitHub repository, create the protected
`coolify` Environment with owner-approved required reviewers, main-only
deployment branch rules, and no bypass. Configure these **Environment
Secrets** directly in GitHub, not through setup, repository variables, workflow
inputs, shell history, source, or logs:

| Secret name | Purpose |
| --- | --- |
| `COOLIFY_URL` | Exact owner-reviewed HTTPS dashboard origin |
| `COOLIFY_HOSTNAME` | Independently verified canonical DNS hostname (standard TLS port) |
| `COOLIFY_APP_UUID` | Single intended Docker Image application |
| `COOLIFY_API_TOKEN` | Scoped token for the selected application read/deployment request |
| `COOLIFY_EXPECTED_IMAGE` | Reviewed immutable registry reference |
| `COOLIFY_ROLLBACK_IMAGE` | Previous verified immutable reference in the same repository |
| `COOLIFY_RECOVERY_RECEIPT` | Approved recovery receipt ID or reviewed-stateless |
| `COOLIFY_DEPLOY_ENABLED` | Leave absent or false; set true only after explicit release review |

Deployment is disabled by default; the example requires a private,
non-template repository, owner manual dispatch of the exact current main
SHA and the protected environment review. It never follows redirects, uses
the separately reviewed hostname with normal certificate verification,
disables implicit proxies, and never publishes destination/token values,
response bodies or identifiers in the workflow summary. A queued deployment
is not proof of health. Review the current installed Coolify API contract,
actual owner/resource scopes, immutable image availability, health and
rollback before enabling. Configure registry pull credentials, domain,
runtime secrets and the independently reviewed resource through normal
authorized Coolify setup; no access is created automatically. Setup itself
changes no remotes, credentials, GitHub/Coolify settings, DNS, servers,
builds, commits or deployments.

## Offline checks

Run `python3 -B -m unittest discover -s tests -v` and `bash -n setup.sh`.
Tests use temporary fictional Git repositories and deny any live request.
