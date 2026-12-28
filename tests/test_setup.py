"""Offline scaffold and fail-closed secret-bound deployment contract checks."""
import ast
import hashlib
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


if __name__ == "__main__":
    unittest.main()
