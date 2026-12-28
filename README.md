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

## Development of ChatGPT plugins

Use one repository on `main`, with the real Node.js MCP server and React UI
source in the same application tree. Keep the marketplace package thin:
manifest, actual MCP connection, icons, and any required skills. Do not fork a
separate application to produce a development preview.

- Production: the reviewed built application at the canonical HTTPS host.
- Local: the same application and access scope, running in the foreground from
  `npm run dev` on the development machine, with its own HTTPS endpoint and
  correctly scoped OAuth registration. It is not a second production deploy.
- Run the actual app, never a disconnected template or simulated data. When
  the foreground invocation stops, the Local endpoint must stop serving
  application content and must not present an OAuth or placeholder page.
- Keep owner access, real data permissions, and the MCP resource/tool
  registration intact. Never transfer production OAuth tokens to Local;
  authenticate each connection against its configured audience. Store
  development runtime secrets outside Git and never in a package or build log.

OpenAI's [connect and test flow](https://developers.openai.com/plugins/deploy/connect-chatgpt)
is the development acceptance path:

1. Run the real MCP server and React build from the working source; inspect
   the exact Local MCP endpoint with MCP Inspector.
2. In ChatGPT Plugins, add a separate custom MCP connection for the Local HTTPS
   `/mcp` endpoint and complete its supported authorization.
3. Test actual tools and app UI in ChatGPT, in addition to the browser preview.
   Refresh the Local connection after resource or tool metadata changes.
4. Verify stop/start and source-change behavior; a stopped runtime must be
   unavailable, and a UI change must come from the same real source.
5. Review and build the production artifact from `main`; only then package or
   update the production marketplace entry. Both connections may use the same
   marketplace. A separate marketplace or application branch is not required.

The setup script does not register Local endpoints, issue OAuth clients, start
apps or create runtime secrets. Establish each app's legitimate data and
authorization contract before enabling its development endpoint.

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
