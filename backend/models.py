"""
API 응답 모델 — Firestore articles 컬렉션 기준
"""
from __future__ import annotations

from pydantic import BaseModel


class ArticleResponse(BaseModel):
    """단일 기사 응답"""
    id: str
    title: str
    url: str
    keyword: str
    summary: list[str] = []
    created_at: str | None = None
    published_at: str | None = None


class ArticleListResponse(BaseModel):
    """기사 목록 응답"""
    items: list[ArticleResponse]
    total: int


class CategoryResponse(BaseModel):
    """카테고리 (keyword) 정보"""
    name: str
    article_count: int = 0


# ── DJ ROUM 모닝 오프닝 ──


class SummaryCard(BaseModel):
    """뉴스 요약 카드"""
    id: str
    title: str
    keyword: str
    summary: list[str] = []
    url: str = ""


class MorningOpeningResponse(BaseModel):
    """모닝 오프닝 응답"""
    opening_script: str
    opening_audio_base64: str
    summary_cards: list[SummaryCard] = []
    date: str


# ── DJ ROUM 재생 플레이리스트 ──


class PlaylistItem(BaseModel):
    """플레이리스트 아이템 (낭독 또는 음악 쉬는 시간)"""
    id: str
    type: str                          # "narration" | "music_break"
    title: str = ""
    keyword: str = ""
    script: str = ""
    audio_base64: str = ""
    duration_estimate: float = 0.0
    after_index: int | None = None     # music_break 전용


class PlaylistResponse(BaseModel):
    """플레이리스트 응답"""
    mode: str                          # "full" | "summary"
    items: list[PlaylistItem] = []
    total_items: int = 0
    estimated_minutes: float = 0.0
