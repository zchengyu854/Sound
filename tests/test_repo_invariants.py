import ast
import os
import re
import subprocess
import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parent.parent


class RepoInvariantsTests(unittest.TestCase):
    def test_realtime_runtime_has_no_model_or_io_imports(self):
        tree = ast.parse((REPO_ROOT / "realtime_runtime.py").read_text(encoding="utf-8"))
        allowed = {
            "__future__",
            "collections",
            "dataclasses",
            "enum",
            "itertools",
            "math",
            "re",
            "threading",
            "typing",
        }
        imported = set()
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                for alias in node.names:
                    imported.add(alias.name.split(".")[0])
            elif isinstance(node, ast.ImportFrom) and node.module:
                imported.add(node.module.split(".")[0])
        forbidden = imported - allowed
        self.assertEqual(
            forbidden,
            set(),
            f"realtime_runtime.py must stay pure logic with no model/IO imports; found: {sorted(forbidden)}",
        )

    def test_mac_repo_has_no_training_web_or_training_routes(self):
        self.assertFalse(
            (REPO_ROOT / "training_web").exists(),
            "Mac main branch must not contain training_web/",
        )
        source = (REPO_ROOT / "voice_app.py").read_text(encoding="utf-8")
        tree = ast.parse(source)
        training_routes = []
        for node in ast.walk(tree):
            if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
                if node.func.attr in {"get", "post", "put", "delete", "patch", "api_route", "mount"}:
                    if node.args and isinstance(node.args[0], ast.Constant) and isinstance(node.args[0].value, str):
                        path = node.args[0].value
                        if path in ("/training", "/api/training") or path.startswith(("/training/", "/api/training/")):
                            training_routes.append(path)
        self.assertEqual(
            training_routes,
            [],
            f"Mac voice_app.py must not register training routes: {training_routes}",
        )

    def test_voice_app_binds_localhost_single_worker_without_reload(self):
        tree = ast.parse((REPO_ROOT / "voice_app.py").read_text(encoding="utf-8"))
        uvicorn_calls = [
            node
            for node in ast.walk(tree)
            if isinstance(node, ast.Call)
            and isinstance(node.func, ast.Attribute)
            and node.func.attr == "run"
            and isinstance(node.func.value, ast.Name)
            and node.func.value.id == "uvicorn"
        ]
        self.assertEqual(len(uvicorn_calls), 1, "Expected exactly one uvicorn.run(...) entrypoint in voice_app.py")
        kwargs = {kw.arg: kw.value for kw in uvicorn_calls[0].keywords if kw.arg}

        self.assertIn("host", kwargs)
        self.assertIsInstance(kwargs["host"], ast.Constant)
        self.assertEqual(kwargs["host"].value, "127.0.0.1")

        if "reload" in kwargs:
            self.assertIsInstance(kwargs["reload"], ast.Constant)
            self.assertFalse(kwargs["reload"].value, "voice_app.py must not enable reload")
        if "workers" in kwargs:
            self.assertIsInstance(kwargs["workers"], ast.Constant)
            self.assertEqual(kwargs["workers"].value, 1, "voice_app.py must run as a single process")

    def test_mac_app_avoids_raw_swiftui_state_macro(self):
        swift_root = REPO_ROOT / "mac_app" / "Sources"
        if not swift_root.exists():
            self.skipTest("mac_app/Sources not present")
        raw_state_pattern = re.compile(r"^\s*(?:private\s+|fileprivate\s+|internal\s+)?@State\b")
        offenders = []
        for path in sorted(swift_root.rglob("*.swift")):
            for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
                if raw_state_pattern.search(line):
                    offenders.append(f"{path.relative_to(REPO_ROOT)}:{lineno}: {line.strip()}")
        self.assertEqual(
            offenders,
            [],
            "Use @ViewState (SwiftUI.State) instead of @State for CommandLineTools builds:\n"
            + "\n".join(offenders),
        )

    def test_check_script_exists_and_valid_shell(self):
        script = REPO_ROOT / "scripts" / "check.sh"
        self.assertTrue(script.is_file(), "scripts/check.sh must exist as the unified verification entrypoint")
        self.assertTrue(os.access(script, os.X_OK), "scripts/check.sh must be executable")
        res = subprocess.run(["bash", "-n", str(script)], capture_output=True, text=True)
        self.assertEqual(res.returncode, 0, f"scripts/check.sh syntax error: {res.stderr}")


if __name__ == "__main__":
    unittest.main()
