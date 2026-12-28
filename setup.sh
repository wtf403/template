#!/usr/bin/env bash
# Source-only, self-contained guided setup.
set -euo pipefail
command -v python3 >/dev/null || { echo "Python 3.10+ is required." >&2; exit 2; }
command -v git >/dev/null || { echo "Git is required." >&2; exit 2; }
python3 -B - "$@" <<'COOLIFY_EMBEDDED_PYTHON_1'
"""Owner-operated source-only scaffold; never invokes Docker or a network API."""

from __future__ import annotations

import argparse
import contextlib
import dataclasses
import difflib
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import secrets
import stat
import subprocess
import sys
from typing import Any

PROFILE = "example-only-embedded-v2"
REPO_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}")
ENV_RE = re.compile(r"[A-Z][A-Z0-9_]{0,127}")
HEX_RE = re.compile(r"[0-9a-f]{64}")
TEMPLATES = {'.dockerignore': b'*\n!Dockerfile\n# Add only the application source/lockfiles your edited Dockerfile needs.\n', 'Dockerfile': b'# Editable single-container starter. Replace this with your application\'s Dockerfile.\n# Supply an owner-reviewed, digest-pinned official base in the build workflow.\nARG BASE_IMAGE=docker.io/library/busybox:1.37.0-musl\nFROM ${BASE_IMAGE}\nWORKDIR /www\nRUN printf \'Application ready\\n\' > index.html \\\n    && printf \'ok\\n\' > healthz \\\n    && chmod 0444 index.html healthz\nUSER 10001:10001\nEXPOSE 8080\nHEALTHCHECK --interval=10s --timeout=3s --retries=3 CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1\nCMD ["httpd", "-f", "-p", "8080", "-h", "/www"]\n', '.github/workflows/build-only.yml': b'name: Build candidate\n"on":\n  workflow_dispatch:\n    inputs:\n      base_image:\n        description: Reviewed base image reference including @sha256 digest\n        required: true\n        type: string\npermissions: {}\njobs:\n  build:\n    if: github.event_name == \'workflow_dispatch\' && github.ref == \'refs/heads/main\' && github.event.repository.private == true && github.repository != \'wtf403/template\' && github.repository_id != \'1510697349\'\n    runs-on: ubuntu-24.04\n    timeout-minutes: 30\n    permissions:\n      contents: read\n    steps:\n      - name: Checkout reviewed commit\n        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n        with:\n          ref: ${{ github.sha }}\n          persist-credentials: false\n          fetch-depth: 1\n      - name: Build private local OCI candidate\n        shell: bash\n        env:\n          BASE_IMAGE: ${{ inputs.base_image }}\n          EXPECTED_SHA: ${{ github.sha }}\n        run: |\n          set -euo pipefail\n          [[ "$EXPECTED_SHA" =~ ^[0-9a-f]{40}$ ]]\n          test "$(git rev-parse HEAD)" = "$EXPECTED_SHA"\n          [[ "$BASE_IMAGE" =~ ^[a-z0-9][a-z0-9._:/-]*@sha256:[0-9a-f]{64}$ ]]\n          test -f Dockerfile\n          # This minimal starter has exactly one external FROM. Review this check\n          # before adapting to a multi-stage Dockerfile.\n          python3 - <<\'PY\'\n          import pathlib, re\n          text = pathlib.Path("Dockerfile").read_text()\n          lines = [x.strip() for x in text.splitlines() if re.match(r"^\\s*FROM\\s", x, re.I)]\n          if lines != ["FROM ${BASE_IMAGE}"]:\n              raise SystemExit("Starter requires exactly one digest-pinned BASE_IMAGE; adapt and review the build guard for multi-stage projects")\n          PY\n          # The only removable local tree is this job\'s fresh owner-only directory.\n          umask 077\n          temp_parent="${TMPDIR:-/tmp}"\n          [[ "$temp_parent" = /* && -d "$temp_parent" ]]\n          temp_parent="$(cd -- "$temp_parent" && pwd -P)"\n          case "$temp_parent" in /root|/root/*) echo "Build temp must not be under /root" >&2; exit 2;; esac\n          work="$(mktemp -d "$temp_parent/coolify-build.XXXXXXXXXX")"\n          builder=""\n          builder_owned=0\n          cleanup() {\n            rc=$?\n            trap - EXIT HUP INT TERM\n            # Only an instance created in this isolated Buildx configuration may be removed.\n            if (( builder_owned )); then\n              if ! docker buildx rm "$builder" >/dev/null 2>&1; then\n                echo "Own Buildx instance cleanup failed; inspect the named build separately." >&2\n                (( rc != 0 )) || rc=1\n              fi\n            fi\n            if ! rm -rf -- "$work"; then\n              echo "Own build staging cleanup failed." >&2\n              (( rc != 0 )) || rc=1\n            fi\n            exit "$rc"\n          }\n          trap cleanup EXIT\n          trap \'exit 129\' HUP\n          trap \'exit 130\' INT\n          trap \'exit 143\' TERM\n          # Random builder identity, independent of repo/run or other concurrent jobs.\n          # Private config prevents touching any shared/default Buildx instance.\n          builder="candidate-$(python3 -c \'import secrets; print(secrets.token_hex(12))\')"\n          export BUILDX_CONFIG="$work/buildx"\n          mkdir -m 700 "$BUILDX_CONFIG"\n          # Do not use --use, shared builder configuration or a global prune.\n          if docker buildx create --name "$builder" --driver docker-container; then\n            builder_owned=1\n          else\n            # If a failed create left its own instance in the newly isolated config,\n            # remove that exact instance only. Never remove an unproven shared builder.\n            if docker buildx inspect "$builder" >/dev/null 2>&1; then builder_owned=1; fi\n            exit 1\n          fi\n          docker buildx build --builder "$builder" --platform linux/amd64 \\\n            --build-arg "BASE_IMAGE=$BASE_IMAGE" --file Dockerfile \\\n            --label "org.opencontainers.image.revision=$EXPECTED_SHA" \\\n            --output "type=oci,dest=$work/image.tar" --metadata-file "$work/metadata.json" .\n          export BUILD_WORK="$work"\n          python3 - <<\'PY\'\n          import hashlib, json, os, pathlib, re\n          p = pathlib.Path(os.environ["BUILD_WORK"])\n          digest = json.loads((p / "metadata.json").read_text()).get("containerimage.digest")\n          if not isinstance(digest, str) or not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):\n              raise SystemExit("No valid OCI digest")\n          h = hashlib.sha256()\n          with (p / "image.tar").open("rb") as f:\n              for chunk in iter(lambda: f.read(1024 * 1024), b""):\n                  h.update(chunk)\n          receipt = {"state":"built-local-only","repository":os.environ["GITHUB_REPOSITORY"],\n                     "commit":os.environ["EXPECTED_SHA"],"base":os.environ["BASE_IMAGE"],\n                     "ociDigest":digest,"archiveSha256":h.hexdigest(),\n                     "registryPublished":False,"deployTriggered":False}\n          with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:\n              f.write("Unretained local build \xe2\x80\x94 not a deployable artifact\\n\\n```json\\n")\n              f.write(json.dumps(receipt, sort_keys=True, indent=2) + "\\n```\\n")\n          PY\n', 'deploy/coolify/deploy-only.yml.example': b'name: Request approved Coolify deployment\n"on":\n  workflow_dispatch:\n    inputs:\n      reviewed_commit:\n        description: Full exact reviewed main commit\n        required: true\n        type: string\npermissions: {}\nconcurrency:\n  group: coolify-approved-deployment\n  cancel-in-progress: false\njobs:\n  request:\n    if: github.event_name == \'workflow_dispatch\' && github.ref == \'refs/heads/main\' && github.event.repository.private == true && github.repository != \'wtf403/template\' && github.repository_id != \'1510697349\' && github.actor == github.repository_owner && github.triggering_actor == github.repository_owner && github.event.sender.id == github.event.repository.owner.id && inputs.reviewed_commit == github.sha\n    runs-on: ubuntu-24.04\n    # Owner must create this environment and verify its required-reviewer and\n    # branch rules; never enable this workflow if those gates are unavailable.\n    environment: coolify\n    timeout-minutes: 5\n    permissions: {}\n    steps:\n      - name: Validate destination and request exactly one deployment\n        env:\n          DEPLOY_ENABLED: ${{ secrets.COOLIFY_DEPLOY_ENABLED }}\n          COOLIFY_URL: ${{ secrets.COOLIFY_URL }}\n          EXPECTED_HOSTNAME: ${{ secrets.COOLIFY_HOSTNAME }}\n          APP_UUID: ${{ secrets.COOLIFY_APP_UUID }}\n          API_TOKEN: ${{ secrets.COOLIFY_API_TOKEN }}\n          EXPECTED_IMAGE: ${{ secrets.COOLIFY_EXPECTED_IMAGE }}\n          ROLLBACK_IMAGE: ${{ secrets.COOLIFY_ROLLBACK_IMAGE }}\n          RECOVERY_RECEIPT: ${{ secrets.COOLIFY_RECOVERY_RECEIPT }}\n        shell: bash\n        run: |\n          set -euo pipefail\n          python3 - <<\'PY\'\n          import json, os, re, ssl, urllib.error, urllib.parse, urllib.request\n\n          def require(condition, message):\n              if not condition:\n                  raise SystemExit(message)\n\n          class NoRedirect(urllib.request.HTTPRedirectHandler):\n              def redirect_request(self, *args, **kwargs):\n                  return None\n\n          def image_ref(value):\n              m = re.fullmatch(r"([a-z0-9][a-z0-9._:/-]*)@sha256:([a-f0-9]{64})", value)\n              require(m and "/" in m[1] and "." in m[1].split("/")[0],\n                      "Use a fully qualified immutable registry image")\n              return m[1], m[2]\n\n          def configured_ref(app):\n              # Coolify documents digest values as sha256-<hex> in its Tag/Hash\n              # field. Current API source also normalizes the digest suffix.\n              name = app.get("docker_registry_image_name")\n              tag = app.get("docker_registry_image_tag")\n              if not isinstance(name, str) or not isinstance(tag, str):\n                  return None\n              if tag.startswith("sha256-") and re.fullmatch(r"sha256-[a-f0-9]{64}", tag):\n                  return name.removesuffix("@sha256") + "@sha256:" + tag[7:]\n              if name.endswith("@sha256") and re.fullmatch(r"[a-f0-9]{64}", tag):\n                  return name + ":" + tag\n              return None\n\n          def deploy():\n              require(os.environ.get("DEPLOY_ENABLED") == "true", "Deployment disabled")\n              token = os.environ.get("API_TOKEN", "")\n              uuid = os.environ.get("APP_UUID", "")\n              origin = os.environ.get("COOLIFY_URL", "").rstrip("/")\n              expected = os.environ.get("EXPECTED_IMAGE", "")\n              rollback = os.environ.get("ROLLBACK_IMAGE", "")\n              receipt = os.environ.get("RECOVERY_RECEIPT", "")\n              require(token and len(token) <= 4096 and all(33 <= ord(c) <= 126 for c in token), "Missing or invalid scoped token")\n              require(re.fullmatch(r"[A-Za-z0-9_-]{1,80}", uuid), "Invalid single application UUID")\n              require(re.fullmatch(r"[A-Za-z0-9_.:-]{1,120}", receipt), "Missing recovery receipt reference")\n              repo, _ = image_ref(expected)\n              previous_repo, _ = image_ref(rollback)\n              require(repo == previous_repo, "Rollback image must target the same registry repository")\n              require(not any(c.isspace() or c in "\\\\?#" for c in origin), "Invalid Coolify origin")\n              hostname = os.environ.get("EXPECTED_HOSTNAME", "")\n              require(len(hostname) <= 253 and "." in hostname\n                      and all(re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", label)\n                              for label in hostname.split(".")), "Missing independent reviewed hostname")\n              try:\n                  parsed = urllib.parse.urlsplit(origin)\n                  port = parsed.port\n              except ValueError:\n                  raise SystemExit("Invalid Coolify origin") from None\n              require(parsed.scheme == "https" and parsed.hostname == hostname and port in (None, 443)\n                      and parsed.netloc in (hostname, hostname + ":443")\n                      and not parsed.username and not parsed.password\n                      and not parsed.path and not parsed.query and not parsed.fragment,\n                      "Use the exact independently reviewed HTTPS hostname and standard TLS port")\n              # No redirect following, no raw response logging, no mutable config\n              # or credential changes, no arbitrary URLs from workflow inputs.\n              opener = urllib.request.build_opener(\n                      urllib.request.ProxyHandler({}), NoRedirect(),\n                      urllib.request.HTTPSHandler(context=ssl.create_default_context()))\n              def request(method, path, body=None):\n                  payload = None if body is None else json.dumps(body).encode()\n                  req = urllib.request.Request(origin + "/api/v1/" + path, data=payload, method=method,\n                          headers={"Authorization":"Bearer " + token,\n                                   "Accept":"application/json","Content-Type":"application/json"})\n                  try:\n                      with opener.open(req, timeout=20) as reply:\n                          require(reply.status == 200, "Unexpected Coolify response status")\n                          raw = reply.read(1024 * 1024 + 1)\n                          require(len(raw) <= 1024 * 1024, "Oversized Coolify response")\n                          return json.loads(raw)\n                  except (urllib.error.URLError, TimeoutError, ValueError):\n                      # Never report exception URLs, token values, or response bodies.\n                      raise SystemExit("Coolify request failed; inspect the authorized dashboard")\n              app = request("GET", "applications/" + uuid)\n              require(isinstance(app, dict) and app.get("uuid") == uuid\n                      and app.get("build_pack") == "dockerimage", "Destination is not the selected Docker Image application")\n              require(configured_ref(app) == expected, "Configured image does not match the approved immutable reference")\n              require(app.get("settings", {}).get("is_auto_deploy_enabled") is False,\n                      "Disable unintended auto-deploy in the selected application before release")\n              require(app.get("health_check_enabled") is True, "Require a reviewed application health check")\n              result = request("POST", "deploy", {"uuid":uuid,"force":False,"cancel_previous":"none"})\n              deployments = result.get("deployments") if isinstance(result, dict) else None\n              require(isinstance(deployments, list) and len(deployments) == 1, "Deployment receipt not uniquely confirmed")\n              row = deployments[0]\n              require(isinstance(row, dict) and row.get("resource_uuid") == uuid\n                      and re.fullmatch(r"[A-Za-z0-9_-]{1,80}", str(row.get("deployment_uuid",""))),\n                      "Deployment receipt does not identify the selected application")\n              with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:\n                  f.write("Deployment request queued; not a health or release verification.\\n\\n")\n                  f.write("Selected application matched; inspect the authorized dashboard for details.\\n")\n          if __name__ == "__main__":\n              deploy()\n          PY\n', 'deploy/coolify/deploy-source.yml.example': b'name: Request approved Coolify Git source build\n"on":\n  workflow_dispatch:\n    inputs:\n      reviewed_commit:\n        description: Full exact reviewed main commit\n        required: true\n        type: string\npermissions: {}\nconcurrency:\n  group: coolify-approved-deployment\n  cancel-in-progress: false\njobs:\n  request:\n    if: github.event_name == \'workflow_dispatch\' && github.ref == \'refs/heads/main\' && github.repository != \'wtf403/template\' && github.repository_id != \'1510697349\' && github.actor == github.repository_owner && github.triggering_actor == github.repository_owner && github.event.sender.id == github.event.repository.owner.id && inputs.reviewed_commit == github.sha\n    runs-on: ubuntu-24.04\n    # Owner must create this environment and verify its required-reviewer and\n    # branch rules; never enable this workflow if those gates are unavailable.\n    environment: coolify\n    timeout-minutes: 5\n    permissions: {}\n    steps:\n      - name: Validate destination and request exactly one deployment\n        env:\n          DEPLOY_ENABLED: ${{ secrets.COOLIFY_DEPLOY_ENABLED }}\n          COOLIFY_URL: ${{ secrets.COOLIFY_URL }}\n          EXPECTED_HOSTNAME: ${{ secrets.COOLIFY_HOSTNAME }}\n          APP_UUID: ${{ secrets.COOLIFY_APP_UUID }}\n          API_TOKEN: ${{ secrets.COOLIFY_API_TOKEN }}\n          EXPECTED_SHA: ${{ github.sha }}\n          EXPECTED_REPO: ${{ github.repository }}\n          RECOVERY_RECEIPT: ${{ secrets.COOLIFY_RECOVERY_RECEIPT }}\n        shell: bash\n        run: |\n          set -euo pipefail\n          python3 - <<\'PY\'\n          import json, os, re, ssl, urllib.error, urllib.parse, urllib.request\n\n          def require(condition, message):\n              if not condition:\n                  raise SystemExit(message)\n\n          class NoRedirect(urllib.request.HTTPRedirectHandler):\n              def redirect_request(self, *args, **kwargs):\n                  return None\n\n          def source_repo(value):\n              # Accept only exact GitHub repository coordinates; reject\n              # credentials, other hosts and custom paths.\n              if not isinstance(value, str):\n                  return None\n              for prefix in ("https://github.com/", "git@github.com:", "ssh://git@github.com/"):\n                  if value.startswith(prefix):\n                      value = value[len(prefix):]\n                      break\n              value = value.removesuffix(".git")\n              if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}", value):\n                  return None\n              return value.casefold()\n\n          def deploy():\n              require(os.environ.get("DEPLOY_ENABLED") == "true", "Deployment disabled")\n              token = os.environ.get("API_TOKEN", "")\n              uuid = os.environ.get("APP_UUID", "")\n              origin = os.environ.get("COOLIFY_URL", "").rstrip("/")\n              expected = os.environ.get("EXPECTED_SHA", "")\n              repo = source_repo(os.environ.get("EXPECTED_REPO", ""))\n              receipt = os.environ.get("RECOVERY_RECEIPT", "")\n              require(token and len(token) <= 4096 and all(33 <= ord(c) <= 126 for c in token), "Missing or invalid scoped token")\n              require(re.fullmatch(r"[A-Za-z0-9_-]{1,80}", uuid), "Invalid single application UUID")\n              require(re.fullmatch(r"[A-Za-z0-9_.:-]{1,120}", receipt), "Missing recovery receipt reference")\n              require(re.fullmatch(r"[a-f0-9]{40}", expected) and repo, "Missing reviewed GitHub source identity")\n              require(not any(c.isspace() or c in "\\\\?#" for c in origin), "Invalid Coolify origin")\n              hostname = os.environ.get("EXPECTED_HOSTNAME", "")\n              require(len(hostname) <= 253 and "." in hostname\n                      and all(re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", label)\n                              for label in hostname.split(".")), "Missing independent reviewed hostname")\n              try:\n                  parsed = urllib.parse.urlsplit(origin)\n                  port = parsed.port\n              except ValueError:\n                  raise SystemExit("Invalid Coolify origin") from None\n              require(parsed.scheme == "https" and parsed.hostname == hostname and port in (None, 443)\n                      and parsed.netloc in (hostname, hostname + ":443")\n                      and not parsed.username and not parsed.password\n                      and not parsed.path and not parsed.query and not parsed.fragment,\n                      "Use the exact independently reviewed HTTPS hostname and standard TLS port")\n              # No redirect following, no raw response logging, no mutable config\n              # or credential changes, no arbitrary URLs from workflow inputs.\n              opener = urllib.request.build_opener(\n                      urllib.request.ProxyHandler({}), NoRedirect(),\n                      urllib.request.HTTPSHandler(context=ssl.create_default_context()))\n              def request(method, path, body=None):\n                  payload = None if body is None else json.dumps(body).encode()\n                  req = urllib.request.Request(origin + "/api/v1/" + path, data=payload, method=method,\n                          headers={"Authorization":"Bearer " + token,\n                                   "Accept":"application/json","Content-Type":"application/json"})\n                  try:\n                      with opener.open(req, timeout=20) as reply:\n                          require(reply.status == 200, "Unexpected Coolify response status")\n                          raw = reply.read(1024 * 1024 + 1)\n                          require(len(raw) <= 1024 * 1024, "Oversized Coolify response")\n                          return json.loads(raw)\n                  except (urllib.error.URLError, TimeoutError, ValueError):\n                      # Never report exception URLs, token values, or response bodies.\n                      raise SystemExit("Coolify request failed; inspect the authorized dashboard")\n              app = request("GET", "applications/" + uuid)\n              require(isinstance(app, dict) and app.get("uuid") == uuid\n                      and app.get("build_pack") in ("dockerfile", "dockercompose"),\n                      "Destination is not a selected Git Dockerfile/Compose application")\n              require(source_repo(app.get("git_repository")) == repo\n                      and app.get("git_branch") == "main", "Selected application source is not this repository main")\n              # Coolify queues the configured Git ref, not the workflow SHA.\n              # Pin a reviewed main commit in Coolify before the protected\n              # dispatch, rather than accidentally deploying a later HEAD.\n              require(app.get("git_commit_sha") == expected,\n                      "Pin the reviewed main commit in the selected application before dispatch")\n              require(app.get("settings", {}).get("is_auto_deploy_enabled") is False,\n                      "Disable unintended auto-deploy in the selected application before release")\n              require(app.get("health_check_enabled") is True, "Require a reviewed application health check")\n              result = request("POST", "deploy", {"uuid":uuid,"force":False,"cancel_previous":"none"})\n              deployments = result.get("deployments") if isinstance(result, dict) else None\n              require(isinstance(deployments, list) and len(deployments) == 1, "Deployment receipt not uniquely confirmed")\n              row = deployments[0]\n              require(isinstance(row, dict) and row.get("resource_uuid") == uuid\n                      and re.fullmatch(r"[A-Za-z0-9_-]{1,80}", str(row.get("deployment_uuid",""))),\n                      "Deployment receipt does not identify the selected application")\n              with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:\n                  f.write("Deployment request queued; not a health or release verification.\\n\\n")\n                  f.write("Selected Git source matched and queued; inspect actual build revision, health and rollback in Coolify.\\n")\n          if __name__ == "__main__":\n              deploy()\n          PY\n'}
TEMPLATE_SHA256 = {'.dockerignore': '093cd3422a399e069643192c637a2b3667a0b64658957f0904dc34ee556810a8', 'Dockerfile': 'e60027f1f093cd2de123fc77073373587656e1a12e42cbf286f156e3541fdb94', '.github/workflows/build-only.yml': '3c8a7a07df3d94438fe2496f4fdfe8d7522c561e99bd0fe41501998af6cf2154', 'deploy/coolify/deploy-only.yml.example': '4a5698687338aacb3efd9a0ee44b15d24ab0cc2e268f26d8e2a7564f42c01a2b', 'deploy/coolify/deploy-source.yml.example': '87e0e63c3a29807729de800cdbe03bfcbb7850b92969d4c13347f32540439711'}


class ScaffoldError(Exception):
    """Expected refusal or incomplete operation."""


class UncertainApply(ScaffoldError):
    """An owned creation may need independent reconciliation."""


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def ident(info: os.stat_result) -> tuple[int, int]:
    return (info.st_dev, info.st_ino)


def file_snapshot(info: os.stat_result) -> tuple[int, ...]:
    return (*ident(info), info.st_mode, info.st_size, info.st_mtime_ns)


def directory_id(info: os.stat_result) -> tuple[int, ...]:
    return (*ident(info), info.st_mode)


def peek(fd: int, name: str) -> os.stat_result | None:
    try:
        return os.stat(name, dir_fd=fd, follow_symlinks=False)
    except FileNotFoundError:
        return None


def open_dir(fd: int, name: str) -> int:
    return os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)


def open_root(path: Path) -> int:
    """Open each path component without following a symlink."""
    current = os.open("/", os.O_RDONLY | os.O_DIRECTORY)
    try:
        for part in path.parts[1:]:
            following = open_dir(current, part)
            os.close(current)
            current = following
        return current
    except BaseException:
        os.close(current)
        raise


def output_parts(path: str) -> tuple[str, ...]:
    p = PurePosixPath(path)
    if p.is_absolute() or not p.parts or any(x in (".", "..", ".git") for x in p.parts):
        raise ScaffoldError("Invalid internal output path")
    return p.parts


def target_path(value: str) -> Path:
    if any(ord(character) < 32 or ord(character) == 127 for character in value):
        raise ScaffoldError("Target path cannot contain control characters")
    raw = Path(value).expanduser()
    if ".." in raw.parts:
        raise ScaffoldError("Target path cannot contain '..'")
    return Path(os.path.abspath(raw))


def repo_id(value: str) -> str:
    if not REPO_RE.fullmatch(value):
        raise ScaffoldError("Provide an explicit GitHub OWNER/REPO identity")
    name = value.split("/", 1)[1]
    if name in (".", "..") or name.lower().endswith(".git"):
        raise ScaffoldError("Invalid repository name")
    return value.lower()


def origin_id(value: str) -> str:
    """Recognize only standard GitHub URLs; never include raw remote in errors."""
    matched = re.fullmatch(
        r"(?:https://github\.com/|ssh://git@github\.com/|git@github\.com:)"
        r"([A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,104})",
        value,
        flags=re.ASCII,
    )
    if not matched:
        raise ScaffoldError("Origin must be a standard GitHub URL without embedded credentials")
    result = matched.group(1)
    if result.lower().endswith(".git"):
        result = result[:-4]
    return repo_id(result)


@dataclasses.dataclass(frozen=True)
class Candidate:
    data: bytes
    mode: int = 0o644


@dataclasses.dataclass(frozen=True)
class Entry:
    path: str
    state: str
    detail: str
    existing: tuple[int, ...] | None


@dataclasses.dataclass
class Plan:
    entries: list[Entry]
    directories: dict[str, tuple[int, ...] | None]
    other_workflows: tuple[str, ...]
    digest: str

    @property
    def has_conflicts(self) -> bool:
        return any(entry.state == "conflict" for entry in self.entries)


class Repository:
    def __init__(self, path: str, expected: str) -> None:
        if os.name != "posix" or not hasattr(os, "O_NOFOLLOW"):
            raise ScaffoldError("This source CLI requires POSIX no-follow filesystem operations")
        self.path = target_path(path)
        self.expected = repo_id(expected)
        if self.expected == "wtf403/template":
            raise ScaffoldError("The template repository itself is not a scaffold destination")
        try:
            self.fd = open_root(self.path)
        except OSError:
            raise ScaffoldError("Target must be a real directory without symlink components") from None
        try:
            self.root = ident(os.fstat(self.fd))
            dotgit = peek(self.fd, ".git")
            if dotgit is None or not stat.S_ISDIR(dotgit.st_mode):
                raise ScaffoldError("Select a regular Git checkout root, not a worktree, submodule or symlink")
            self.git_directory = directory_id(dotgit)
            self.git_files = self.metadata_snapshot()
            self.head, self.branch = self.git_identity()
        except BaseException:
            os.close(self.fd)
            raise

    def __enter__(self) -> Repository:
        return self

    def __exit__(self, *args: object) -> None:
        os.close(self.fd)

    def git(self, *args: str) -> str:
        # A fixed set of read-only metadata commands; no user config, repo
        # commands/hooks, token environment, network operations or raw stderr.
        env = {
            "PATH": os.defpath,
            "LC_ALL": "C",
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": os.devnull,
            "GIT_TERMINAL_PROMPT": "0",
            "GIT_OPTIONAL_LOCKS": "0",
        }
        try:
            result = subprocess.run(
                ["git", "-C", str(self.path), *args],
                env=env,
                text=True,
                capture_output=True,
                check=True,
                timeout=10,
            )
        except (OSError, subprocess.SubprocessError, UnicodeError):
            raise ScaffoldError("Could not read required local Git metadata") from None
        return result.stdout.strip()

    def metadata_snapshot(self) -> dict[str, tuple[int, ...]]:
        try:
            with contextlib.ExitStack() as stack:
                current = open_root(self.path)
                stack.callback(os.close, current)
                if ident(os.fstat(current)) != self.root:
                    raise ScaffoldError("Target root identity changed")
                dotgit = peek(current, ".git")
                if (dotgit is None or not stat.S_ISDIR(dotgit.st_mode)
                        or directory_id(dotgit) != self.git_directory):
                    raise ScaffoldError("Git metadata directory changed or became unsafe")
                metadata = open_dir(current, ".git")
                stack.callback(os.close, metadata)
                if directory_id(os.fstat(metadata)) != self.git_directory:
                    raise ScaffoldError("Git metadata directory changed")
                result = {}
                for name in ("HEAD", "config"):
                    info = peek(metadata, name)
                    if info is None or not stat.S_ISREG(info.st_mode):
                        raise ScaffoldError("Required Git metadata is not a regular file")
                    result[name] = file_snapshot(info)
                return result
        except OSError:
            raise ScaffoldError("Target root changed or became unsafe") from None

    def git_identity(self) -> tuple[str, str]:
        if self.metadata_snapshot() != self.git_files:
            raise ScaffoldError("Git metadata changed; generate and review a new plan")
        if self.git("rev-parse", "--show-toplevel") != str(self.path):
            raise ScaffoldError("Target must be the exact Git root")
        if self.git("rev-parse", "--show-superproject-working-tree"):
            raise ScaffoldError("Submodules are not scaffold destinations")
        origins = self.git("config", "--local", "--no-includes", "--get-all", "remote.origin.url").splitlines()
        if len(origins) != 1 or origin_id(origins[0]) != self.expected:
            raise ScaffoldError("The local origin does not match the explicit repository identity")
        head = self.git("rev-parse", "--verify", "HEAD^{commit}")
        if not re.fullmatch(r"[0-9a-f]{40}", head):
            raise ScaffoldError("Target requires a committed SHA-1 Git HEAD")
        try:
            branch = self.git("symbolic-ref", "--quiet", "HEAD")
        except ScaffoldError:
            raise ScaffoldError("Target must be on a named Git branch, not detached HEAD") from None
        if not branch.startswith("refs/heads/") or any(ord(c) < 32 or ord(c) == 127 for c in branch):
            raise ScaffoldError("Target requires a valid named Git branch")
        if self.metadata_snapshot() != self.git_files:
            raise ScaffoldError("Git metadata changed while inspecting; rerun plan")
        return head, branch

    def recheck(self) -> None:
        if self.git_identity() != (self.head, self.branch):
            raise ScaffoldError("Git HEAD or branch changed; generate and review a new plan")


CI_RESERVED = frozenset(("COOLIFY_URL", "COOLIFY_HOSTNAME", "COOLIFY_APP_UUID", "COOLIFY_API_TOKEN",
                         "COOLIFY_DEPLOY_ENABLED", "COOLIFY_EXPECTED_IMAGE",
                         "COOLIFY_ROLLBACK_IMAGE", "COOLIFY_RECOVERY_RECEIPT"))


def validate_names(runtime: list[str], private: list[str], *, app_names: set[str] | None = None) -> tuple[list[str], list[str]]:
    values = runtime + private
    if len(values) > 64 or len(values) != len(set(values)):
        raise ScaffoldError("Runtime names must be distinct (at most 64 total)")
    for value in values:
        if (
            not ENV_RE.fullmatch(value)
            or value.startswith(("GITHUB_", "RUNNER_", "ACTIONS_"))
            or value in CI_RESERVED
            or (value.startswith("COOLIFY_") and value not in (app_names or set()))
            or value in ("BASE_IMAGE", "EXPECTED_SHA", "REGISTRY_IMAGE", "API_TOKEN")
        ):
            raise ScaffoldError("Supply only valid app environment names, not values or reserved CI names")
    return sorted(runtime), sorted(private)


def candidates(expected: str, runtime: list[str], private: list[str], *, app_names: set[str] | None = None, include_deploy_example: bool = False, include_source_deploy_example: bool = False) -> dict[str, Candidate]:
    runtime, private = validate_names(runtime, private, app_names=app_names)
    result = {}
    templates = (TEMPLATES.items() if app_names is None else
                 (("deploy/coolify/deploy-only.yml.example", TEMPLATES["deploy/coolify/deploy-only.yml.example"]),)
                 if include_deploy_example else
                 (("deploy/coolify/deploy-source.yml.example", TEMPLATES["deploy/coolify/deploy-source.yml.example"]),)
                 if include_source_deploy_example else ())
    for target, data in templates:
        if sha(data) != TEMPLATE_SHA256[target]:
            raise ScaffoldError("Embedded template bytes changed; review the source")
        result[target] = Candidate(data)
    env = ["# Names only. Configure values in Coolify; never commit credentials.",
           "# Runtime non-secret names."]
    env += [f"{name}=" for name in runtime]
    env += ["", "# Runtime secret names (values supplied separately)."]
    env += [f"{name}=" for name in private]
    env += [""]
    result["deploy/coolify.env.example"] = Candidate("\n".join(env).encode())
    return result


def read_regular(fd: int, name: str, observed: os.stat_result, limit: int) -> bytes:
    if not stat.S_ISREG(observed.st_mode) or observed.st_size > limit:
        raise ScaffoldError("Refusing to read an unsafe or oversized source path")
    leaf = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
    try:
        current = os.fstat(leaf)
        if file_snapshot(current) != file_snapshot(observed):
            raise ScaffoldError("Path identity changed while inspecting")
        chunks = bytearray()
        while len(chunks) <= limit:
            piece = os.read(leaf, min(65536, limit + 1 - len(chunks)))
            if not piece:
                break
            chunks.extend(piece)
        if len(chunks) > limit or file_snapshot(os.fstat(leaf)) != file_snapshot(current):
            raise ScaffoldError("Path changed while inspecting")
        return bytes(chunks)
    finally:
        os.close(leaf)


def remember(dirs: dict[str, Any], path: str, value: Any) -> None:
    if path in dirs and dirs[path] != value:
        raise ScaffoldError("Directory state changed while planning; rerun")
    dirs[path] = value


def inspect(repo: Repository, path: str, desired: Candidate,
            dirs: dict[str, tuple[int, ...] | None]) -> Entry:
    current = os.dup(repo.fd)
    parts = output_parts(path)
    try:
        for i, part in enumerate(parts[:-1]):
            prefix = "/".join(parts[:i + 1])
            observed = peek(current, part)
            if observed is None:
                for j in range(i, len(parts) - 1):
                    remember(dirs, "/".join(parts[:j + 1]), None)
                return Entry(path, "create", "new path", None)
            if not stat.S_ISDIR(observed.st_mode):
                return Entry(path, "conflict", "parent is not a real directory", file_snapshot(observed))
            remember(dirs, prefix, directory_id(observed))
            following = open_dir(current, part)
            os.close(current)
            current = following
            if directory_id(os.fstat(current)) != directory_id(observed):
                raise ScaffoldError("Directory identity changed while planning")
        observed = peek(current, parts[-1])
        if observed is None:
            return Entry(path, "create", "new file", None)
        snapshot = file_snapshot(observed)
        if not stat.S_ISREG(observed.st_mode):
            return Entry(path, "conflict", "existing path is not a regular file", snapshot)
        if observed.st_size != len(desired.data):
            return Entry(path, "conflict", "existing bytes differ; no overwrite", snapshot)
        if read_regular(current, parts[-1], observed, len(desired.data)) != desired.data:
            return Entry(path, "conflict", "existing bytes differ; no overwrite", snapshot)
        return Entry(path, "reuse", "identical bytes; existing mode unchanged", snapshot)
    finally:
        os.close(current)


def plan_profile(desired: dict[str, Candidate]) -> str:
    if set(desired) == {"deploy/coolify.env.example"}:
        return "existing-app-env-v1"
    if set(desired) == {"deploy/coolify.env.example", "deploy/coolify/deploy-only.yml.example"}:
        return "existing-app-inert-deploy-v1"
    if set(desired) == {"deploy/coolify.env.example", "deploy/coolify/deploy-source.yml.example"}:
        return "existing-app-inert-source-deploy-v1"
    return PROFILE


def make_plan(repo: Repository, desired: dict[str, Candidate]) -> Plan:
    repo.recheck()
    dirs: dict[str, tuple[int, ...] | None] = {}
    entries = [inspect(repo, path, desired[path], dirs) for path in sorted(desired)]
    other_workflows: tuple[str, ...] = ()
    if plan_profile(desired) in ("existing-app-env-v1", "existing-app-inert-deploy-v1", "existing-app-inert-source-deploy-v1"):
        # Names only; preserve every existing workflow.
        other_workflows = tuple(sorted(name.removeprefix(".github/workflows/") for name in
            repo.git("ls-files", "--", ".github/workflows/").splitlines()
            if name.endswith((".yml", ".yaml"))))
    elif dirs.get(".github/workflows") is not None:
        workflow_fd, _ = parent_fd(repo, ".github/workflows/build-only.yml", dirs)
        try:
            other_workflows = tuple(sorted(
                name for name in os.listdir(workflow_fd)
                if name.lower().endswith((".yml", ".yaml")) and name != "build-only.yml"
            ))
        finally:
            os.close(workflow_fd)
    repo.recheck()
    bound = {
        "profile": plan_profile(desired),
        "repository": repo.expected,
        "root": str(repo.path),
        "root_identity": repo.root,
        "git_directory_identity": repo.git_directory,
        "git_metadata_identity": repo.git_files,
        "head": repo.head,
        "branch": repo.branch,
        "existing_unmanaged_workflows": other_workflows,
        "directories": dirs,
        "entries": [
            {**dataclasses.asdict(entry), "candidate_sha256": sha(desired[entry.path].data),
             "candidate_mode": desired[entry.path].mode}
            for entry in entries
        ],
    }
    return Plan(entries, dirs, other_workflows,
                sha(json.dumps(bound, sort_keys=True, separators=(",", ":")).encode()))


def parent_fd(repo: Repository, path: str,
              expected: dict[str, tuple[int, ...] | None] | None = None,
              created: dict[str, tuple[int, ...]] | None = None) -> tuple[int, str]:
    current = os.dup(repo.fd)
    parts = output_parts(path)
    try:
        for i, part in enumerate(parts[:-1]):
            prefix = "/".join(parts[:i + 1])
            observed = peek(current, part)
            if expected is None:
                wanted = directory_id(observed) if observed is not None else None
            else:
                wanted = created.get(prefix, expected.get(prefix)) if created is not None else expected.get(prefix)
            if observed is None:
                if wanted is not None or created is None:
                    raise ScaffoldError("Parent path changed or is missing")
                os.mkdir(part, 0o755, dir_fd=current)
                try:
                    observed = os.stat(part, dir_fd=current, follow_symlinks=False)
                except OSError:
                    raise UncertainApply("New parent identity could not be determined") from None
                wanted = directory_id(observed)
                if not stat.S_ISDIR(observed.st_mode):
                    raise UncertainApply("New parent identity is unsafe")
                created[prefix] = wanted
            elif wanted is None or directory_id(observed) != wanted:
                raise ScaffoldError("Parent directory changed after plan")
            if not stat.S_ISDIR(observed.st_mode):
                raise ScaffoldError("Parent is not a real directory")
            following = open_dir(current, part)
            os.close(current)
            current = following
            if directory_id(os.fstat(current)) != wanted:
                raise ScaffoldError("Parent directory changed during apply")
        return current, parts[-1]
    except BaseException:
        os.close(current)
        raise


def write_all(fd: int, data: bytes) -> None:
    view = memoryview(data)
    while view:
        consumed = os.write(fd, view)
        if consumed <= 0:
            raise OSError("short write")
        view = view[consumed:]


def create_file(parent: int, name: str, path: str, desired: Candidate,
                created: list[tuple[str, tuple[int, int]]]) -> None:
    # Publish a complete file by an exclusive hard link from an owned
    # temporary file in the same real directory. Never replace a name.
    temporary = ".coolify-scaffold-" + secrets.token_hex(16) + ".tmp"
    fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                 0o600, dir_fd=parent)
    identity = ident(os.fstat(fd))
    try:
        write_all(fd, desired.data)
        os.fchmod(fd, desired.mode)
        os.fsync(fd)
        os.link(temporary, name, src_dir_fd=parent, dst_dir_fd=parent, follow_symlinks=False)
        actual = peek(parent, name)
        if actual is None or ident(actual) != identity or not stat.S_ISREG(actual.st_mode):
            raise UncertainApply("New file identity is uncertain; inspect target")
        created.append((path, identity))
    finally:
        os.close(fd)
        actual = peek(parent, temporary)
        if actual is not None and ident(actual) == identity:
            try:
                os.unlink(temporary, dir_fd=parent)
            except OSError:
                raise UncertainApply("Temporary staging cleanup could not be confirmed") from None
        elif actual is not None:
            raise UncertainApply("Temporary staging path changed; inspect target")


def rollback(repo: Repository, desired: dict[str, Candidate],
             files: list[tuple[str, tuple[int, int]]],
             dirs: dict[str, tuple[int, ...]]) -> bool:
    """Only remove our exact still-identical creations; preserve outside changes."""
    complete = True
    for path, identity in reversed(files):
        try:
            fd, leaf = parent_fd(repo, path)
            try:
                info = peek(fd, leaf)
                if info is None:
                    continue
                if (ident(info) != identity or not stat.S_ISREG(info.st_mode)
                        or info.st_size != len(desired[path].data)
                        or read_regular(fd, leaf, info, len(desired[path].data)) != desired[path].data
                        or stat.S_IMODE(info.st_mode) != desired[path].mode):
                    complete = False
                    continue
                os.unlink(leaf, dir_fd=fd)
            finally:
                os.close(fd)
        except (OSError, ScaffoldError):
            complete = False
    for path, identity in reversed(list(dirs.items())):
        try:
            fd, leaf = parent_fd(repo, path)
            try:
                info = peek(fd, leaf)
                if info is None:
                    continue
                if directory_id(info) != identity or not stat.S_ISDIR(info.st_mode):
                    complete = False
                    continue
                os.rmdir(leaf, dir_fd=fd)
            finally:
                os.close(fd)
        except (OSError, ScaffoldError):
            complete = False
    return complete


def apply_plan(repo: Repository, desired: dict[str, Candidate], plan: Plan, expected: str) -> int:
    if not HEX_RE.fullmatch(expected) or plan.digest != expected:
        raise ScaffoldError("Plan digest mismatch; rerun plan and review exact current outputs")
    if plan.has_conflicts:
        raise ScaffoldError("Conflicts block every write; preserve existing files")
    current = make_plan(repo, desired)
    if current.digest != expected:
        raise ScaffoldError("Target or candidate drifted; rerun plan before writing")
    files: list[tuple[str, tuple[int, int]]] = []
    dirs: dict[str, tuple[int, ...]] = {}
    try:
        repo.recheck()
        for entry in plan.entries:
            if entry.state != "create":
                continue
            fd, leaf = parent_fd(repo, entry.path, plan.directories, dirs)
            try:
                if peek(fd, leaf) is not None:
                    raise ScaffoldError("Output appeared after planning; refusing overwrite")
                create_file(fd, leaf, entry.path, desired[entry.path], files)
            finally:
                os.close(fd)
        final = make_plan(repo, desired)
        prior_reuse = {entry.path: entry.existing for entry in plan.entries if entry.state == "reuse"}
        current_reuse = {entry.path: entry.existing for entry in final.entries if entry.path in prior_reuse}
        if (any(entry.state != "reuse" for entry in final.entries)
                or current_reuse != prior_reuse
                or final.other_workflows != plan.other_workflows):
            raise ScaffoldError("Post-apply source verification failed")
        return len(files)
    except (OSError, ScaffoldError, KeyboardInterrupt) as exc:
        restored = rollback(repo, desired, files, dirs)
        detail = ("own creations rolled back" if restored and not isinstance(exc, UncertainApply)
                  else "rollback incomplete; inspect target")
        raise ScaffoldError(f"Apply stopped ({detail}); no existing file was overwritten") from exc


def print_plan(repo: Repository, desired: dict[str, Candidate], plan: Plan) -> None:
    print(f"Repository: {repo.expected}\nTarget: {repo.path}\nHEAD: {repo.head}\nBranch: {repo.branch}")
    print(f"Profile: {plan_profile(desired)} (source only; no publication or deployment)")
    for entry in plan.entries:
        print(f"\n{entry.state.upper()} {entry.path}: {entry.detail}")
        if entry.state == "create":
            lines = desired[entry.path].data.decode("utf-8").splitlines(keepends=True)
            print("".join(difflib.unified_diff([], lines, fromfile="/dev/null",
                                               tofile="b/" + entry.path)), end="")
    if plan.other_workflows:
        print("\nExisting unmanaged workflows (names only, not audited or changed):")
        for path in plan.other_workflows:
            print("  " + json.dumps(".github/workflows/" + path))
        print("Review these independently for deployment conflicts before any release.")
    print(f"\nPlan SHA256: {plan.digest}")
    if plan.has_conflicts:
        print("State: conflict; apply cannot write any files.")
    else:
        print("State: source-only; all registry, deployment and application-specific gates remain unresolved.")


class SafeParser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        # argparse normally renders raw unexpected argv, including accidentally
        # supplied credential values. No user input in parser error output.
        self.print_usage(sys.stderr)
        self.exit(2, "Refused: invalid arguments; use --help and supply names only.\n")


def parse(argv: list[str] | None) -> argparse.Namespace:
    parser = SafeParser(description=__doc__)
    parser.add_argument("operation", nargs="?", choices=("plan", "apply"), default="plan",
                        help="plan (default) reports a diff; apply requires exact reviewed digest")
    parser.add_argument("--repo", required=True, help="explicit existing Git checkout root")
    parser.add_argument("--repo-id", required=True, help="expected owner/repo matching local GitHub origin")
    parser.add_argument("--runtime-env", action="append", default=[], metavar="NAME",
                        help="required app runtime non-secret variable name; names only")
    parser.add_argument("--runtime-secret", action="append", default=[], metavar="NAME",
                        help="required app runtime secret variable name; names only")
    deploy_examples = parser.add_mutually_exclusive_group()
    deploy_examples.add_argument("--include-deploy-example", action="store_true",
                        help="include legacy inactive immutable-image deploy example")
    deploy_examples.add_argument("--include-source-deploy-example", action="store_true",
                        help="include inactive Coolify Git source-build deploy example")
    parser.add_argument("--expect-plan", help="SHA256 from the current reviewed plan, apply only")
    parser.add_argument("--confirm-owned", action="store_true",
                        help="confirm you own or are authorized to modify the selected repository")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse(argv)
    try:
        if args.operation == "apply" and (not args.expect_plan or not args.confirm_owned):
            raise ScaffoldError("Apply requires --expect-plan and --confirm-owned")
        if args.operation == "plan" and (args.expect_plan or args.confirm_owned):
            raise ScaffoldError("Apply-only options are not accepted by plan")
        with Repository(args.repo, args.repo_id) as repo:
            existing = dockerfiles(repo)
            app_names = existing_app_names(repo) if existing else None
            desired = candidates(repo.expected, args.runtime_env, args.runtime_secret, app_names=app_names,
                                 include_deploy_example=args.include_deploy_example,
                                 include_source_deploy_example=args.include_source_deploy_example)
            plan = make_plan(repo, desired)
            if args.operation == "plan":
                if app_names is not None:
                    print_app_contract(app_names)
                print_plan(repo, desired, plan)
                return 2 if plan.has_conflicts else 0
            count = apply_plan(repo, desired, plan, args.expect_plan)
            print(f"Source only: created {count} file(s); all {len(desired)} files verified.")
            print("No Docker build, registry push, deployment, installation, git add, commit or push was performed.")
            return 0
    except ScaffoldError as exc:
        print(f"Refused: {exc}", file=sys.stderr)
    except (OSError, UnicodeError, ValueError):
        print("Refused: unsafe or unavailable filesystem/template metadata", file=sys.stderr)
    return 2



import shlex
import shutil

def prompt(label: str, default: str = "") -> str:
    suffix = f" [{default}]" if default else ""
    return input(f"{label}{suffix}: ").strip() or default


def yes(label: str, default: bool = False) -> bool:
    while True:
        answer = prompt(label + (" (Y/n)" if default else " (y/N)")).lower()
        if answer in ("", "y", "yes", "n", "no"):
            return default if not answer else answer.startswith("y")
        print("Please enter yes or no.")


def local_origin(path: Path) -> str:
    """Suggest only a validated slug, without emitting raw local Git config."""
    try:
        fd = open_root(path)
        try:
            git_fd = open_dir(fd, ".git")
            try:
                info = peek(git_fd, "config")
                if info is None or not stat.S_ISREG(info.st_mode):
                    return ""
                # Read only this explicit file, not user-wide settings or includes.
                result = subprocess.run(
                    ["git", "config", "--file", str(path / ".git" / "config"),
                     "--no-includes", "--get-all", "remote.origin.url"],
                    env={"PATH": os.defpath, "LC_ALL": "C", "GIT_CONFIG_NOSYSTEM": "1",
                         "GIT_CONFIG_GLOBAL": os.devnull, "GIT_TERMINAL_PROMPT": "0"},
                    capture_output=True, text=True, check=True, timeout=10,
                )
                lines = result.stdout.strip().splitlines()
                return origin_id(lines[0]) if len(lines) == 1 else ""
            finally:
                os.close(git_fd)
        finally:
            os.close(fd)
    except (OSError, UnicodeError, subprocess.SubprocessError, ScaffoldError):
        return ""


def dockerfiles(repo: Repository) -> list[str]:
    """Inspect names only: Git-visible recipes plus root/first-level names."""
    paths = repo.git(
        "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--",
        ":(glob,icase)**/Dockerfile*", ":(glob,icase)**/Containerfile*",
        ":(glob,icase)**/compose*.yaml", ":(glob,icase)**/compose*.yml",
        ":(glob,icase)**/docker-compose*.yaml", ":(glob,icase)**/docker-compose*.yml",
    )
    detected = {name for name in paths.split("\0") if name}
    filenames = ("Dockerfile", "Containerfile")
    for name in filenames:
        if peek(repo.fd, name) is not None:
            detected.add(name)
    for child in sorted(os.listdir(repo.fd))[:256]:
        if child.startswith(".") or child in ("node_modules", "vendor", "dist", "build"):
            continue
        try:
            sub = open_dir(repo.fd, child)
        except OSError:
            continue
        try:
            for name in filenames:
                if peek(sub, name) is not None:
                    detected.add(f"{child}/{name}")
        finally:
            os.close(sub)
    return sorted(detected)


def existing_app_names(repo: Repository) -> set[str]:
    """Extract *names only* from bounded tracked Compose source at exact HEAD.

    A declaration is not a semantic configuration audit. Never read env files,
    runtime state, credentials or untracked file contents.
    """
    discovered: set[str] = set()
    paths = repo.git("ls-tree", "-r", "--name-only", repo.head).splitlines()
    compose = [p for p in paths if re.fullmatch(
        r"(?:[A-Za-z0-9_.-]+/)*(?:docker-)?compose[A-Za-z0-9_.-]*\.ya?ml(?:\.example)?", p, re.I)]
    if len(compose) > 32:
        raise ScaffoldError("Too many Compose files; review application contract manually")
    for path in compose:
        ref = repo.head + ":" + path
        if repo.git("cat-file", "-t", ref) != "blob" or int(repo.git("cat-file", "-s", ref)) > 256 * 1024:
            raise ScaffoldError("Unsafe or oversized tracked Compose input")
        text = repo.git("show", ref)
        discovered.update(re.findall(r"\$\{([A-Z][A-Z0-9_]{0,127})(?=[:?+}\-])", text))
        discovered.update(re.findall(r"(?m)^\s+([A-Z][A-Z0-9_]{0,127})\s*:", text))
    return {value for value in discovered if value not in CI_RESERVED
            and not value.startswith(("GITHUB_", "RUNNER_", "ACTIONS_"))}


def print_app_contract(app_names: set[str]) -> None:
    print("Tracked Compose variable/key names (including examples; not a semantic audit):")
    for name in sorted(app_names):
        print("  " + name)
    print("Supply runtime and secret names only; classify these independently. CI control names remain reserved.")

def github_check() -> None:
    if not shutil.which("gh"):
        print("GitHub CLI is not installed. Install it separately before release setup.")
        return
    if not yes("Check existing GitHub CLI sign-in with GitHub now?"):
        print("GitHub sign-in not checked; release setup remains pending.")
        return
    try:
        result = subprocess.run(
            ["gh", "auth", "status", "--hostname", "github.com"],
            env=dict(os.environ, GH_PROMPT_DISABLED="1", GH_DEBUG=""),
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=15,
        )
    except (OSError, subprocess.SubprocessError):
        print("GitHub CLI sign-in could not be checked.")
        return
    if result.returncode == 0:
        print("GitHub CLI reports an active sign-in; target permission remains unverified.")
    else:
        print("Sign-in not confirmed. Run `gh auth login --hostname github.com` yourself if needed.")
    print("No account changes made, no token printed or collected.")


def host_step() -> None:
    print("Destination values are configured only by the owner in GitHub's protected coolify environment.")
    print("Do not enter a host, app UUID, token, or approval values here.")
    print("Required SECRET NAMES: COOLIFY_URL, COOLIFY_HOSTNAME, COOLIFY_APP_UUID, COOLIFY_API_TOKEN,")
    print("  COOLIFY_RECOVERY_RECEIPT (approved recovery for the selected application).")
    print("Legacy registry-image route additionally requires COOLIFY_EXPECTED_IMAGE and COOLIFY_ROLLBACK_IMAGE.")
    print("Keep the COOLIFY_DEPLOY_ENABLED secret absent or false until exact release review.")
    print("Select the actual authorized Git-backed Dockerfile/Compose Application and domain in Coolify separately.")


def names_step(app_names: set[str] | None = None) -> tuple[list[str], list[str]]:
    while True:
        runtime = prompt("Runtime variable names, space-separated (optional)").split()
        private = prompt("Runtime secret NAMES, never values (optional)").split()
        try:
            return validate_names(runtime, private, app_names=app_names)
        except ScaffoldError:
            print("Invalid or duplicate names; supply uppercase names only, no values.")


def adaptation_guidance(repo: Repository, existing: list[str]) -> None:
    """Offer a source review checklist, without inventing deployment wiring."""
    print("Existing Docker/Compose wiring requires an application-specific setup.")
    print("No stock Dockerfile or active workflow will be generated or applied. A names-only environment example and optional inactive deploy example may be created after explicit plan approval.")
    print("Next: review the existing build context, pinned base/dependencies, "
          "application command, actual health check, and existing workflows.")
    print("Use GitHub main as source. Let Coolify build the application directly; Actions only requests the reviewed deployment.")
    print("In Coolify: choose the actual Git-backed Dockerfile/Compose Application; confirm build context, main revision, app domain, real health and runtime variables; disable auto-deploy if Actions is the trigger. Check rollback readiness separately. No host action is taken here.")


def wizard_main() -> int:
    print("Coolify — guided source setup (review first)")
    try:
        print("\n1/5  Target repository")
        path = target_path(prompt("Exact Git checkout root", str(Path.cwd())))
        identity = prompt("Confirm GitHub owner/repo", local_origin(path))
        with Repository(str(path), identity) as repo:
            print("Local origin matches; all remotes are preserved. Ownership/remote permissions are not verified.")
            print("\n2/5  Dockerfile and GitHub Actions")
            existing = dockerfiles(repo)
            if existing:
                print("Existing Docker/Compose files (Git-visible plus root/first-level):")
                for name in existing:
                    print("  " + json.dumps(name))
                print("Preserve existing application wiring; independent source adaptation required.")
            else:
                print("No standard Git-visible Docker/Compose file or root/first-level Dockerfile found.")
            if not existing:
                print("The proposed Dockerfile is a stock example, not your application.")
            print("GitHub Actions only: preserve app-specific workflow; no registry publish or deployment by this wizard." if existing else "GitHub Actions only: manual private-main candidate build and inert deploy example; no registry publish.")
            print("\n3/5  GitHub CLI")
            github_check()
            print("\n4/5  Deployment host and runtime names")
            host_step()
            app_names = existing_app_names(repo) if existing else None
            if app_names is not None:
                print_app_contract(app_names)
            runtime, private = names_step(app_names)
            print("\n5/5  Review plan")
            if existing:
                adaptation_guidance(repo, existing)
            include_source_deploy_example = bool(existing) and yes("Include the inactive Git source-build deployment example?")
            desired = candidates(repo.expected, runtime, private, app_names=app_names,
                                 include_source_deploy_example=include_source_deploy_example)
            plan = make_plan(repo, desired)
            print_plan(repo, desired, plan)
            if plan.has_conflicts:
                print("No apply suggestion: resolve conflicts and re-review.")
            else:
                flags = ["apply", "--repo", str(repo.path), "--repo-id", repo.expected]
                for name in runtime:
                    flags.extend(("--runtime-env", name))
                for name in private:
                    flags.extend(("--runtime-secret", name))
                if include_source_deploy_example:
                    flags.append("--include-source-deploy-example")
                flags.extend(("--expect-plan", plan.digest, "--confirm-owned"))
                print("Only after review, apply here or rerun the same launcher/source revision with:")
                print("  " + shlex.join(flags))
                if yes("Create reviewed source files now (local source only)?"):
                    if not yes("Do you own or have authorization to edit this repository?"):
                        print("Apply cancelled. No target changes made.")
                        return 0
                    digest = prompt("Paste the reviewed Plan SHA256")
                    if bool(dockerfiles(repo)) != bool(existing):
                        raise ScaffoldError("Docker/Compose wiring changed; rerun setup and review")
                    count = apply_plan(repo, desired, plan, digest)
                    print(f"Source setup complete: created {count} file(s); all {len(desired)} verified.")
                    print("No Git settings, credentials, builds, registry publication or deployment changed.")
                    return 0
            print("Preview complete. No files, Git settings, credentials, or deployments changed.")
            return 2 if plan.has_conflicts else 0
    except (KeyboardInterrupt, EOFError):
        print("\nCancelled. No target changes made.")
        return 2
    except ScaffoldError as exc:
        print(f"Refused: {exc}", file=sys.stderr)
    except (OSError, UnicodeError, ValueError):
        print("Refused: unsafe or unavailable metadata.", file=sys.stderr)
    return 2


if __name__ == "__main__":
    if len(sys.argv) == 1 or sys.argv[1:] == ["wizard"]:
        try:
            # The shell script may itself be supplied through a pipe.
            sys.stdin = open("/dev/tty", "r")
        except OSError:
            print("Interactive setup needs a terminal; use --repo and --repo-id for a read-only preview.", file=sys.stderr)
            raise SystemExit(2)
        raise SystemExit(wizard_main())
    raise SystemExit(main(sys.argv[1:]))

COOLIFY_EMBEDDED_PYTHON_1
