"""Run every HTTP pair suite against one candidate, retaining its legacy cases."""

import json
import os
from pathlib import Path
import re
import subprocess
import tempfile


def verify():
    revision = os.environ["FLS_PAIR_CANDIDATE_SHA"]
    candidate = Path(os.environ["FLS_PAIR_CANDIDATE_ROOT"]).resolve(strict=True)
    actual = subprocess.check_output(
        ["git", "-C", str(candidate), "rev-parse", "HEAD"], text=True
    ).strip()
    if not re.fullmatch(r"[0-9a-f]{40}", revision) or actual != revision:
        raise ValueError("Candidate checkout does not match its pinned revision")
    roots = {
        key: str(candidate) for key in (
            "FLS_PAIR_ROOT", "FLS_PAIR_DATA_ROOT", "FLS_PAIR_SOURCE_ROOT",
            "FLS_PAIR_DEBUG_ROOT", "FLS_PAIR_ONLINE_SOURCE_ROOT",
            "FLS_PAIR_ONLINE_TASK_ROOT", "FLS_PAIR_ONLINE_INSTALL_ROOT",
            "FLS_PAIR_DOWNLOAD_ROOT",
            "FLS_PAIR_HISTORY_ROOT",
        )
    }
    for key, path in {
        "FLS_PAIR_BASE_LEGACY_ROOT": ".fls-pair",
        "FLS_PAIR_LEGACY_ROOT": ".fls-pair-legacy",
        "FLS_PAIR_RESTORE_LEGACY_ROOT": ".fls-pair-restore-legacy",
        "FLS_PAIR_FOLLOWUP_LEGACY_ROOT": ".fls-pair-followup-legacy",
        "FLS_PAIR_ONLINE_TASK_LEGACY_ROOT": ".fls-pair-online-source",
        "FLS_PAIR_ONLINE_INSTALL_LEGACY_ROOT": ".fls-pair-online-task",
    }.items():
        roots[key] = str(Path(path).resolve(strict=True))

    suites = sorted(Path("test").glob("*_pair_test.dart"))
    if not suites:
        raise ValueError("No HTTP pair suites found")
    app = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    print(f"APP {app} / FLS {revision}: {len(suites)} HTTP suites", flush=True)
    with tempfile.TemporaryDirectory() as temp:
        report = Path(temp) / "events.jsonl"
        subprocess.run([
            "flutter", "test", "--no-pub", f"--dart-define=FLS_PAIR_CANDIDATE_SHA={revision}",
            "--file-reporter", f"json:{report}", *map(str, suites),
        ], check=True, env={**os.environ, **roots})
        validate_report(report, suites)


def validate_report(report, suites):
    suite_paths, tests, passed = {}, {}, set()
    count = 0
    done = False
    with report.open(encoding="utf-8") as events:
        for line in events:
            event = json.loads(line)
            if event["type"] == "suite":
                suite = event["suite"]
                suite_paths[suite["id"]] = Path(suite["path"]).resolve()
            elif event["type"] == "testStart":
                test = event["test"]
                tests[test["id"]] = test
            elif event["type"] == "testDone":
                test = tests[event["testID"]]
                if event["skipped"] or event["result"] != "success":
                    raise ValueError(f"Candidate pair case did not pass: {test['name']}")
                if not event["hidden"]:
                    passed.add(suite_paths[test["suiteID"]])
                    count += 1
            elif event["type"] == "done":
                done = event["success"] is True
    expected = {suite.resolve() for suite in suites}
    if not done or passed != expected:
        raise ValueError(f"Incomplete candidate pair run: missing {expected - passed}")
    print(f"Verified {count} HTTP cases in {len(suites)} suites, zero skips.")


if __name__ == "__main__":
    verify()
