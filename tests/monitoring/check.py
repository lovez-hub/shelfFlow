"""Exercise the local monitoring profile in an isolated Compose project."""

import base64
import json
import os
import secrets
import subprocess
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from uuid import uuid4

ROOT = Path(__file__).resolve().parents[2]


def compose(*args):
    return subprocess.check_output(
        ["docker", "compose", "--profile", "monitoring", *args], cwd=ROOT, text=True
    ).strip()


def url(service, port):
    binding = compose("port", service, str(port))
    assert binding.startswith("127.0.0.1:"), service
    return "http://" + binding


def fetch(endpoint, *, method="GET", token=None, data=None, expected=200, raw=False):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = token
    req = urllib.request.Request(
        endpoint,
        method=method,
        headers=headers,
        data=json.dumps(data).encode() if data is not None else None,
    )
    try:
        reply = urllib.request.urlopen(req, timeout=10)
    except urllib.error.HTTPError as error:
        reply = error
    with reply:
        assert reply.status == expected, (
            method,
            urllib.parse.urlsplit(endpoint).path,
            reply.status,
        )
        body = reply.read()
        return body if raw else json.loads(body)


def wait_for(check, reason, timeout=40):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if check():
            return
        time.sleep(0.7)
    raise RuntimeError(reason)


def verify(password):
    api = url("core", 8080)
    prom = url("prometheus", 9090)
    grafana = url("grafana", 3000)
    login = "Basic " + base64.b64encode(("shelfflow:" + password).encode()).decode()
    source = "/api/datasources/proxy/uid/shelfflow-prometheus"
    fetch(api + "/metrics", expected=404, raw=True)
    fetch(api + "/api/v1/metrics", expected=404, raw=True)
    fetch(grafana + "/api/dashboards/uid/shelfflow", expected=401, raw=True)
    dashboard = fetch(grafana + "/api/dashboards/uid/shelfflow", token=login)["dashboard"]
    assert dashboard["uid"] == "shelfflow"
    assert len(dashboard["panels"]) >= 8

    def query(expression, proxy=False):
        root = grafana + source if proxy else prom
        reply = fetch(
            root + "/api/v1/query?" + urllib.parse.urlencode({"query": expression}),
            token=login if proxy else None,
        )
        assert reply["status"] == "success"
        return reply["data"]["result"]

    def value(expression, proxy=False):
        results = query(expression, proxy)
        return float(results[0]["value"][1]) if len(results) == 1 else None

    def ready():
        return (
            value('up{job="shelfflow"}', True) == 1 and value("sum(shelfflow_dependency_up)") == 2
        )

    wait_for(ready, "Prometheus or its Grafana proxy did not become ready")
    print(
        "Private scrape, both dependencies and authenticated Grafana proxy are ready.", flush=True
    )
    base = api + "/api/v1"

    def signin(user):
        return (
            "Bearer "
            + fetch(
                base + "/sessions",
                method="POST",
                data={"login": user, "password": os.environ["DEMO_PASSWORD"]},
                expected=201,
            )["token"]
        )

    manager = signin("manager")
    employee = signin("employee")
    fetch(base + "/inspections", token=employee)
    draft_id, release_id, inspection_id = [str(uuid4()) for _ in range(3)]
    draft = {
        "base_version": 0,
        "schema": {
            "title": "Проверка молока",
            "schema_version": 1,
            "components": [
                {
                    "id": "quantity",
                    "type": "number_input",
                    "min": 1,
                    "max": 100,
                    "label": "Количество упаковок",
                    "required": True,
                }
            ],
        },
    }
    draft_url = base + "/forms/dairy/drafts/" + draft_id
    release_url = base + "/forms/dairy/releases/"
    release = {"draft_id": draft_id, "expected_version": 0}
    fetch(draft_url, method="PUT", token=manager, data=draft, expected=201)
    for status in (201, 200):
        fetch(release_url + release_id, method="PUT", token=manager, data=release, expected=status)
    fetch(release_url + str(uuid4()), method="PUT", token=manager, data=release, expected=409)
    fetch(release_url + str(uuid4()), method="PUT", token=manager, data={}, expected=422)
    form = fetch(base + "/offline/forms", token=employee)["items"][0]
    upload = {
        "form_key": "dairy",
        "version": form["version"],
        "grant": form["grant"],
        "delivery_ref": "SF-PRIVATE-205",
        "line_no": 10,
        "client_schema_version": 1,
        "answers": {"quantity": 7},
    }
    rows = base + "/inspections/"
    for status in (201, 200):
        fetch(
            rows + inspection_id + "/offline",
            method="PUT",
            token=employee,
            data=upload,
            expected=status,
        )
    fetch(rows + str(uuid4()) + "/offline", method="PUT", token=employee, data=upload, expected=409)
    fetch(
        rows + str(uuid4()) + "/offline",
        method="PUT",
        token=employee,
        data={**upload, "line_no": 11, "answers": {}},
        expected=422,
    )

    compose("stop", "authoring")
    wait_for(
        lambda: value('shelfflow_dependency_up{service="authoring"}') == 0,
        "authoring outage unseen",
    )
    assert value('shelfflow_dependency_up{service="postgres"}') == 1
    fetch(
        release_url + str(uuid4()),
        method="PUT",
        token=manager,
        data={"expected_version": 1, "draft_id": str(uuid4())},
        expected=503,
    )
    fetch(base + "/inspections", token=employee)
    compose("start", "authoring")
    wait_for(ready, "authoring did not recover")
    for op in ("release", "offline"):
        for outcome in ("created", "replay", "conflict", "rejected", "error"):
            expected = 0 if op == "offline" and outcome == "error" else 1
            key = f'shelfflow_operations_total{{operation="{op}",outcome="{outcome}"}}'
            assert value(key, True) == expected, (op, outcome)

    labels = fetch(
        prom + "/api/v1/series?" + urllib.parse.urlencode({"match[]": '{__name__=~"shelfflow_.*"}'})
    )["data"]
    allowed = {
        "__name__",
        "instance",
        "job",
        "service",
        "operation",
        "outcome",
        "route",
        "status",
        "le",
    }
    assert labels and all(set(item) <= allowed for item in labels)
    text = json.dumps(labels)
    assert all(
        secret not in text
        for secret in [
            "SF-PRIVATE-205",
            draft_id,
            inspection_id,
            release_id,
            form["grant"],
            "dairy",
            employee.removeprefix("Bearer "),
            manager.removeprefix("Bearer "),
            "quantity",
        ]
    )
    assert "PUT /api/v1/forms/{key}/releases/{id}" in text
    assert "PUT /api/v1/inspections/{id}/offline" in text
    for panel in dashboard["panels"]:
        for target in panel["targets"]:
            expr = target["expr"].replace("$__range", "5m").replace("$__rate_interval", "1m")
            assert query(expr, True), panel["title"]
    latency = next(panel for panel in dashboard["panels"] if "p95" in panel["title"])
    p95 = value(latency["targets"][0]["expr"].replace("$__range", "5m"), True)
    assert p95 is not None and 0 < p95 < 7000
    print(
        f"Verified {len(dashboard['panels'])} dashboard panels. The measured p95 is {p95:.2f} ms.",
        flush=True,
    )
    print("Both services recovered. Attempt counts and label privacy verified.", flush=True)
    if os.getenv("SHELFFLOW_SCREENSHOTS"):
        # Create a short, real read workload only on the disposable demo database.
        for count in (1, 4, 12, 6, 2, 8, 14, 3, 5, 9, 6, 2):
            for _ in range(count):
                fetch(base + "/inspections", token=employee)
            time.sleep(2)
        subprocess.run(
            ["node", "tests/monitoring/capture.mjs"],
            cwd=ROOT,
            env={**os.environ, "GRAFANA_URL": grafana, "GRAFANA_LOGIN_PASSWORD": password},
            check=True,
        )


def main():
    with tempfile.TemporaryDirectory(prefix="shelfflow-monitor-") as work:
        env_file = Path(work) / "dashboard.env"
        os.environ.update(
            {
                "COMPOSE_PROJECT_NAME": "shelfflow-e2e-monitor-" + secrets.token_hex(5),
                "POSTGRES_PASSWORD": secrets.token_hex(24),
                "SERVICE_TOKEN": secrets.token_hex(32),
                "DEMO_PASSWORD": secrets.token_hex(10),
                "SHELFFLOW_MONITOR_ENV": str(env_file),
                "API_PORT": "0",
                "ADMIN_PORT": "0",
                "PROMETHEUS_PORT": "0",
                "GRAFANA_PORT": "0",
            }
        )
        subprocess.run(["sh", "scripts/init-monitor.sh"], check=True, cwd=ROOT)
        password = next(
            line.split("=", 1)[1]
            for line in env_file.read_text().splitlines()
            if line.startswith("GF_SECURITY_ADMIN_PASSWORD=")
        )
        try:
            compose("up", "-d", "--wait", "--build", "core", "authoring", "prometheus", "grafana")
            verify(password)
        finally:
            compose("down", "--volumes")


if __name__ == "__main__":
    main()
