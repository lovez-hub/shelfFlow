"""Internal HTTP API. The Go service supplies the store, actor and trace ID."""

import asyncio
import logging
import os
import re
from contextlib import asynccontextmanager
from time import perf_counter
from typing import Annotated
from uuid import uuid4

from fastapi import Depends, FastAPI, Request, Response
from fastapi.responses import JSONResponse
from pymongo import AsyncMongoClient
from pymongo.errors import PyMongoError
from starlette.exceptions import HTTPException

from app.api.pagination import Cursors
from app.api.requests import (
    BadRequest,
    PayloadTooLarge,
    Unauthorized,
    authenticate,
    draft_body,
    page_parameters,
    parse_uuid,
    scope_for,
)
from app.domain import InvalidSchema, Scope
from app.storage import DraftNotFound, Drafts, IDConflict

logger = logging.getLogger("uvicorn.error")
DRAFTS = "/internal/v1/stores/{store_id}/forms/{form_key}/drafts"
FormScope = Annotated[Scope, Depends(scope_for)]

ERRORS = {
    400: ("bad_request", "Проверьте параметры запроса и формат JSON."),
    401: ("unauthorized", "Неверный служебный токен."),
    404: ("not_found", "Черновик не найден."),
    405: ("method_not_allowed", "Метод не поддерживается."),
    409: ("id_conflict", "Этот идентификатор уже использован для другой редакции."),
    413: ("payload_too_large", "Размер запроса превышает 64 КиБ."),
    422: ("invalid_schema", "Проверьте поля и условия показа в форме."),
    503: ("unavailable", "Хранилище черновиков временно недоступно."),
}


def _error(request: Request, status: int, fields: list | None = None) -> JSONResponse:
    code, message = ERRORS[status]
    body = {"code": code, "message": message, "request_id": request.state.request_id}
    if fields:
        body["field_errors"] = fields
    return JSONResponse(body, status_code=status)


def _public(document: dict) -> dict:
    return {
        "draft_id": str(document["_id"]),
        "form_key": document["form_key"],
        "author_id": str(document["author_id"]),
        "created_at": document["created_at"]
        .isoformat(timespec="milliseconds")
        .replace("+00:00", "Z"),
        "schema": document["schema"],
        "base_version": document["base_version"],
    }


@asynccontextmanager
async def lifespan(app: FastAPI):
    uri = os.getenv("MONGO_URI", "mongodb://mongo:27017/shelfflow")
    async with AsyncMongoClient(
        uri,
        uuidRepresentation="standard",
        tz_aware=True,
        maxPoolSize=20,
        serverSelectionTimeoutMS=1200,
        timeoutMS=1500,
    ) as client:
        app.state.drafts = Drafts(client.get_default_database().drafts)
        yield


async def _deadline():
    async with asyncio.timeout(1.8):
        yield


def create_app() -> FastAPI:
    token = os.getenv("SERVICE_TOKEN", "").encode()
    if not token.strip():
        raise RuntimeError("SERVICE_TOKEN is required")
    app = FastAPI(
        lifespan=lifespan,
        dependencies=[Depends(_deadline)],
        openapi_url=None,
        redirect_slashes=False,
    )

    @app.exception_handler(HTTPException)
    async def http_error(request: Request, exc: HTTPException):
        return _error(request, exc.status_code)

    @app.middleware("http")
    async def internal_request(request: Request, call_next):
        start = perf_counter()
        values = request.headers.getlist("x-request-id")
        valid_id = len(values) == 1 and re.fullmatch(r"[A-Za-z0-9_.:-]{1,128}", values[0])
        request.state.request_id = values[0] if valid_id else str(uuid4())
        try:
            if request.url.path != "/readyz":
                request.state.actor = authenticate(request, token)
                if not valid_id:
                    raise BadRequest
            response = await call_next(request)
        except Unauthorized:
            response = _error(request, 401)
        except BadRequest:
            response = _error(request, 400)
        except DraftNotFound:
            response = _error(request, 404)
        except IDConflict:
            response = _error(request, 409)
        except PayloadTooLarge:
            response = _error(request, 413)
        except InvalidSchema as exc:
            response = _error(request, 422, exc.errors)
        except (PyMongoError, TimeoutError):
            response = _error(request, 503)

        response.headers["X-Request-ID"] = request.state.request_id
        logger.info(
            "request_id=%s method=%s route=%s status=%d duration_ms=%.1f",
            request.state.request_id,
            request.method,
            getattr(request.scope.get("route"), "path", "unknown"),
            response.status_code,
            (perf_counter() - start) * 1000,
        )
        return response

    @app.get("/readyz")
    async def ready():
        await app.state.drafts.ready()
        return {"status": "ok"}

    @app.put(DRAFTS + "/{draft_id}")
    async def save(request: Request, response: Response, scope: FormScope, draft_id: str):
        identifier = parse_uuid(draft_id, v4=True)
        body = await draft_body(request)
        document, created = await app.state.drafts.save(
            scope, identifier, request.state.actor, body
        )
        response.status_code = 201 if created else 200
        return _public(document)

    @app.get(DRAFTS + "/{draft_id}")
    async def get(scope: FormScope, draft_id: str):
        document = await app.state.drafts.get(scope, parse_uuid(draft_id, v4=True))
        return _public(document)

    @app.get(DRAFTS)
    async def history(request: Request, scope: FormScope):
        limit, cursor = page_parameters(request)
        cursors = Cursors(scope, token)
        try:
            after = cursors.decode(cursor) if cursor is not None else None
        except ValueError:
            raise BadRequest from None
        rows = await app.state.drafts.page(scope, after, limit)
        return {
            "items": [_public(row) for row in rows[:limit]],
            "next_cursor": cursors.encode(rows[limit - 1]) if len(rows) > limit else None,
        }

    return app
