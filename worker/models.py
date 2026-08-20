"""
데이터 모델 정의
"""
from __future__ import annotations

import hashlib
from dataclasses import dataclass, field
from datetime import datetime


@dataclass
class Article:
    """수집된 뉴스 기사"""
    title: str
    url: str
    keyword: str
    description: str = ""
    source: str = ""
    published_at: datetime | None = None
    summary: list[str] = field(default_factory=list)
    created_at: datetime = field(default_factory=datetime.now)
    # ── 사전 생성 TTS 오디오 필드 ──
    narration_script: str = ""
    narration_audio_gcs: str = ""       # GCS 경로 (예: narrations/{hash}.mp3)
    audio_duration: float = 0.0

    @property
    def url_hash(self) -> str:
        return hashlib.sha256(self.url.encode("utf-8")).hexdigest()[:16]

    def to_firestore(self) -> dict:
        data = {
            "title": self.title,
            "url": self.url,
            "keyword": self.keyword,
            "published_at": self.published_at,
            "summary": self.summary,
            "created_at": self.created_at,
        }
        # TTS 필드는 값이 있을 때만 포함 (merge=True 호환)
        if self.narration_script:
            data["narration_script"] = self.narration_script
        if self.narration_audio_gcs:
            data["narration_audio_gcs"] = self.narration_audio_gcs
        if self.audio_duration > 0:
            data["audio_duration"] = self.audio_duration
        return data


@dataclass
class UserProfile:
    """Firestore 유저 프로필"""
    user_id: str
    keywords: list[str] = field(default_factory=list)
    last_keywords: list[str] = field(default_factory=list)
    created_at: datetime | None = None

    @classmethod
    def from_firestore(cls, doc_id: str, data: dict) -> UserProfile:
        return cls(
            user_id=doc_id,
            keywords=data.get("keywords", []),
            last_keywords=data.get("last_keywords", []),
            created_at=data.get("created_at"),
        )


@dataclass
class KeywordCategory:
    """카테고리별 키워드"""
    name: str
    keywords: list[str]


@dataclass
class WeeklyRecommendation:
    """주간 추천 키워드"""
    generated_at: datetime
    keywords: list[str]
    categories: list[KeywordCategory] = field(default_factory=list)

    def to_firestore(self) -> dict:
        result = {
            "generated_at": self.generated_at,
            "keywords": self.keywords,
        }
        if self.categories:
            result["categories"] = [
                {"name": c.name, "keywords": c.keywords}
                for c in self.categories
            ]
        return result
