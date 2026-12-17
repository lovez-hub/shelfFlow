"""Time the first journal page over HTTP on an isolated local Compose deployment."""

import csv
import json
import math
import os
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor
from http.client import HTTPConnection, HTTPException
from pathlib import Path

OUT = Path(os.getenv("REPORT_DIR", ".local/performance"))
READERS = 10
ADDR = os.environ["API_ADDR"]
JOURNAL = "/api/v1/inspections?limit=20"


def sql(script):
    return subprocess.check_output(
        [
            "docker",
            "compose",
            "exec",
            "-T",
            "postgres",
            "psql",
            "-XAtq",
            "-v",
            "ON_ERROR_STOP=1",
            "-U",
            "shelfflow",
            "-d",
            "shelfflow",
        ],
        input=script,
        text=True,
    ).strip()


def login(role):
    client = HTTPConnection(ADDR, timeout=6)
    try:
        client.request(
            "POST",
            "/api/v1/sessions",
            json.dumps({"login": role, "password": os.environ["DEMO_PASSWORD"]}),
            {"Content-Type": "application/json"},
        )
        return {
            "Authorization": "Bearer "
            + json.loads(client.getresponse().read())["token"]
        }
    finally:
        client.close()


def page(client, headers):
    client.request("GET", JOURNAL, headers=headers)
    response = client.getresponse()
    body = response.read()
    if response.status != 200:
        raise HTTPException(response.status)
    return body


def reader(headers, expected, deadline):
    client = HTTPConnection(ADDR, timeout=6)
    samples = []
    errors = 0
    try:
        while time.perf_counter() < deadline:
            start = time.perf_counter()
            try:
                current = page(client, headers)
                elapsed = time.perf_counter() - start
                if current != expected:
                    raise ValueError("unexpected page contents or ordering")
                samples.append(elapsed * 1000)
            except (HTTPException, OSError):
                errors += 1
                client.close()
    finally:
        client.close()
    return samples, errors


def measure(headers, expected, seconds):
    start = time.perf_counter()
    with ThreadPoolExecutor(max_workers=READERS) as pool:
        futures = [
            pool.submit(reader, headers, expected, start + seconds)
            for _ in range(READERS)
        ]
        results = [f.result() for f in futures]
    elapsed = time.perf_counter() - start
    values = sorted(x for batch, _ in results for x in batch)
    errors = sum(count for _, count in results)
    if not values:
        raise RuntimeError("no successful requests")
    return [
        len(values),
        errors,
        round(len(values) / elapsed, 2),
        round(values[math.ceil(0.50 * len(values)) - 1], 3),
        round(values[math.ceil(0.95 * len(values)) - 1], 3),
    ]


def explain(role, mode):
    store, employee = sql(
        "SELECT store_id, user_id FROM users WHERE login='employee'"
    ).split("|")
    scope = f"AND i.employee_id='{employee}'" if role == "employee" else ""
    # Match the role-specific columns and joins in internal/inspection/list.go.
    fields, joins = "", ""
    if role == "manager":
        fields = """, CASE
            WHEN NOT ((r.snapshot->'components') @> '[{"id":"damaged","type":"checkbox"}]'::jsonb) THEN 'not_asked'
            WHEN a.answers @> '{"damaged":true}'::jsonb THEN 'damaged'
            WHEN a.answers @> '{"damaged":false}'::jsonb THEN 'intact'
            ELSE 'unanswered' END,
            (SELECT count(*) FROM jsonb_object_keys(a.answers)),
            CASE WHEN k.inspection_id IS NOT NULL THEN jsonb_build_object(
                'acknowledged_by',k.acknowledged_by,'acknowledged_at',k.acknowledged_at) END"""
        joins = """LEFT JOIN results a USING (inspection_id)
            LEFT JOIN inspection_acknowledgements k
                ON k.inspection_id=i.inspection_id AND k.store_id=i.store_id"""
    plan = sql(f"""EXPLAIN (ANALYZE, BUFFERS)
        SELECT i.inspection_id,i.form_key,i.delivery_ref,i.line_no,r.version,i.employee_id,i.status,i.started_at{fields}
        FROM inspections i JOIN releases r USING (release_id) {joins}
        WHERE i.store_id='{store}' {scope}
        ORDER BY i.started_at DESC,i.inspection_id DESC LIMIT 21""")
    (OUT / f"{mode}-{role}.txt").write_text(plan + "\n")


def main():
    if not os.environ["COMPOSE_PROJECT_NAME"].startswith("shelfflow-perf-"):
        raise ValueError("use tests/performance/run.sh")
    OUT.mkdir(parents=True, exist_ok=True)
    sql(Path("tests/performance/seed.sql").read_text())
    assert sql("SELECT count(*) FROM inspections") == "100000"
    headers = {role: login(role) for role in ["manager", "employee"]}
    reference = {}
    with (OUT / "measurements.csv").open("w") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(
            [
                "index",
                "role",
                "run",
                "success",
                "errors",
                "requests_per_second",
                "p50_ms",
                "p95_ms",
            ]
        )
        for mode in ["before", "after"]:
            if mode == "after":
                definition = Path(
                    "services/core/migrations/001_initial.sql"
                ).read_text()
                sql(
                    "\n".join(
                        line
                        for line in definition.splitlines()
                        if line.startswith("CREATE INDEX ")
                    )
                )
            for role, auth in headers.items():
                client = HTTPConnection(ADDR, timeout=6)
                try:
                    current = page(client, auth)
                finally:
                    client.close()
                assert len(json.loads(current)["items"]) == 20
                assert reference.setdefault(role, current) == current
                explain(role, mode)
                print(mode, role, "warmup")
                measure(auth, current, 30)
                for run in range(1, 4):
                    stats = [mode, role, run, *measure(auth, current, 60)]
                    print(*stats)
                    writer.writerow(stats)
                    stream.flush()


if __name__ == "__main__":
    main()
