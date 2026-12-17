"""Verify repeatable upgrades on a populated, disposable 001 volume."""

import json
import os
import statistics
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor
from http.client import HTTPConnection
from pathlib import Path
from threading import Barrier
from urllib.parse import quote, urlparse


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


def checksum():
    return sql("""
        SELECT count(*),sum(hashtextextended((to_jsonb(r)-'review')::text,0)) FROM releases r;
        SELECT count(*),sum(hashtextextended(i::text,0)) FROM inspections i;
        SELECT count(*),sum(hashtextextended(a::text,0)) FROM results a;
    """)


def seed():
    assert sql("SELECT count(*) FROM inspections") == "0"
    assert sql("SELECT to_regclass('inspection_acknowledgements') IS NULL") == "t"
    assert (
        sql(
            "SELECT count(*) FROM information_schema.columns WHERE table_name='releases' AND column_name='review'"
        )
        == "0"
    )
    sql(Path("tests/performance/seed.sql").read_text())
    sql("""
        BEGIN;
        INSERT INTO releases (release_id,store_id,form_key,version,snapshot,published_by,draft_id,fingerprint)
        SELECT gen_random_uuid(),store_id,form_key,2,jsonb_insert(snapshot,'{components,1}',
               '{"id":"damaged","type":"checkbox","label":"Нарушена целостность?","required":false}'),
               published_by,gen_random_uuid(),fingerprint FROM releases WHERE version=1;
        UPDATE forms SET current_version=2 WHERE form_key='dairy';
        UPDATE inspections i SET status='completed',release_id=r.release_id FROM releases r
            WHERE i.store_id=r.store_id AND r.version=2 AND split_part(i.delivery_ref,'-',2)::int%4<>0;
        INSERT INTO results(inspection_id,answers,fingerprint)
        SELECT inspection_id,CASE WHEN n%997=1 THEN '{"quantity":8,"damaged":true}'::jsonb
            WHEN n%17=0 THEN '{"quantity":8}'::jsonb
            ELSE '{"quantity":8,"damaged":false}'::jsonb END, fingerprint
            FROM (SELECT i.*,split_part(delivery_ref,'-',2)::int AS n FROM inspections i
                WHERE status='completed') test_data;
        COMMIT;
    """)
    schema = Path("services/core/migrations/001_initial.sql").read_text()
    sql(
        "\n".join(
            line for line in schema.splitlines() if line.startswith("CREATE INDEX ")
        )
    )
    sql("ANALYZE;")
    assert sql("SELECT count(*) FROM results") == "75000"


def concurrent_reads(url, path, headers, expected):
    # Report timings without a CI threshold. Every response must be identical.
    start = Barrier(10, timeout=15)

    def reader():
        client = HTTPConnection(url.netloc, timeout=6)
        times = []
        try:
            client.connect()
            start.wait()
            for _ in range(50):
                begin = time.perf_counter()
                client.request("GET", url.path + path, headers=headers)
                response = client.getresponse()
                data = response.read()
                times.append(1000 * (time.perf_counter() - begin))
                assert response.status == 200 and json.loads(data) == expected
        finally:
            client.close()
        return times

    with ThreadPoolExecutor(max_workers=10) as pool:
        runs = [pool.submit(reader) for _ in range(10)]
        values = sorted(t for run in runs for t in run.result())
    print(f"{path}  p95 of 500 reads with 10 clients: {values[474]:.2f} ms")


def verify_journal():
    url = urlparse(os.environ["API_BASE_URL"])
    assert url.hostname == "127.0.0.1"
    client = HTTPConnection(url.netloc, timeout=6)
    headers = {"Content-Type": "application/json"}

    def fetch(path, method="GET", body=None, status=200):
        client.request(method, url.path + path, body, headers)
        response = client.getresponse()
        data = response.read()
        assert response.status == status, (path, response.status)
        return json.loads(data)

    try:
        session = fetch(
            "/sessions",
            "POST",
            json.dumps({"login": "manager", "password": os.environ["DEMO_PASSWORD"]}),
            201,
        )
        headers["Authorization"] = "Bearer " + session["token"]
        history = fetch("/forms/dairy/releases")["items"]
        assert [row["version"] for row in history] == [2, 1]
        assert all("review" not in row for row in history)
        for query in ["", "&package_state=damaged"]:
            path = "/inspections?limit=20" + query
            first = fetch(path)
            assert len(first["items"]) == 20
            times = []
            for _ in range(20):
                start = time.perf_counter()
                current = fetch(path)
                times.append(1000 * (time.perf_counter() - start))
                assert current == first
            print(f"{path}  median of 20 warm reads: {statistics.median(times):.2f} ms")
            concurrent_reads(url, path, headers, first)

        expected = sql("""
            SELECT i.inspection_id FROM inspections i JOIN results a USING (inspection_id)
            WHERE i.store_id = (SELECT store_id FROM users WHERE login = 'manager')
                AND a.answers @> '{"damaged":true}'
            ORDER BY i.started_at DESC, i.inspection_id DESC;
        """).splitlines()
        page, ids = first, []
        while True:
            assert all(row["package_state"] == "damaged" for row in page["items"])
            ids.extend(row["inspection_id"] for row in page["items"])
            if not page.get("next_cursor"):
                break
            assert page["items"] and len(ids) < len(expected)
            page = fetch(path + "&cursor=" + quote(page["next_cursor"], safe=""))
        assert ids == expected and len(ids) > 20
        print(f"Verified the order of all {len(ids)} damaged rows across cursor pages.")
        path = "/inspections/" + first["items"][0]["inspection_id"]
        old = fetch(path)
        assert old["result"]["answers"]["damaged"] is True
        receipt = fetch(path + "/acknowledgement", "PUT", "{}", 201)
        assert fetch(path) == dict(old, acknowledgement=receipt)
    finally:
        client.close()


if __name__ == "__main__":
    if not os.environ.get("COMPOSE_PROJECT_NAME", "").startswith("shelfflow-e2e-"):
        raise RuntimeError("Run via make upgrade-test in a private Compose project")
    seed()
    baseline = checksum()
    for _ in range(2):
        subprocess.run(["sh", "scripts/migrate.sh"], check=True)
        assert checksum() == baseline
    verify_journal()
    assert checksum() == baseline
    print(
        "Upgrade passed twice. 100000 inspections, 75000 results and 4 release snapshots unchanged."
    )
