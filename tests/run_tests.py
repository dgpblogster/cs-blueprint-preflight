#!/usr/bin/env python3
"""Run preflight.ps1 against every state the mock can serve and check the exit code.

Usage:  python tests/run_tests.py
Exits 0 if every case matched, 1 otherwise.
"""
import json
import pathlib
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
MOCK = ROOT / "mock" / "graph_mock.py"
PREFLIGHT = ROOT / "preflight.ps1"
PORT = 8777
BASE = f"http://127.0.0.1:{PORT}/v1.0"

# state served -> (expected exit code, expected state label in the JSON)
CASES = [
    ("ok",              0, "OK"),
    ("signin_disabled", 2, "SIGNIN_DISABLED"),
    ("msft_disabled",   3, "DISABLED_BY_MICROSOFT"),
    ("absent",          4, "NOT_PROVISIONED"),
]


def wait_ready(timeout=15.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{PORT}/health", timeout=1) as r:
                if r.status == 200:
                    return True
        except (urllib.error.URLError, OSError):
            time.sleep(0.15)
    return False


def run_case(state):
    mock = subprocess.Popen(
        [sys.executable, str(MOCK), "--state", state, "--port", str(PORT)],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )
    try:
        if not wait_ready():
            raise RuntimeError(f"mock did not come up for state={state}")
        proc = subprocess.run(
            ["pwsh", "-NoProfile", "-File", str(PREFLIGHT),
             "-GraphBaseUri", BASE, "-Json"],
            capture_output=True, text=True,
        )
        return proc.returncode, proc.stdout.strip(), proc.stderr.strip()
    finally:
        mock.terminate()
        try:
            mock.wait(timeout=5)
        except subprocess.TimeoutExpired:
            mock.kill()


def main():
    failures = 0
    rows = []
    for state, want_code, want_label in CASES:
        code, out, err = run_case(state)
        got_label = "(no json)"
        if out:
            try:
                got_label = json.loads(out).get("state", "(missing)")
            except json.JSONDecodeError:
                got_label = "(bad json)"
        ok = (code == want_code and got_label == want_label)
        if not ok:
            failures += 1
            print(f"FAIL {state}: exit {code} (want {want_code}), "
                  f"state {got_label} (want {want_label})")
            if err:
                print(f"     stderr: {err}")
        rows.append((state, code, got_label, "PASS" if ok else "FAIL"))

    print()
    print(f"{'mock state':<18}{'exit':<6}{'reported state':<24}{'result'}")
    print("-" * 60)
    for state, code, label, res in rows:
        print(f"{state:<18}{code:<6}{label:<24}{res}")
    print()
    print(f"{len(CASES) - failures}/{len(CASES)} cases passed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
