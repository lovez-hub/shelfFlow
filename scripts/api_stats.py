"""Summarize public API responses without printing request or log data."""

import json
import os
import subprocess
from collections import Counter


def summarize(lines):
    statuses = Counter()
    for line in lines:
        try:
            row = json.loads(line)
        except json.JSONDecodeError:
            continue
        if not isinstance(row, dict) or row.get("msg") != "request":
            continue
        if " /api/v1/" in row.get("route", "") and isinstance(row.get("status"), int):
            statuses[row["status"]] += 1

    total = sum(statuses.values())

    def share(count):
        return {
            "count": count,
            "percent": round(100 * count / total, 2) if total else None,
        }

    return {
        "requests": total,
        "409": share(statuses[409]),
        "422": share(statuses[422]),
        "5xx": share(sum(n for status, n in statuses.items() if 500 <= status < 600)),
    }


if __name__ == "__main__":
    command = [
        "docker",
        "compose",
        "logs",
        "--no-color",
        "--no-log-prefix",
        "--since",
        os.environ.get("SINCE", "1h"),
        "core",
    ]
    with subprocess.Popen(command, stdout=subprocess.PIPE, text=True) as process:
        report = summarize(process.stdout)
        if process.wait():
            raise SystemExit(process.returncode)
    print(json.dumps(report, indent=2))
