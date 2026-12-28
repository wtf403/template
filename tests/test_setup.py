"""Offline scaffold and fail-closed secret-bound deployment contract checks."""
import ast
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import textwrap
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SETUP = ROOT / "setup.sh"
BODY = SETUP.read_text().split("<<'COOLIFY_EMBEDDED_PYTHON_1'\n", 1)[1].rsplit("\nCOOLIFY_EMBEDDED_PYTHON_1", 1)[0]
TREE = ast.parse(BODY)


def embedded(name):
    assignment = next(n for n in TREE.body if isinstance(n, ast.Assign)
                      and any(isinstance(t, ast.Name) and t.id == name for t in n.targets))
    return ast.literal_eval(assignment.value)


TEMPLATES = embedded("TEMPLATES")
WORKFLOW = TEMPLATES["deploy/coolify/deploy-only.yml.example"].decode()


class SourceContract(unittest.TestCase):
    def test_exact_template_integrity(self):
        self.assertEqual(embedded("TEMPLATE_SHA256"),
                         {k: hashlib.sha256(v).hexdigest() for k, v in TEMPLATES.items()})
        self.assertEqual(TEMPLATES[".github/workflows/build-only.yml"],
                         (ROOT / ".github/workflows/build-only.yml").read_bytes())
        self.assertNotIn("vars.", WORKFLOW)
        self.assertIn("environment: coolify", WORKFLOW)
        self.assertIn("inputs.reviewed_commit == github.sha", WORKFLOW)
        self.assertIn("github.actor == github.repository_owner", WORKFLOW)
        self.assertEqual(set(re.findall(r"secrets\.([A-Z_]+)", WORKFLOW)),
                         {"COOLIFY_DEPLOY_ENABLED", "COOLIFY_URL", "COOLIFY_HOSTNAME",
                          "COOLIFY_APP_UUID", "COOLIFY_API_TOKEN", "COOLIFY_EXPECTED_IMAGE",
                          "COOLIFY_ROLLBACK_IMAGE", "COOLIFY_RECOVERY_RECEIPT"})
        self.assertNotIn('f.write("Resource:', WORKFLOW)

    def test_disabled_and_incomplete_config_never_open_network(self):
        # Compile only the inactive embedded request step; no subprocess or
        # network is executed. With complete mocked-looking but mismatched
        # destination, the independent hostname gate must refuse immediately.
        source = textwrap.dedent(WORKFLOW.split("python3 - <<'PY'\n", 1)[1].rsplit("\n          PY", 1)[0])
        ns = {"__name__": "source_only_test"}
        exec(compile(source, "<inactive-fixture>", "exec"), ns)
        fixture = {"DEPLOY_ENABLED":"true", "API_TOKEN":"fictional",
                   "APP_UUID":"synthetic-app", "COOLIFY_URL":"https://wrong.invalid",
                   "EXPECTED_HOSTNAME":"approved.invalid",
                   "EXPECTED_IMAGE":"registry.invalid/fixture@sha256:"+"a"*64,
                   "ROLLBACK_IMAGE":"registry.invalid/fixture@sha256:"+"b"*64,
                   "RECOVERY_RECEIPT":"reviewed-stateless"}
        with patch("urllib.request.build_opener", side_effect=AssertionError("network is forbidden")):
            for env in ({}, {"DEPLOY_ENABLED":"true"}, fixture):
                with self.subTest(case=len(env)), patch.dict(os.environ, env, clear=True):
                    with self.assertRaises(SystemExit):
                        ns["deploy"]()


class GitSourceContract(unittest.TestCase):
    def test_source_contract_is_request_only_and_legacy_unchanged(self):
        workflow = TEMPLATES["deploy/coolify/deploy-source.yml.example"].decode()
        self.assertNotIn("vars.", workflow)
        self.assertNotIn("docker build", workflow)
        self.assertNotIn("docker push", workflow)
        self.assertNotIn("COOLIFY_EXPECTED_IMAGE", workflow)
        self.assertIn("environment: coolify", workflow)
        self.assertIn("inputs.reviewed_commit == github.sha", workflow)
        self.assertIn("github.actor == github.repository_owner", workflow)
        self.assertEqual(set(re.findall(r"secrets\.([A-Z_]+)", workflow)),
                         {"COOLIFY_DEPLOY_ENABLED", "COOLIFY_URL", "COOLIFY_HOSTNAME",
                          "COOLIFY_APP_UUID", "COOLIFY_API_TOKEN", "COOLIFY_RECOVERY_RECEIPT"})
        source = textwrap.dedent(workflow.split("python3 - <<'PY'\n", 1)[1].rsplit("\n          PY", 1)[0])
        ns = {"__name__": "source_only_test"}
        exec(compile(source, "<inactive-source-fixture>", "exec"), ns)
        sha = "a" * 40
        base = {"DEPLOY_ENABLED": "true", "API_TOKEN": "fictional",
                "APP_UUID": "synthetic-app", "COOLIFY_URL": "https://approved.invalid",
                "EXPECTED_HOSTNAME": "approved.invalid", "EXPECTED_REPO": "fictional/app",
                "EXPECTED_SHA": sha, "RECOVERY_RECEIPT": "reviewed-stateless"}
        app = {"uuid": "synthetic-app", "build_pack": "dockerfile",
               "git_repository": "git@github.com:fictional/app.git", "git_branch": "main",
               "git_commit_sha": sha, "health_check_enabled": True,
               "settings": {"is_auto_deploy_enabled": False}}
        class Response:
            status = 200
            def __init__(self, result): self.result = result
            def __enter__(self): return self
            def __exit__(self, *args): return False
            def read(self, *args): return json.dumps(self.result).encode()
        class MockOpener:
            def __init__(self, metadata):
                self.app, self.calls = metadata, []
            def open(self, req, timeout):
                self.calls.append((req.get_method(), req.full_url, req.data))
                if req.get_method() == "GET":
                    return Response(self.app)
                return Response({"deployments":[{"resource_uuid":"synthetic-app","deployment_uuid":"fictional-release"}]})
        with tempfile.TemporaryDirectory() as tmp:
            env = {**base, "GITHUB_STEP_SUMMARY": str(Path(tmp)/"receipt")}
            for bad in ({"git_repository":"https://github.com/other/app.git"},
                        {"git_commit_sha":"HEAD"},
                        {"git_branch":"development"},
                        {"build_pack":"dockerimage"},
                        {"health_check_enabled":False},
                        {"settings":{"is_auto_deploy_enabled":True}}):
                with self.subTest(refused=list(bad)), patch.dict(os.environ,env,clear=True):
                    opener = MockOpener({**app, **bad})
                    with patch("urllib.request.build_opener", return_value=opener):
                        with self.assertRaises(SystemExit):
                            ns["deploy"]()
                    self.assertEqual([row[0] for row in opener.calls], ["GET"])
            for build_pack in ("dockerfile", "dockercompose"):
                with self.subTest(build_pack=build_pack), patch.dict(os.environ,env,clear=True):
                    opener = MockOpener({**app, "build_pack":build_pack})
                    with patch("urllib.request.build_opener", return_value=opener):
                        ns["deploy"]()
                    self.assertEqual([row[0] for row in opener.calls], ["GET","POST"])
                    self.assertEqual(json.loads(opener.calls[1][2]), {"uuid":"synthetic-app","force":False,"cancel_previous":"none"})
                    self.assertNotIn("synthetic-app", Path(env["GITHUB_STEP_SUMMARY"]).read_text())
        with patch("urllib.request.build_opener", side_effect=AssertionError("network forbidden")):
            for fixture in ({}, {**base, "COOLIFY_URL":"https://wrong.invalid"}):
                with patch.dict(os.environ, fixture, clear=True):
                    with self.assertRaises(SystemExit):
                        ns["deploy"]()


class SetupDryRun(unittest.TestCase):
    def test_existing_app_opt_in_idempotency_and_no_overwrite(self):
        with tempfile.TemporaryDirectory(prefix="template-fixture.", dir="/tmp") as directory:
            repo = Path(directory) / "repo"; repo.mkdir()
            def git(*args):
                subprocess.run(["git", "-C", str(repo), *args], check=True,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            git("init", "-q", "-b", "main")
            git("remote", "add", "origin", "https://github.com/example-owner/example-app.git")
            docker = repo/"Dockerfile"; docker.write_text("# Existing synthetic recipe\n")
            git("add", "Dockerfile")
            git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                "-c", "core.hooksPath=/dev/null", "commit", "-qm", "fixture")
            def run(action, *more):
                return subprocess.run(["bash", str(SETUP), action, "--repo", str(repo),
                                       "--repo-id", "example-owner/example-app", *more],
                                      check=False, capture_output=True, text=True)
            ordinary = run("plan")
            self.assertEqual(ordinary.returncode, 0, ordinary.stderr)
            self.assertNotIn("CREATE deploy/coolify/deploy-only.yml.example", ordinary.stdout)
            plan = run("plan", "--include-deploy-example")
            self.assertEqual(plan.returncode, 0, plan.stderr)
            digest = re.search(r"Plan SHA256: ([a-f0-9]{64})", plan.stdout).group(1)
            self.assertFalse((repo/"deploy").exists())
            result = run("apply", "--include-deploy-example", "--expect-plan", digest, "--confirm-owned")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse((repo/".github").exists())
            example = repo/"deploy/coolify/deploy-only.yml.example"
            self.assertEqual(example.read_bytes(), TEMPLATES["deploy/coolify/deploy-only.yml.example"])
            self.assertEqual(docker.read_text(), "# Existing synthetic recipe\n")
            again = run("plan", "--include-deploy-example")
            self.assertEqual(again.returncode, 0, again.stderr)
            digest = re.search(r"Plan SHA256: ([a-f0-9]{64})", again.stdout).group(1)
            again = run("apply", "--include-deploy-example", "--expect-plan", digest, "--confirm-owned")
            self.assertEqual(again.returncode, 0, again.stderr)
            self.assertIn("created 0 file(s)", again.stdout)
            example.write_text("existing synthetic customization\n")
            conflict = run("plan", "--include-deploy-example")
            self.assertNotEqual(conflict.returncode, 0)
            self.assertEqual(example.read_text(), "existing synthetic customization\n")
            source_plan = run("plan", "--include-source-deploy-example")
            self.assertEqual(source_plan.returncode, 0, source_plan.stderr)
            source_digest = re.search(r"Plan SHA256: ([a-f0-9]{64})", source_plan.stdout).group(1)
            result = run("apply", "--include-source-deploy-example", "--expect-plan", source_digest, "--confirm-owned")
            self.assertEqual(result.returncode, 0, result.stderr)
            source_example = repo/"deploy/coolify/deploy-source.yml.example"
            self.assertEqual(source_example.read_bytes(), TEMPLATES["deploy/coolify/deploy-source.yml.example"])
            source_again = run("plan", "--include-source-deploy-example")
            self.assertEqual(source_again.returncode, 0, source_again.stderr)
            source_digest = re.search(r"Plan SHA256: ([a-f0-9]{64})", source_again.stdout).group(1)
            repeated = run("apply", "--include-source-deploy-example", "--expect-plan", source_digest, "--confirm-owned")
            self.assertEqual(repeated.returncode, 0, repeated.stderr)
            self.assertIn("created 0 file(s)", repeated.stdout)
            source_example.write_text("existing synthetic source customization\n")
            conflict = run("plan", "--include-source-deploy-example")
            self.assertNotEqual(conflict.returncode, 0)
            self.assertEqual(source_example.read_text(), "existing synthetic source customization\n")
            self.assertEqual(example.read_text(), "existing synthetic customization\n")
            self.assertFalse((repo/".github").exists())
            self.assertEqual(docker.read_text(), "# Existing synthetic recipe\n")


if __name__ == "__main__":
    unittest.main()
