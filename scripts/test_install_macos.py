#!/usr/bin/env python3
import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
INSTALL_SCRIPT = REPO_ROOT / "scripts" / "install-macos.sh"


def write_executable(path: Path, content: str) -> Path:
    path.write_text(content, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    return path


class InstallMacOSTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmpdir = tempfile.TemporaryDirectory()
        self.tmp = Path(self.tmpdir.name)
        self.log_file = self.tmp / "calls.log"
        self.log_file.write_text("", encoding="utf-8")

    def tearDown(self) -> None:
        self.tmpdir.cleanup()

    def _run_bash_snippet(self, snippet: str, env_overrides: dict[str, str]) -> subprocess.CompletedProcess[str]:
        env = os.environ.copy()
        env.update(env_overrides)
        env["PKS_INSTALL_SOURCE_ONLY"] = "1"
        cmd = f'source "{INSTALL_SCRIPT}"\n{snippet}'
        return subprocess.run(
            ["bash", "-euo", "pipefail", "-c", cmd],
            cwd=str(REPO_ROOT),
            env=env,
            text=True,
            capture_output=True,
            check=False,
        )

    def test_script_syntax_and_rollback_created_after_port_release(self) -> None:
        syntax = subprocess.run(
            ["bash", "-n", str(INSTALL_SCRIPT)],
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(syntax.returncode, 0, syntax.stderr)
        text = INSTALL_SCRIPT.read_text(encoding="utf-8")
        stop_idx = text.index("if ! stop_daemon_and_wait_port; then")
        rollback_idx = text.index('rollback="$(mktemp -d "$DEST/.rollback-XXXXXX")"')
        self.assertLess(
            stop_idx,
            rollback_idx,
            "rollback directory should only be created after port release succeeds",
        )

    def test_default_port_wait_budget_exceeds_legacy_three_seconds(self) -> None:
        res = self._run_bash_snippet(
            'printf "%s %s\\n" "$PORT_WAIT_ATTEMPTS" "$PORT_WAIT_INTERVAL_SECONDS"',
            {},
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        attempts_str, interval_str = res.stdout.strip().split()
        total_seconds = int(attempts_str) * float(interval_str)
        self.assertGreaterEqual(total_seconds, 10.0)

    def test_wait_for_port_release_succeeds_after_slow_shutdown(self) -> None:
        counter_file = self.tmp / "lsof_count"
        counter_file.write_text("0", encoding="utf-8")
        fake_lsof = write_executable(
            self.tmp / "fake_lsof",
            f"""#!/usr/bin/env bash
c="$(cat "{counter_file}")"
c=$((c + 1))
printf '%s' "$c" > "{counter_file}"
if [[ "$c" -le 4 ]]; then
  echo "node 12345 greyson 21u IPv4 0x1 0t0 TCP 127.0.0.1:3217 (LISTEN)"
  exit 0
fi
exit 1
""",
        )
        fake_launchctl = write_executable(
            self.tmp / "fake_launchctl",
            f"""#!/usr/bin/env bash
echo "launchctl $*" >> "{self.log_file}"
exit 0
""",
        )
        res = self._run_bash_snippet(
            "stop_daemon_and_wait_port",
            {
                "PKS_LSOF_BIN": str(fake_lsof),
                "PKS_LAUNCHCTL_BIN": str(fake_launchctl),
                "PKS_PORT_WAIT_ATTEMPTS": "6",
                "PKS_PORT_WAIT_INTERVAL_SECONDS": "0.01",
            },
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(int(counter_file.read_text(encoding="utf-8")), 5)
        calls = self.log_file.read_text(encoding="utf-8").splitlines()
        self.assertEqual(len(calls), 1)
        self.assertTrue(calls[0].startswith("launchctl bootout "))

    def test_port_busy_abort_restarts_with_kickstart_and_verifies_health(self) -> None:
        fake_lsof = write_executable(
            self.tmp / "fake_lsof",
            """#!/usr/bin/env bash
echo "node 12345 greyson 21u IPv4 0x1 0t0 TCP 127.0.0.1:3217 (LISTEN)"
exit 0
""",
        )
        loaded_flag = self.tmp / "loaded"
        fake_launchctl = write_executable(
            self.tmp / "fake_launchctl",
            f"""#!/usr/bin/env bash
echo "launchctl $*" >> "{self.log_file}"
case "$1" in
  bootout)
    rm -f "{loaded_flag}"
    exit 0
    ;;
  print)
    if [[ -f "{loaded_flag}" ]]; then exit 0; else exit 1; fi
    ;;
  bootstrap)
    touch "{loaded_flag}"
    exit 0
    ;;
  kickstart)
    exit 0
    ;;
esac
exit 0
""",
        )
        fake_curl = write_executable(
            self.tmp / "fake_curl",
            f"""#!/usr/bin/env bash
echo "curl $*" >> "{self.log_file}"
echo '{{"documents":12,"chunks":34,"searchEngine":"native"}}'
""",
        )
        res = self._run_bash_snippet(
            "stop_daemon_and_wait_port",
            {
                "PKS_LSOF_BIN": str(fake_lsof),
                "PKS_LAUNCHCTL_BIN": str(fake_launchctl),
                "PKS_CURL_BIN": str(fake_curl),
                "PKS_PORT_WAIT_ATTEMPTS": "2",
                "PKS_PORT_WAIT_INTERVAL_SECONDS": "0.01",
                "PKS_HEALTH_WAIT_ATTEMPTS": "3",
                "PKS_HEALTH_WAIT_INTERVAL_SECONDS": "0.01",
            },
        )
        self.assertEqual(res.returncode, 3)
        self.assertIn("Port 3217 is still in use", res.stderr)
        self.assertNotIn("WARNING: Failed to verify", res.stderr)
        calls = self.log_file.read_text(encoding="utf-8").splitlines()
        self.assertTrue(any(c.startswith("launchctl bootout ") for c in calls))
        self.assertTrue(any(c.startswith("launchctl bootstrap ") for c in calls))
        self.assertTrue(any(c.startswith("launchctl kickstart ") for c in calls))
        self.assertTrue(any(c.startswith("curl ") for c in calls))

    def test_bootstrap_and_wait_skips_duplicate_bootstrap_when_already_loaded(self) -> None:
        fake_launchctl = write_executable(
            self.tmp / "fake_launchctl",
            f"""#!/usr/bin/env bash
echo "launchctl $*" >> "{self.log_file}"
case "$1" in
  print)
    exit 0
    ;;
  bootstrap)
    echo "unexpected duplicate bootstrap" >&2
    exit 5
    ;;
  kickstart)
    exit 0
    ;;
esac
exit 0
""",
        )
        curl_counter = self.tmp / "curl_count"
        curl_counter.write_text("0", encoding="utf-8")
        fake_curl = write_executable(
            self.tmp / "fake_curl",
            f"""#!/usr/bin/env bash
c="$(cat "{curl_counter}")"
c=$((c + 1))
printf '%s' "$c" > "{curl_counter}"
if [[ "$c" -lt 2 ]]; then
  echo '{{"documents":1,"chunks":1,"searchEngine":"typescript"}}'
  exit 0
fi
echo '{{"documents":10,"chunks":20,"searchEngine":"native"}}'
""",
        )
        res = self._run_bash_snippet(
            "bootstrap_and_wait",
            {
                "PKS_LAUNCHCTL_BIN": str(fake_launchctl),
                "PKS_CURL_BIN": str(fake_curl),
                "PKS_HEALTH_WAIT_ATTEMPTS": "4",
                "PKS_HEALTH_WAIT_INTERVAL_SECONDS": "0.01",
            },
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        calls = self.log_file.read_text(encoding="utf-8").splitlines()
        self.assertTrue(any(c.startswith("launchctl print ") for c in calls))
        self.assertFalse(any(c.startswith("launchctl bootstrap ") for c in calls))
        self.assertTrue(any(c.startswith("launchctl kickstart ") for c in calls))
        self.assertEqual(int(curl_counter.read_text(encoding="utf-8")), 2)


class MacOSAppBundleScriptsTest(unittest.TestCase):
    def test_app_install_and_appstore_scripts_syntax_and_rich_render_guard(self) -> None:
        scripts = [
            REPO_ROOT / "integrations" / "pks-notes-macos" / "scripts" / "install-macos.sh",
            REPO_ROOT / "integrations" / "pks-notes-macos" / "scripts" / "package-appstore.sh",
        ]
        for script in scripts:
            syntax = subprocess.run(
                ["bash", "-n", str(script)],
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(syntax.returncode, 0, f"{script}: {syntax.stderr}")
            text = script.read_text(encoding="utf-8")
            self.assertIn("LeafspanShared_LeafspanShared.bundle/Contents/Resources/RichRender", text)
            for asset in ("mermaid.min.js", "katex.min.js", "katex.min.css"):
                self.assertIn(asset, text)


if __name__ == "__main__":
    unittest.main()
