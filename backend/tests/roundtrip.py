"""Serve the Flutter round-trip test through stdin/stdout, with no port or disk database."""

from __future__ import annotations

import asyncio
import json
import sys
from contextlib import redirect_stdout

import httpx

from app.db.base import Base
from app.db.session import create_engine
from app.main import create_app
from tests.conftest import make_settings
from tests.fakes import FakeStorage


async def main() -> None:
    settings = make_settings(database_url="sqlite+aiosqlite://")
    engine = create_engine(settings)
    output = sys.stdout
    try:
        with redirect_stdout(sys.stderr):
            app = create_app(settings, engine=engine, storage=FakeStorage())
            async with engine.begin() as conn:
                await conn.run_sync(Base.metadata.create_all)
            transport = httpx.ASGITransport(app=app)
            async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
                while line := await asyncio.to_thread(sys.stdin.readline):
                    request = json.loads(line)
                    response = await client.request(
                        request["method"],
                        request["url"],
                        headers=request["headers"],
                        content=request["body"],
                    )
                    output.write(json.dumps([response.status_code, response.text]) + "\n")
                    output.flush()
    finally:
        await engine.dispose()


if __name__ == "__main__":
    asyncio.run(main())
