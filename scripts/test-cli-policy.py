"""Run with python3 scripts/test-cli-policy.py /path/to/killeverybody-cli."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile


def run(*args, status=0):
    result = subprocess.run([sys.argv[1], *args], capture_output=True, text=True, timeout=15)
    assert result.returncode == status, (args, result.returncode, result.stderr)
    if status:
        assert not result.stdout and result.stderr, args
    return result.stdout


with tempfile.TemporaryDirectory() as folder:
    path = Path(folder) / "sample policy.json"
    check = ["--check-policy", path]
    policy = {
        "formatVersion": 1,
        "exemptBundleIDs": [" org.example.Editor ", "", "org.example.Editor", "eu.exelban.Stats"],
        "menubarStyleBundleIDs": ["org.example.Menu", "eu.exelban.Stats"],
    }
    original = json.dumps(policy)
    path.write_text(original)
    preview = json.loads(run(*check, "--json"))
    assert preview["formatVersion"] == 1 and preview["mode"] == "moderate"
    assert "candidates" not in preview
    rules = {row["bundleID"]: row["sources"] for row in preview["rules"]}
    assert len(rules) == len(preview["rules"]) and list(rules) == sorted(rules)
    assert "" not in rules and rules["org.example.Editor"] == ["exempt"]
    assert rules["org.example.Menu"] == ["menubar"]
    assert rules["eu.exelban.Stats"] == ["exempt", "menubar", "preset"]
    assert ["preset"] in rules.values()
    assert '"eu.exelban.Stats"\texempt, menubar, preset' in run(*check)
    assert path.read_text() == original

    # Never combine execution with confirmation, even if argument handling regresses.
    for args in (("--execute", "--dry-run"), ("--dry-run", "--execute"),
                 ("-m", "--aggressive"), ("-a", "--moderate")):
        run(*args, status=2)
    for flag in ("--execute", "--yes", "-a", "--dry-run"):
        run(flag, *check, status=2)
        run(*check, flag, status=2)
    run("--policy", path, *check, status=2)
    run(*check, *check, status=2)
    run("--check-policy", status=2)
    run("--check-policy", folder, status=2)

    policy["version"] = policy.pop("formatVersion")
    path.write_text(json.dumps(policy))
    assert json.loads(run("--json", *check)) == preview
    at_limit = original.ljust(2 * 1024 * 1024)
    path.write_text(at_limit)
    assert json.loads(run(*check, "--json")) == preview
    for invalid in ("{", "{}", json.dumps(dict(policy, formatVersion=2)), at_limit + " "):
        path.write_text(invalid)
        run(*check, "--json", status=2)
        run("--policy", path, "--dry-run", "--json", status=2)

print("CLI policy checks passed")
