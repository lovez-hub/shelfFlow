"""Insert-only MongoDB storage for draft revisions."""

import asyncio
import hashlib
import json
from datetime import UTC, datetime
from uuid import UUID

from pymongo.asynchronous.collection import AsyncCollection
from pymongo.errors import DuplicateKeyError

from app.domain import Scope

ORDER = [("created_at", -1), ("_id", -1)]


class DraftNotFound(Exception):
    pass


class IDConflict(Exception):
    pass


def _fingerprint(scope: Scope, draft_id: UUID, actor: UUID, body: dict) -> str:
    path = f"/internal/v1/stores/{scope.store_id}/forms/{scope.form_key}/drafts/{draft_id}"
    command = [str(scope.store_id), str(actor), "PUT", path, body]
    encoded = json.dumps(command, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    return hashlib.sha256(encoded.encode()).hexdigest()


class Drafts:
    def __init__(self, collection: AsyncCollection):
        self.collection = collection
        self._indexed = False
        self._index_lock = asyncio.Lock()

    async def ensure_index(self) -> None:
        # Retry after an unavailable database at startup.
        async with self._index_lock:
            if not self._indexed:
                await self.collection.create_index([("store_id", 1), ("form_key", 1), *ORDER])
                self._indexed = True

    async def ready(self) -> None:
        await self.ensure_index()
        await self.collection.database.command("ping")

    async def get(self, scope: Scope, draft_id: UUID) -> dict:
        document = await self.collection.find_one(
            {"store_id": scope.store_id, "form_key": scope.form_key, "_id": draft_id}
        )
        if document is None:
            raise DraftNotFound
        return document

    async def save(
        self, scope: Scope, draft_id: UUID, actor: UUID, body: dict
    ) -> tuple[dict, bool]:
        fingerprint = _fingerprint(scope, draft_id, actor, body)
        now = datetime.now(UTC)
        # BSON stores milliseconds. A replay must return the same timestamp as the first PUT.
        created_at = now.replace(microsecond=now.microsecond // 1000 * 1000)
        document = {
            "_id": draft_id,
            "store_id": scope.store_id,
            "form_key": scope.form_key,
            "author_id": actor,
            "created_at": created_at,
            "fingerprint": fingerprint,
            "schema": body["schema"],
            "base_version": body["base_version"],
        }
        try:
            await self.collection.insert_one(document)
        except DuplicateKeyError:
            saved = await self.get(scope, draft_id)
            if saved["fingerprint"] != fingerprint:
                raise IDConflict from None
            return saved, False
        return document, True

    async def page(
        self, scope: Scope, after: tuple[datetime, UUID] | None, limit: int
    ) -> list[dict]:
        await self.ensure_index()
        query = {"store_id": scope.store_id, "form_key": scope.form_key}
        if after is not None:
            created_at, draft_id = after
            query["$or"] = [
                {"created_at": {"$lt": created_at}},
                {"created_at": created_at, "_id": {"$lt": draft_id}},
            ]
        return await self.collection.find(query).sort(ORDER).limit(limit + 1).to_list()
