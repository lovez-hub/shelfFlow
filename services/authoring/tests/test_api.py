import asyncio
import json
import os
from contextlib import asynccontextmanager
from datetime import UTC, datetime
from uuid import UUID, uuid4

import pytest
from httpx import ASGITransport, AsyncClient

from app import api

STORE = str(uuid4())
ACTOR = str(uuid4())
TOKEN = uuid4().hex
HEADERS = {
    "Authorization": f"Bearer {TOKEN}",
    "X-Actor-ID": ACTOR,
    "X-Request-ID": "authoring-test",
}
DRAFTS = f"/internal/v1/stores/{STORE}/forms/dairy/drafts"
DRAFT_ID = str(uuid4())
URL = f"{DRAFTS}/{DRAFT_ID}"
BODY = {
    "base_version": 0,
    "schema": {
        "schema_version": 1,
        "title": "Проверка",
        "components": [
            {"id": "ok", "type": "checkbox", "required": True, "label": "Принято"},
            {"id": "date", "type": "date_picker", "required": False, "label": "Дата"},
        ],
    },
}


@asynccontextmanager
async def open_client(monkeypatch, uri):
    monkeypatch.setenv("SERVICE_TOKEN", TOKEN)
    monkeypatch.setenv("MONGO_URI", uri)
    app = api.create_app()
    async with (
        app.router.lifespan_context(app),
        AsyncClient(transport=ASGITransport(app=app), base_url="http://authoring") as client,
    ):
        yield client


@pytest.fixture
async def client(monkeypatch):
    async with open_client(monkeypatch, "mongodb://127.0.0.1:1/unreachable") as connection:
        yield connection


def assert_error(response, status, code, request_id=HEADERS["X-Request-ID"]):
    assert response.status_code == status
    body = response.json()
    assert body["code"] == code
    assert body["message"]
    assert body["request_id"] == request_id
    assert response.headers["X-Request-ID"] == request_id
    assert set(body) <= {"code", "message", "request_id", "field_errors"}
    assert TOKEN not in response.text


def test_service_token_is_required(monkeypatch):
    monkeypatch.delenv("SERVICE_TOKEN", raising=False)
    with pytest.raises(RuntimeError, match="SERVICE_TOKEN"):
        api.create_app()


@pytest.mark.parametrize("authorization", ["", "Bearer invalid", f"Basic {TOKEN}"])
async def test_authentication_precedes_parsing(client, authorization):
    response = await client.put(
        URL, content=b"{", headers=HEADERS | {"Authorization": authorization}
    )
    assert_error(response, 401, "unauthorized")


@pytest.mark.parametrize(
    "headers", [{"X-Actor-ID": "invalid"}, {"X-Actor-ID": ""}, {"X-Actor-ID": uuid4().hex}]
)
async def test_actor_must_be_a_uuid(client, headers):
    assert_error(await client.get(URL, headers=HEADERS | headers), 400, "bad_request")


async def test_missing_request_id_returns_traceable_error(client):
    response = await client.get(
        URL, headers={k: v for k, v in HEADERS.items() if k != "X-Request-ID"}
    )
    request_id = response.json()["request_id"]
    assert request_id
    assert_error(response, 400, "bad_request", request_id)


@pytest.mark.parametrize(
    "url",
    [
        URL.replace(STORE, "store"),
        URL.replace(DRAFT_ID, "11111111-2222-3333-8444-555555555555"),
        URL.replace("dairy", "other"),
        DRAFTS + "?limit=0",
        DRAFTS + "?limit=51",
        DRAFTS + "?limit=1.5",
        DRAFTS + "?limit=1&limit=2",
        DRAFTS + "?cursor=",
        DRAFTS + "?cursor=forged",
        DRAFTS + "?store_id=" + str(uuid4()),
    ],
)
async def test_invalid_path_or_page_is_bad_request(client, url):
    assert_error(await client.get(url, headers=HEADERS), 400, "bad_request")


@pytest.mark.parametrize(
    "content",
    [
        b"{",
        b"",
        b"\xff",
        b'{"a":{"nested":1,"nested":2}}',
        b'{"value":NaN}',
        b'{"value":Infinity}',
        b'{"value":true}{"value":false}',
        b"[" * 2000 + b"]" * 1999,
    ],
)
async def test_malformed_json(client, content):
    response = await client.put(URL, content=content, headers=HEADERS)
    assert_error(response, 400, "bad_request")


async def test_chunked_body_limit(client):
    async def stream():
        yield b" " * (64 * 1024)
        yield b"{}"

    assert_error(await client.put(URL, content=stream(), headers=HEADERS), 413, "payload_too_large")
    response = await client.put(URL, content=b"{}".ljust(64 * 1024), headers=HEADERS)
    assert_error(response, 422, "invalid_schema")


async def test_error_locations_do_not_contain_pydantic_union_tags(client):
    schema = BODY["schema"] | {"components": [BODY["schema"]["components"][0]] * 2}
    response = await client.put(URL, json=BODY | {"schema": schema}, headers=HEADERS)
    assert_error(response, 422, "invalid_schema")
    assert response.json()["field_errors"] == [
        {"path": "/schema/components/1/id", "code": "duplicate_id"}
    ]


async def test_unreachable_mongo_affects_readiness_and_data_requests(client):
    ready, draft = await asyncio.gather(client.get("/readyz"), client.get(URL, headers=HEADERS))
    assert ready.status_code == 503
    assert_error(draft, 503, "unavailable")
    assert "127.0.0.1" not in draft.text


@pytest.fixture
async def mongo(monkeypatch):
    from urllib.parse import urlsplit, urlunsplit

    from pymongo import AsyncMongoClient

    uri = os.getenv("TEST_MONGO_URI")
    if not uri:
        pytest.skip("Set TEST_MONGO_URI to run tests against a disposable MongoDB database")
    database = "authoring_test_" + uuid4().hex
    target = urlunsplit(urlsplit(uri)._replace(path="/" + database))
    async with AsyncMongoClient(
        target, uuidRepresentation="standard", serverSelectionTimeoutMS=1500
    ) as connection:
        try:
            async with open_client(monkeypatch, target) as client:
                client.headers.update(HEADERS)
                yield client, connection[database].drafts
        finally:
            await connection.drop_database(database)


async def test_saved_draft_is_immutable_and_readable_by_a_colleague(mongo):
    client, documents = mongo
    assert (await client.get("/readyz")).status_code == 200
    first = await client.put(URL, json=BODY)
    assert first.status_code == 201
    saved = first.json()
    assert datetime.fromisoformat(saved["created_at"]).utcoffset().total_seconds() == 0
    assert saved == {
        **BODY,
        "draft_id": DRAFT_ID,
        "form_key": "dairy",
        "author_id": ACTOR,
        "created_at": saved["created_at"],
    }
    # Reordering properties or changing the trace ID must not change the command identity.
    retry = await client.put(
        URL, content=json.dumps(dict(reversed(BODY.items()))), headers={"X-Request-ID": "retry"}
    )
    assert retry.status_code == 200
    assert retry.json() == saved

    reordered = BODY["schema"] | {"components": list(reversed(BODY["schema"]["components"]))}
    for change in ({"base_version": 1}, {"schema": reordered}):
        assert_error(await client.put(URL, json=BODY | change), 409, "id_conflict")

    colleague = {"X-Actor-ID": str(uuid4())}
    assert_error(await client.put(URL, json=BODY, headers=colleague), 409, "id_conflict")
    assert (await client.get(URL, headers=colleague)).json() == saved
    assert await documents.count_documents({}) == 1


async def test_duplicate_insert_race_returns_one_identical_draft(mongo):
    client, documents = mongo
    responses = await asyncio.gather(*(client.put(URL, json=BODY) for _ in range(8)))
    assert sorted(response.status_code for response in responses) == [200] * 7 + [201]
    assert all(response.json() == responses[0].json() for response in responses)
    assert await documents.count_documents({}) == 1


async def test_other_store_or_category_cannot_read_or_reuse_draft(mongo):
    client, _ = mongo
    assert (await client.put(URL, json=BODY)).status_code == 201
    for other in (DRAFTS.replace(STORE, str(uuid4())), DRAFTS.replace("dairy", "produce")):
        path = f"{other}/{DRAFT_ID}"
        assert_error(await client.get(path), 404, "not_found")
        assert_error(await client.put(path, json=BODY), 404, "not_found")
        assert (await client.get(other)).json() == {"items": [], "next_cursor": None}
        assert (await client.put(f"{other}/{uuid4()}", json=BODY)).status_code == 201
    listed = (await client.get(DRAFTS)).json()["items"]
    assert [draft["draft_id"] for draft in listed] == [DRAFT_ID]


async def test_cursor_ties_and_scope_and_no_duplicates_after_new_insert(mongo):
    client, documents = mongo
    ids = sorted([uuid4() for _ in range(21)], reverse=True)
    await documents.insert_many(
        [
            {
                **BODY,
                "_id": draft_id,
                "store_id": UUID(STORE),
                "author_id": UUID(ACTOR),
                "form_key": "dairy",
                "created_at": datetime(2025, 1, 1, 10, 0, 0, 123000, tzinfo=UTC),
            }
            for draft_id in reversed(ids)
        ]
    )
    page = (await client.get(DRAFTS)).json()
    assert [draft["draft_id"] for draft in page["items"]] == list(map(str, ids[:20]))
    cursor = page["next_cursor"]
    assert cursor and (await client.get(DRAFTS)).json()["next_cursor"] == cursor
    assert (await client.put(URL, json=BODY)).status_code == 201
    last = (await client.get(DRAFTS, params={"cursor": cursor})).json()
    assert [draft["draft_id"] for draft in last["items"]] == [str(ids[-1])]
    assert last["next_cursor"] is None
    for other in (DRAFTS.replace(STORE, str(uuid4())), DRAFTS.replace("dairy", "produce")):
        assert_error(await client.get(other, params={"cursor": cursor}), 400, "bad_request")
    assert_error(await client.get(DRAFTS, params={"cursor": cursor + "a"}), 400, "bad_request")
    latest = (await client.get(DRAFTS, params={"limit": 1})).json()
    assert [draft["draft_id"] for draft in latest["items"]] == [DRAFT_ID]
    second = (await client.get(DRAFTS, params={"cursor": latest["next_cursor"], "limit": 1})).json()
    assert second["items"][0]["draft_id"] == str(ids[0])
    indexes = await documents.index_information()
    assert any(
        index["key"] == [("store_id", 1), ("form_key", 1), ("created_at", -1), ("_id", -1)]
        for index in indexes.values()
    )


@pytest.mark.parametrize("value", [[], None, True, 1, "invalid"])
async def test_valid_json_of_wrong_type_is_a_schema_error(client, value):
    response = await client.put(URL, content=json.dumps(value), headers=HEADERS)
    assert_error(response, 422, "invalid_schema")
    assert response.json()["field_errors"][0]["path"] == ""


async def test_conflicting_commands_race_never_replaces_the_winner(mongo):
    client, documents = mongo
    bodies = [BODY, BODY | {"base_version": 1}]
    results = await asyncio.gather(*(client.put(URL, json=body) for body in bodies))
    assert sorted(result.status_code for result in results) == [201, 409]
    winner = next(i for i, result in enumerate(results) if result.status_code == 201)
    assert results[winner].json()["base_version"] == winner
    assert_error(results[1 - winner], 409, "id_conflict")
    assert (await client.get(URL)).json() == results[winner].json()
    assert await documents.count_documents({}) == 1


async def test_failed_validation_does_not_consume_the_id(mongo):
    client, documents = mongo
    assert_error(await client.put(URL, json=BODY | {"base_version": False}), 422, "invalid_schema")
    assert_error(await client.get(URL), 404, "not_found")
    assert (await client.put(URL, json=BODY)).status_code == 201
    assert await documents.count_documents({}) == 1


@pytest.mark.parametrize(
    ("header", "status"),
    [("Authorization", 401), ("X-Actor-ID", 400), ("X-Request-ID", 400)],
)
async def test_ambiguous_service_headers_are_rejected(client, header, status):
    headers = [*HEADERS.items(), (header, HEADERS[header])]
    response = await client.get(URL, headers=headers)
    assert response.status_code == status


async def test_logs_contain_only_trace_route_status_and_duration(client, caplog):
    caplog.set_level("INFO", logger="uvicorn.error")
    body = {"schema": {"title": "Секретные данные"}}
    response = await client.put(URL, json=body, headers=HEADERS)
    assert_error(response, 422, "invalid_schema")
    assert "authoring-test" in caplog.text
    assert "status=422" in caplog.text
    assert "/forms/{form_key}/drafts/{draft_id}" in caplog.text
    assert "duration_ms=" in caplog.text
    assert "Секретные данные" not in caplog.text
    assert TOKEN not in caplog.text
    assert ACTOR not in caplog.text
    assert STORE not in caplog.text
    assert DRAFT_ID not in caplog.text


@pytest.mark.parametrize("body", [rb'{"invalid":"\ud800"}', rb'{"\udc00":"invalid"}'])
async def test_unpaired_surrogates_never_reach_mongo_or_error_paths(client, body):
    assert_error(await client.put(URL, content=body, headers=HEADERS), 400, "bad_request")


@pytest.mark.parametrize(
    "body",
    [rb'{"key":"\u0000"}', rb'{"a\u0000b":1}', rb'{"nested":["text\u0000"]}'],
)
async def test_null_character_is_rejected_before_publication(client, body):
    assert_error(await client.put(URL, content=body, headers=HEADERS), 400, "bad_request")


async def test_literal_backslash_is_not_a_null_character(client):
    body = rb'{"key":"\\u0000"}'
    assert_error(await client.put(URL, content=body, headers=HEADERS), 422, "invalid_schema")


@pytest.mark.parametrize(("depth", "expected"), [(64, 422), (65, 400)])
async def test_json_nesting_matches_go_limit(client, depth, expected):
    body = b"[" * depth + b"1" + b"]" * depth
    assert (await client.put(URL, content=body, headers=HEADERS)).status_code == expected
