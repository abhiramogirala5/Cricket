"""POST /sync/push (API_CONTRACT §5)."""

from __future__ import annotations

from fastapi import APIRouter, BackgroundTasks

from app.api.deps import CurrentUser, OptionalStorageDep, SessionDep
from app.schemas.sync import SyncPushRequest, SyncPushResponse
from app.services.replay_service import remove_files
from app.services.sync import push_events

router = APIRouter(prefix="/sync", tags=["sync"])


@router.post("/push", response_model=SyncPushResponse)
async def push(
    body: SyncPushRequest,
    user: CurrentUser,
    session: SessionDep,
    storage: OptionalStorageDep,
    background: BackgroundTasks,
) -> SyncPushResponse:
    removed_files: list[str] = []
    result = await push_events(session, user.id, body.events, removed_files=removed_files)
    if removed_files and storage is not None:
        background.add_task(remove_files, storage, removed_files)
    return result
