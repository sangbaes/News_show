"""
News Show API — FastAPI on Cloud Run
"""
from __future__ import annotations

import os

from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware

from firestore_client import fetch_articles, fetch_article_by_id, fetch_categories
from models import (
    ArticleResponse, ArticleListResponse, CategoryResponse,
    MorningOpeningResponse, PlaylistResponse,
)
from opening_service import create_morning_opening
from playlist_service import build_playlist

app = FastAPI(title="News Show API")

# ── CORS (개인 프로젝트 — 전체 허용) ──
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


# ── 헬스 ──

@app.get("/")
def root():
    return {"status": "ok", "service": "news-show-api"}


@app.get("/health")
def health():
    return {"health": "healthy"}


# ── 기사 목록 ──

@app.get("/articles", response_model=ArticleListResponse)
def get_articles(
    keyword: str | None = None,
    limit: int = Query(default=50, ge=1, le=200),
):
    """최신 기사 목록 (keyword 필터, 최신순)"""
    try:
        items = fetch_articles(keyword=keyword, limit=limit)
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Firestore 조회 실패: {e}")

    return ArticleListResponse(items=items, total=len(items))


# ── 기사 상세 ──

@app.get("/articles/{article_id}", response_model=ArticleResponse)
def get_article(article_id: str):
    """단일 기사 조회"""
    try:
        item = fetch_article_by_id(article_id)
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Firestore 조회 실패: {e}")

    if item is None:
        raise HTTPException(status_code=404, detail="기사를 찾을 수 없습니다")

    return item


# ── 카테고리 목록 ──

@app.get("/categories", response_model=list[CategoryResponse])
def get_categories():
    """키워드(카테고리)별 기사 수"""
    try:
        return fetch_categories()
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Firestore 조회 실패: {e}")


# ── DJ ROUM 모닝 오프닝 ──

@app.get("/opening", response_model=MorningOpeningResponse)
def get_morning_opening():
    """DJ ROUM 모닝 오프닝 — 스크립트 + TTS 오디오 + 요약 카드"""
    try:
        result = create_morning_opening()
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"오프닝 생성 실패: {e}")

    return result


# ── DJ ROUM 플레이리스트 ──

@app.get("/playlist/full", response_model=PlaylistResponse)
def get_playlist_full(keywords: str | None = Query(default=None)):
    """전체 기사 낭독 플레이리스트 (Music + Full Narration)"""
    try:
        kw_list = [k.strip() for k in keywords.split(",") if k.strip()] if keywords else None
        result = build_playlist(mode="full", keywords=kw_list)
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"플레이리스트 생성 실패: {e}")

    return result


@app.get("/playlist/summary", response_model=PlaylistResponse)
def get_playlist_summary(keywords: str | None = Query(default=None)):
    """짧은 요약 플레이리스트 (Music + Short Summary)"""
    try:
        kw_list = [k.strip() for k in keywords.split(",") if k.strip()] if keywords else None
        result = build_playlist(mode="summary", keywords=kw_list)
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"플레이리스트 생성 실패: {e}")

    return result
