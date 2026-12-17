# /// script
# requires-python = ">=3.11"
# dependencies = ["openapi-spec-validator>=0.7,<0.9", "PyYAML>=6,<7"]
# ///
"""Run against the isolated, empty Compose project created by run.sh."""

import json
import os
import secrets
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from uuid import uuid4

import yaml
from openapi_schema_validator import OAS30Validator
from openapi_spec_validator import validate

ROOT = Path(__file__).resolve().parents[2]
SPEC = yaml.safe_load((ROOT / "contracts/shelfflow.openapi.yaml").read_text())
BASE = os.environ.get("API_BASE_URL", "")
SCHEMAS = SPEC["components"]["schemas"]
STATUSES = []


def check_response(body, name):
    OAS30Validator(
        {"components": SPEC["components"], "$ref": "#/components/schemas/" + name},
        format_checker=OAS30Validator.FORMAT_CHECKER,
    ).validate(body)


def request(
    method,
    path,
    token="",
    body=None,
    *,
    status=200,
    schema=None,
    code=None,
    headers=None,
    base=BASE,
):
    data = body if isinstance(body, bytes) or body is None else json.dumps(body).encode()
    req = urllib.request.Request(
        base + path,
        data=data,
        method=method,
        headers={
            "Authorization": "Bearer " + token,
            "Content-Type": "application/json",
            **(headers or {}),
        },
    )
    try:
        response = urllib.request.urlopen(req, timeout=8)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        raw = response.read()
        result = json.loads(raw) if raw else None
        actual = response.getcode()
        STATUSES.append(actual)
        assert actual in (status if isinstance(status, tuple) else (status,)), (
            method,
            path,
            actual,
            status,
            result.get("code") if isinstance(result, dict) else None,
        )
        if actual >= 400:
            check_response(result, "Error")
            assert result["request_id"] == response.headers["X-Request-ID"]
            if code:
                assert result["code"] == code, (result["code"], code)
        elif schema:
            check_response(result, schema)
        return actual, result


def get(path, token, schema=None, **kw):
    return request("GET", path, token, schema=schema, **kw)[1]


def put(path, token, body, status=201, schema=None, **kw):
    return request("PUT", path, token, body, status=status, schema=schema, **kw)[1]


def login(name):
    return request(
        "POST",
        "/sessions",
        body={"login": name, "password": os.environ["DEMO_PASSWORD"]},
        status=201,
        schema="Session",
    )[1]["token"]


def compose(*args):
    return subprocess.check_output(["docker", "compose", *args], cwd=ROOT, text=True).strip()


def sql(statement):
    return compose(
        "exec",
        "-T",
        "postgres",
        "psql",
        "-XAt",
        "-U",
        "shelfflow",
        "-d",
        "shelfflow",
        "-v",
        "ON_ERROR_STOP=1",
        "-c",
        statement,
    )


def race(a, b):
    ready = threading.Barrier(2)

    def run(command):
        ready.wait(timeout=5)
        return request("PUT", *command, status=(200, 201, 409))

    with ThreadPoolExecutor(max_workers=2) as pool:
        return sorted(pool.map(run, (a, b)), key=lambda pair: pair[0])


def start(line, key="dairy"):
    return {
        "form_key": key,
        "delivery_ref": "SF-204",
        "line_no": line,
        "client_schema_version": 1,
    }


def check_reviews(manager, employee, outside, produce, comment):
    from copy import deepcopy

    baseline = sql("SELECT count(*) FROM inspections")
    root = "/forms/produce"
    body = deepcopy(produce)
    body["base_version"] = 1
    field = deepcopy(comment)
    field["visible_if"]["equals"] = False
    body["schema"]["components"].append(field)
    draft_path = root + "/drafts/" + str(uuid4())
    draft = put(draft_path, manager, body, schema="Draft")
    review_path = draft_path + "/review"
    get(review_path, employee, status=403)
    get(review_path, outside, status=404)
    get(review_path + "?store_id=x", manager, status=400)
    review = get(review_path, manager, "DraftReview")
    assert [c["matches"] for c in review["cases"]] == [True, False, False, False]
    assert review == get(review_path, manager)
    assert sql("SELECT count(*) FROM inspections") == baseline
    path = root + "/releases/" + str(uuid4())
    cmd = {"draft_id": draft["draft_id"], "expected_version": 1}
    put(path, manager, cmd, 422, code="review_required")
    ack = {
        "confirmed": True,
        "review_id": review["review_id"],
        "reason": "  Пересмотр регламента SF-204  ",
    }
    for bad in [
        None,
        dict(ack, reason=" \n\t"),
        dict(ack, confirmed=False),
        dict(ack, reason="Ф" * 401),
        dict(ack, unexpected=True),
    ]:
        put(path, manager, dict(cmd, acknowledgement=bad), 422, code="invalid_input")
    put(path, manager, dict(cmd, reason=ack["reason"]), 422)
    another = put(root + "/drafts/" + str(uuid4()), manager, body)
    put(
        path,
        manager,
        dict(cmd, draft_id=another["draft_id"], acknowledgement=ack),
        409,
        code="review_changed",
    )
    assert len(get(root + "/releases", manager)["items"]) == 1
    cmd["acknowledgement"] = ack
    pair = (path, manager, cmd)
    before, after = race(pair, pair)
    assert [before[0], after[0]] == [200, 201] and before[1] == after[1]
    result = get(path, manager, "Release")
    assert result == after[1] and "reason" not in result
    assert result["review"] == dict(review, override_reason=ack["reason"].strip())
    assert get(root + "/releases", manager, "Releases")["items"][0] == result
    put(
        path,
        manager,
        dict(cmd, acknowledgement=dict(ack, reason="Другая причина")),
        409,
        code="id_conflict",
    )
    get(review_path, manager, status=409, code="version_conflict")
    assert sql("SELECT count(*) FROM inspections") == baseline
    print("extra  review, isolation, acknowledgement, history and concurrent retry")
    return path, cmd, result


def check_damage_journal(m, m2, e, other, first, second, third):
    path = "/inspections?limit=1&delivery_ref=SF-204&status=completed"
    latest = get(path, m, "Inspections")
    assert latest["items"][0]["line_no"] == 9
    assert latest["items"][0]["package_state"] == "intact"
    assert latest["next_cursor"]
    get(path + "&package_state=damaged&cursor=" + latest["next_cursor"], m, status=400)
    get(path + "&package_state=other", m, status=400)
    get(path + "&package_state=damaged&package_state=intact", m, status=400)
    get(path + "&package_state=damaged", e, status=403)
    assert not get(path + "&package_state=damaged", other)["items"]

    for state, line in [("damaged", 8), ("not_asked", 7), ("intact", 9)]:
        page = get(path + "&package_state=" + state, m, "Inspections")
        assert page["next_cursor"] is None
        row = page["items"][0]
        assert row["line_no"] == line and row["package_state"] == state
        assert row["answer_count"] == {7: 2, 8: 4, 9: 3}[line]
        assert "acknowledgement" not in row
    assert not get(path + "&package_state=unanswered", m)["items"]
    assert get(first, m)["package_state"] == "not_asked"
    put(first + "/acknowledgement", m, {}, 409, code="no_damage")
    put(third + "/acknowledgement", m, {}, 409, code="no_damage")
    receipt = second + "/acknowledgement"
    put(receipt, other, {}, 404)
    put(receipt, e, {}, 403)
    put(receipt, m, {"acknowledged_by": str(uuid4())}, 422)
    put(receipt + "?force=true", m, {}, 400)
    put("/inspections/" + str(uuid4()) + "/acknowledgement", m, {}, 404)
    before = get(second, e, "Inspection")
    assert "package_state" not in before and "answer_count" not in before
    assert all("package_state" not in row for row in get("/inspections", e)["items"])
    replay, created = race((receipt, m, {}), (receipt, m2, {}))
    assert (replay[0], created[0]) == (200, 201)
    ack = created[1]
    check_response(ack, "Acknowledgement")
    assert ack == replay[1] == put(receipt, m2, {}, 200)
    assert (
        ack["acknowledged_by"]
        in sql("SELECT user_id FROM users WHERE login IN ('manager','manager2')").splitlines()
    )
    assert get(second, e, "Inspection") == before
    listed = get(path + "&package_state=damaged", m2, "Inspections")["items"][0]
    assert listed["acknowledgement"] == get(second, m, "Inspection")["acknowledgement"] == ack
    assert sql("SELECT count(*) FROM inspection_acknowledgements") == "1"
    print("extra  server-side damage filtering, pinned schema and first manager receipt")
    return ack


def check_offline(manager, employee, colleague, outside, catalog, answers):
    assert catalog["version"] == 2
    get("/offline/forms", manager, status=403)
    get("/offline/forms?store_id=x", employee, status=400)
    current = get("/offline/forms", employee, "OfflineForms")["items"]
    assert current[0]["version"] > catalog["version"]
    recipe = dict(
        start(7),
        delivery_ref="OFFLINE-1",
        version=catalog["version"],
        grant=catalog["grant"],
        answers=answers,
    )
    path = "/inspections/" + str(uuid4())
    pending = path + "/offline"
    put(pending, manager, recipe, 403)
    put(pending, outside, recipe, 409, code="invalid_grant")
    put(pending, colleague, recipe, 409, code="invalid_grant")
    put(pending, employee, dict(recipe, version=1), 409, code="invalid_grant")
    put(pending, employee, dict(recipe, grant="0" * 64), 409, code="invalid_grant")
    put(pending, employee, dict(recipe, schema=catalog["schema"]), 422)
    put(pending, employee, dict(recipe, answers={}), 422, code="invalid_answers")
    get(path, employee, status=404)
    sql(
        "ALTER TABLE results ADD CONSTRAINT force_offline_failure CHECK "
        f"(inspection_id <> '{path.split('/')[-1]}')"
    )
    try:
        put(pending, employee, recipe, 503)
        get(path, employee, status=404)
    finally:
        sql("ALTER TABLE results DROP CONSTRAINT force_offline_failure")
    replay, first = race((pending, employee, recipe), (pending, employee, recipe))
    assert replay[0] == 200 and first[0] == 201 and first[1] == replay[1]
    result = first[1]
    assert result == get(path, employee, "Inspection")
    assert result["version"] == 2 and result["schema"] == catalog["schema"]
    assert result["status"] == "completed" and result["result"]["answers"] == answers
    assert put(pending, login("employee"), recipe, 200) == result
    assert put(path + "/result", employee, {"answers": answers}, 200) == result["result"]
    put(pending, employee, dict(recipe, line_no=8), 409, code="id_conflict")
    put(pending, employee, dict(recipe, answers={}), 409, code="id_conflict")
    get(path, colleague, status=404)
    get(path, outside, status=404)

    def send(user):
        entry = get("/offline/forms", user, "OfflineForms")["items"][0]
        body = dict(
            recipe,
            line_no=9,
            version=entry["version"],
            grant=entry["grant"],
            answers={"quantity": 3, "expires_on": "2026-12-24", "damaged": False},
        )
        return f"/inspections/{uuid4()}/offline", user, body

    reserved = "/inspections/" + str(uuid4())
    put(reserved, employee, dict(start(10), delivery_ref="OFFLINE-1"), schema="Inspection")
    put(
        f"/inspections/{uuid4()}/offline",
        employee,
        dict(recipe, line_no=10),
        409,
        code="line_exists",
    )
    assert get(reserved, employee, "Inspection")["status"] == "in_progress"

    winner, loser = race(send(employee), send(colleague))
    assert winner[0] == 201 and loser[0] == 409 and loser[1]["code"] == "line_exists"
    assert (
        sql(
            "SELECT count(*) FROM inspections WHERE delivery_ref='OFFLINE-1' AND status='completed'"
        )
        == "2"
    )
    assert (
        sql(
            "SELECT count(*) FROM results JOIN inspections USING(inspection_id) "
            "WHERE delivery_ref='OFFLINE-1'"
        )
        == "2"
    )
    print("extra  offline grants, atomic replay, tenant scope and line conflicts")
    return pending, recipe, result


def check_key_rotation(employee, path, recipe, result):
    # A second Go instance uses the same disposable database and a fresh signing
    # key. The regular stack stays on its original port for the client journeys.
    container = subprocess.check_output(
        [
            "docker",
            "compose",
            "run",
            "--rm",
            "-d",
            "--no-deps",
            "--publish",
            "127.0.0.1::8080",
            "core",
        ],
        env={**os.environ, "SERVICE_TOKEN": secrets.token_hex(32)},
        cwd=ROOT,
        text=True,
    ).strip()
    try:
        addr = subprocess.check_output(["docker", "port", container, "8080/tcp"], text=True).strip()
        assert addr.startswith("127.0.0.1:")
        base = f"http://{addr}/api/v1"
        for _ in range(40):
            try:
                with urllib.request.urlopen(f"http://{addr}/readyz", timeout=1) as response:
                    if response.status == 200:
                        break
            except OSError:
                time.sleep(0.25)
        else:
            raise TimeoutError("Second API instance did not start")
        assert put(path, employee, recipe, 200, "Inspection", base=base) == result
        put(
            f"/inspections/{uuid4()}/offline",
            employee,
            dict(recipe, line_no=11),
            409,
            code="invalid_grant",
            base=base,
        )
        assert (
            sql("SELECT count(*) FROM inspections WHERE delivery_ref='OFFLINE-1' AND line_no=11")
            == "0"
        )
    finally:
        subprocess.run(
            ["docker", "stop", "-t", "5", container], check=True, stdout=subprocess.DEVNULL
        )
    print("extra  signing key rotation recovers a committed command and rejects a fresh one")


def run():
    if not os.environ.get("COMPOSE_PROJECT_NAME", "").startswith("shelfflow-e2e-"):
        raise RuntimeError("Run via tests/e2e/run.sh in a private Compose project")
    validate(SPEC)
    request("POST", "/sessions", body=b'{"login":0,"login":"manager"}', status=400)
    request("POST", "/sessions", body=b" " * 65537, status=413)
    request(
        "POST",
        "/sessions",
        body={"login": "manager", "password": str(uuid4())},
        status=401,
    )
    get("/forms", "", status=401)
    m, m2, e, e2, other, outside = map(
        login,
        (
            "manager",
            "manager2",
            "employee",
            "employee2",
            "other-manager",
            "other-employee",
        ),
    )
    assert [f["current_version"] for f in get("/forms", m, "Forms")["items"]] == [0, 0]
    assert not get("/forms", e, "Forms")["items"]
    assert not get("/offline/forms", e, "OfflineForms")["items"]
    get("/inspections?other=42", m, status=400)
    get("/forms/dairy/releases?limit=1&limit=2", m, status=400)
    get("/forms/dairy/releases?cursor=", m, status=400)
    get("/forms/dairy/releases?limit=%2B1", m, status=400)
    get("/forms/dairy/releases?form_key=produce", m, status=400)
    get("/forms/dairy/drafts/00000000-0000-0000-0000-000000000000", m, status=400)
    put(f"/inspections/{uuid4()}", e, start(1), 404)
    put(f"/inspections/{uuid4()}", m, start(1), 403)

    draft = "/forms/dairy/drafts"
    releases = "/forms/dairy/releases"
    dairy2 = SCHEMAS["DraftInput"]["example"]
    fields = dairy2["schema"]["components"]
    dairy1 = {
        "base_version": 0,
        "schema": {**dairy2["schema"], "components": fields[:2]},
    }
    produce = {
        "base_version": 0,
        "schema": {
            "schema_version": 1,
            "title": "Овощи",
            "components": [
                {**fields[0], "id": "weight_g", "label": "Вес, г", "max": 1000000},
                fields[2],
            ],
        },
    }
    for key, data in [("dairy", dairy1), ("produce", produce)]:
        path = f"/forms/{key}/drafts/{uuid4()}"
        first = put(path, m, data, schema="Draft")
        assert put(path, m, data, 200) == first
        put(path, m, dict(data, base_version=4), 409, code="id_conflict")
        get(path, other, status=404)
        put(
            f"/forms/{key}/releases/{uuid4()}",
            m,
            {"draft_id": first["draft_id"], "expected_version": 0},
            schema="Release",
        )
        if key == "dairy":
            reserved = "/inspections/" + str(uuid4())
            put(reserved, e, start(1))
            put(reserved, e, start(1, "produce"), 409, code="id_conflict")
    path = draft + "/" + str(uuid4())
    revision = put(
        path,
        m,
        dairy2,
        schema="Draft",
        headers={"X-Actor-ID": str(uuid4()), "X-Request-ID": "external"},
    )
    assert revision == get(path, m2, "Draft")
    reviewed = get(path + "/review", m, "DraftReview")
    assert len(reviewed["cases"]) == 4 and all(c["matches"] for c in reviewed["cases"])
    assert revision["author_id"] == get(releases, m, "Releases")["items"][0]["published_by"]
    first = "/inspections/" + str(uuid4())
    second = "/inspections/" + str(uuid4())
    old = put(first, e, start(7), schema="Inspection")
    assert old["schema"] == dairy1["schema"]
    assert put(first, e, dict(reversed(list(start(7).items()))), 200) == old
    put(first, e, start(8), 409, code="id_conflict")
    put(second, e, dict(start(8), client_schema_version=2), 422)
    put(second, e, dict(start(8), store_id=str(uuid4())), 422)
    command = {"draft_id": revision["draft_id"], "expected_version": 1}
    published_path = releases + "/" + str(uuid4())
    put(published_path, e, command, 403)
    published = put(published_path, m, command, schema="Release")
    assert published["review"] == reviewed
    assert published["version"] == 2 and published == get(published_path, m, "Release")
    assert put(second, e, start(8), schema="Inspection")["schema"] == dairy2["schema"]
    assert get(first, e, "Inspection") == old
    assert {f["form_key"]: f["current_version"] for f in get("/forms", e, "Forms")["items"]} == {
        "dairy": 2,
        "produce": 1,
    }
    catalog = get("/offline/forms", e, "OfflineForms")["items"][0]
    assert catalog["schema"] == dairy2["schema"]
    print("01–02  drafts, publication and pinned versions")

    valid = SCHEMAS["ResultInput"]["example"]["answers"]
    incomplete = {k: v for k, v in valid.items() if k != "comment"}
    result_path = second + "/result"
    error = put(result_path, e, {"answers": incomplete}, 422, code="invalid_answers")
    assert {"path": "/answers/comment", "code": "required"} in error["field_errors"]
    assert get(second, e)["status"] == "in_progress"
    pending = get(second, m, "Inspection")
    assert pending["package_state"] == "unanswered" and pending["answer_count"] == 0
    assert get("/inspections?package_state=unanswered", m)["items"][0]["line_no"] == 8
    put(second + "/acknowledgement", m, {}, 409, code="no_damage")
    third = "/inspections/" + str(uuid4())
    put(third, e, start(9))
    put(third + "/result", e, {"answers": dict(valid, damaged=False)}, 422)
    put(
        third + "/result",
        e,
        {"answers": dict(incomplete, damaged=False)},
        schema="Result",
    )
    for invalid in [[fields[0]] * 2, [dict(fields[0], type="unknown")], fields[::-1]]:
        put(
            draft + "/" + str(uuid4()),
            m,
            {"base_version": 2, "schema": dict(dairy2["schema"], components=invalid)},
            422,
            code="invalid_schema",
        )
    print("03–05  field errors, explicit false and invalid revisions")

    def change(actor, title):
        data = {
            "base_version": 2,
            "schema": dict(
                dairy2["schema"],
                title=title,
                components=[dict(fields[0], label="Новая подпись"), *fields[1:]],
            ),
        }
        revision = put(draft + "/" + str(uuid4()), actor, data)
        return (
            releases + "/" + str(uuid4()),
            actor,
            {"expected_version": 2, "draft_id": revision["draft_id"]},
        )

    winner, loser = race(change(m, "A"), change(m2, "B"))
    assert winner[0] == 201 and loser[0] == 409 and loser[1]["code"] == "version_conflict"
    assert [v["version"] for v in get(releases, m, "Releases")["items"]] == [3, 2, 1]
    restore = {"expected_version": 3, "restore_version": 1, "reason": "Проверка отката"}
    restore_path = releases + "/" + str(uuid4())
    restored = put(restore_path, m, restore, schema="Release")
    assert restored["version"] == 4 and restored["schema"] == dairy1["schema"]
    assert put(restore_path, m, restore, 200) == restored
    put(published_path, m, restore, 409, code="id_conflict")
    print("06–07  concurrent releases and restore after a third version")

    # Fail the second statement of submission in this disposable database only.
    sql("""ALTER TABLE inspections ADD CONSTRAINT force_failure CHECK
           (line_no <> 8 OR status <> 'completed')""")
    try:
        put(result_path, e, {"answers": valid}, 503)
        assert (
            sql(f"SELECT count(*) FROM results WHERE inspection_id='{second.split('/')[-1]}'")
            == "0"
        )
    finally:
        sql("ALTER TABLE inspections DROP CONSTRAINT force_failure")
    pair = (result_path, e, {"answers": valid})
    replay, created = race(pair, pair)
    assert (replay[0], created[0]) == (200, 201) and replay[1] == created[1]
    assert put(result_path, e, {"answers": dict(reversed(list(valid.items())))}, 200) == created[1]
    put(result_path, e, {"answers": dict(valid, quantity=1)}, 409, code="result_locked")
    put(
        first + "/result",
        e,
        {"answers": {"quantity": 12, "expires_on": "2026-12-22"}},
        schema="Result",
    )
    assert put(first, e, start(7), 200)["status"] == "completed"
    starts = race(
        (f"/inspections/{uuid4()}", e, start(10)),
        (f"/inspections/{uuid4()}", e2, start(10, "produce")),
    )
    assert [s for s, _ in starts] == [201, 409] and starts[1][1]["code"] == "line_exists"
    same = (f"/inspections/{uuid4()}", e2, start(11))
    assert [s for s, _ in race(same, same)] == [200, 201]
    print("08–09  rollback, identical retries and racing line reservations")

    for user in [e2, outside, other]:
        get(second, user, status=404)
    get(published_path, other, status=404)
    get(draft, e, status=403)
    put(result_path, e2, {"answers": valid}, 404)
    get("/inspections?limit=0", m, status=400)
    get("/inspections?cursor=wrong", m, status=400)
    for endpoint, schema in [
        (releases, "Releases"),
        (draft, "Drafts"),
        ("/inspections", "Inspections"),
    ]:
        from urllib.parse import quote

        items = []
        cursor = ""
        while True:
            page = get(endpoint + "?limit=1" + cursor, m, schema)
            items.extend(page["items"])
            assert len(items) <= 10
            if not page["next_cursor"]:
                break
            cursor = "&cursor=" + quote(page["next_cursor"], safe="")
        assert items == get(endpoint, m)["items"]
    assert not get("/inspections", other)["items"]
    assert all(row["employee_id"] == old["employee_id"] for row in get("/inspections", e)["items"])
    filtered = get("/inspections?form_key=dairy&status=completed&delivery_ref=SF-204", m)["items"]
    assert sorted(row["line_no"] for row in filtered) == [7, 8, 9]
    print("10  authorization, tenant scope, filters and cursors")

    ack = check_damage_journal(m, m2, e, other, first, second, third)
    decision_path, decision, approved = check_reviews(m, e, other, produce, fields[-1])
    compose("stop", "authoring")
    try:
        get(draft, m, status=503)
        assert put(decision_path, m, decision, 200) == approved
        put(releases + "/" + str(uuid4()), m, command, 503)
        assert put(published_path, m, command, 200) == published
        restored = put(
            releases + "/" + str(uuid4()),
            m,
            dict(restore, expected_version=4, restore_version=2),
        )
        assert restored["version"] == 5
        fresh = "/inspections/" + str(uuid4())
        assert put(fresh, e, start(12))["version"] == 5
        put(fresh + "/result", e, {"answers": valid}, schema="Result")
        damage_page = "/inspections?package_state=damaged&limit=1"
        latest = get(damage_page, m, "Inspections")
        assert latest["items"][0]["line_no"] == 12 and latest["next_cursor"]
        earlier = get(damage_page + "&cursor=" + latest["next_cursor"], m, "Inspections")
        assert earlier["items"][0]["acknowledgement"] == ack
        assert earlier["next_cursor"] is None
    finally:
        compose("up", "-d", "--wait", "authoring")
    get(draft, m, "Drafts")
    committed = check_offline(m, e, e2, outside, catalog, valid)
    request("DELETE", "/sessions/current", e, status=204)
    get(first, e, status=401)
    reopened = get(second, login("employee"), "Inspection")
    assert reopened["schema"] == dairy2["schema"] and reopened["result"]["answers"] == valid
    assert get(second, m, "Inspection") == dict(
        reopened, package_state="damaged", answer_count=4, acknowledgement=ack
    )
    print("11–12  authoring outage, session revocation and original labels")
    sql("UPDATE users SET active=false WHERE login='employee2'")
    get("/inspections", e2, status=401)
    sql(
        "UPDATE sessions SET expires_at=now() "
        "WHERE user_id=(SELECT user_id FROM users WHERE login='manager2')"
    )
    get("/forms", m2, status=401)
    compose("stop", "postgres")
    try:
        get("/forms", m, status=503)
    finally:
        compose("up", "-d", "--wait", "postgres")
    get("/forms", m, "Forms")
    print("extra  inactive users, expired sessions and PostgreSQL restart")

    logs = compose("logs", "--no-log-prefix", "--no-color", "core", "authoring")
    for protected in (
        m,
        m2,
        e,
        e2,
        other,
        outside,
        catalog["grant"],
        valid["comment"],
        approved["review"]["override_reason"],
        os.environ["DEMO_PASSWORD"],
        os.environ["SERVICE_TOKEN"],
    ):
        assert protected not in logs, "Sensitive data in service logs"
    stats = json.loads(
        subprocess.check_output(
            [sys.executable, "scripts/api_stats.py"],
            cwd=ROOT,
            env={**os.environ, "SINCE": "1h"},
        )
    )
    assert stats["requests"] == len(STATUSES)
    for group, count in (
        ("409", STATUSES.count(409)),
        ("422", STATUSES.count(422)),
        ("5xx", sum(status >= 500 for status in STATUSES)),
    ):
        assert count > 0
        assert stats[group]["count"] == count
        assert stats[group]["percent"] == round(100 * count / len(STATUSES), 2)
    print("extra  access logs omit sensitive values and match observed HTTP responses")
    check_key_rotation(login("employee"), *committed)


if __name__ == "__main__":
    if sys.argv[1:] == ["--contract-only"]:
        validate(SPEC)
        print("OpenAPI validated")
    else:
        run()
