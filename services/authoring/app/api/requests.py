"""Strict decoding at the internal HTTP boundary."""

import hmac
import json
import re
from uuid import UUID

from fastapi import Request

from app.domain import Scope, parse_draft

MAX_BODY = 64 * 1024


class BadRequest(Exception):
    pass


class Unauthorized(Exception):
    pass


class PayloadTooLarge(Exception):
    pass


def parse_uuid(value: str, *, v4: bool = False) -> UUID:
    try:
        identifier = UUID(value)
    except ValueError:
        raise BadRequest from None
    if str(identifier) != value.lower() or (v4 and identifier.version != 4):
        raise BadRequest
    return identifier


def authenticate(request: Request, token: bytes) -> UUID:
    credentials = request.headers.getlist("authorization")
    if len(credentials) != 1 or not hmac.compare_digest(
        credentials[0].encode(), b"Bearer " + token
    ):
        raise Unauthorized
    actors = request.headers.getlist("x-actor-id")
    if len(actors) != 1:
        raise BadRequest
    return parse_uuid(actors[0])


def scope_for(store_id: str, form_key: str) -> Scope:
    if form_key not in {"dairy", "produce"}:
        raise BadRequest
    return Scope(parse_uuid(store_id), form_key)


def page_parameters(request: Request) -> tuple[int, str | None]:
    params = request.query_params
    if set(params) - {"limit", "cursor"} or len(params.multi_items()) != len(params):
        raise BadRequest
    limit = params.get("limit", "20")
    if not re.fullmatch(r"[1-9][0-9]?", limit) or int(limit) > 50:
        raise BadRequest
    return int(limit), params.get("cursor")


def _unique_keys(pairs: list[tuple[str, object]]) -> dict:
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise BadRequest
    return obj


def _reject_constant(_value: str) -> None:
    raise BadRequest


def _validate_json(value: object, depth: int = 0) -> None:
    # Match the Go decoder and reject strings PostgreSQL JSONB cannot represent.
    if depth > 64:
        raise BadRequest
    if isinstance(value, str):
        if "\x00" in value:
            raise BadRequest
        value.encode("utf-8")
    elif isinstance(value, list):
        for item in value:
            _validate_json(item, depth + 1)
    elif isinstance(value, dict):
        for key, item in value.items():
            _validate_json(key, depth)
            _validate_json(item, depth + 1)


async def draft_body(request: Request) -> dict:
    buffer = bytearray()
    async for chunk in request.stream():
        if len(buffer) + len(chunk) > MAX_BODY:
            raise PayloadTooLarge
        buffer.extend(chunk)
    try:
        data = json.loads(
            buffer.decode("utf-8"), object_pairs_hook=_unique_keys, parse_constant=_reject_constant
        )
        _validate_json(data)
    except (ValueError, RecursionError):
        raise BadRequest from None
    return parse_draft(data)
