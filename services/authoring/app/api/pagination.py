"""Signed bookmarks tied to a single store and category."""

import base64
import hmac
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from struct import Struct
from uuid import UUID

from app.domain import Scope

EPOCH = datetime(1970, 1, 1, tzinfo=UTC)
MILLISECOND = timedelta(milliseconds=1)
BOOKMARK = Struct(">q16s")


@dataclass(frozen=True)
class Cursors:
    scope: Scope
    secret: bytes

    def _sign(self, bookmark: bytes) -> str:
        data = self.scope.store_id.bytes + self.scope.form_key.encode() + bookmark
        signature = hmac.digest(self.secret, data, "sha256")
        return base64.urlsafe_b64encode(bookmark + signature).rstrip(b"=").decode()

    def encode(self, document: dict) -> str:
        timestamp = (document["created_at"] - EPOCH) // MILLISECOND
        return self._sign(BOOKMARK.pack(timestamp, document["_id"].bytes))

    def decode(self, value: str) -> tuple[datetime, UUID]:
        if not value.isascii() or len(value) > 128:
            raise ValueError("Invalid cursor")
        bookmark = base64.urlsafe_b64decode(value + "===")[: BOOKMARK.size]
        if len(bookmark) != BOOKMARK.size or not hmac.compare_digest(self._sign(bookmark), value):
            raise ValueError("Invalid cursor")
        timestamp, identifier = BOOKMARK.unpack(bookmark)
        return EPOCH + MILLISECOND * timestamp, UUID(bytes=identifier)
