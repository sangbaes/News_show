"""
Firestore 접근 계층 — articles 컬렉션 읽기 전용
GCS에서 사전 생성된 TTS 오디오 읽기 지원
"""
from __future__ import annotations

import base64
import os
from collections import Counter
from datetime import datetime, timedelta, timezone
from pathlib import Path

from google.cloud import firestore
from google.cloud import storage as gcs

# ── GCS 버킷 ──
GCS_BUCKET = "sb-newsshow-audio"


_db: firestore.Client | None = None
_gcs_client: gcs.Client | None = None

# secrets 폴더의 서비스 계정 키 경로
_SECRETS_KEY = Path(__file__).resolve().parent.parent / "secrets" / "sb-newsshow-46d4f733d691.json"


def get_db() -> firestore.Client:
    """싱글턴 Firestore Client — secrets 폴더의 키 자동 로드"""
    global _db
    if _db is None:
        # 환경변수에 없으면 secrets 폴더에서 로드
        if not os.environ.get("GOOGLE_APPLICATION_CREDENTIALS") and _SECRETS_KEY.exists():
            os.environ["GOOGLE_APPLICATION_CREDENTIALS"] = str(_SECRETS_KEY)
        _db = firestore.Client()
    return _db


def _get_gcs_bucket():
    """싱글턴 GCS 버킷 — Cloud Run에서는 서비스 계정 자동 인증"""
    global _gcs_client
    if _gcs_client is None:
        if not os.environ.get("GOOGLE_APPLICATION_CREDENTIALS") and _SECRETS_KEY.exists():
            _gcs_client = gcs.Client.from_service_account_json(str(_SECRETS_KEY))
        else:
            _gcs_client = gcs.Client()
    return _gcs_client.bucket(GCS_BUCKET)


def read_audio_from_gcs(gcs_path: str) -> str:
    """GCS에서 오디오 파일 읽어서 base64 문자열로 반환"""
    try:
        bucket = _get_gcs_bucket()
        blob = bucket.blob(gcs_path)
        audio_bytes = blob.download_as_bytes()
        return base64.b64encode(audio_bytes).decode("utf-8")
    except Exception as e:
        print(f"[GCS] 오디오 읽기 실패: {gcs_path} — {e}")
        return ""


def _ts_to_iso(val) -> str | None:
    """Firestore Timestamp → ISO 문자열"""
    if val is None:
        return None
    try:
        return val.isoformat()
    except AttributeError:
        return str(val)


def _doc_to_dict(doc) -> dict:
    """Firestore 문서를 API 응답용 dict로 변환"""
    d = doc.to_dict()
    result = {
        "id": doc.id,
        "title": d.get("title", ""),
        "url": d.get("url", ""),
        "keyword": d.get("keyword", ""),
        "summary": d.get("summary", []),
        "created_at": _ts_to_iso(d.get("created_at")),
        "published_at": _ts_to_iso(d.get("published_at")),
    }
    # TTS 사전 생성 필드 (있으면 포함)
    if "narration_script" in d:
        result["narration_script"] = d["narration_script"]
    if "narration_audio_gcs" in d:
        result["narration_audio_gcs"] = d["narration_audio_gcs"]
    if "audio_duration" in d:
        result["audio_duration"] = d["audio_duration"]
    return result


def fetch_articles(
    keyword: str | None = None,
    keywords: list[str] | None = None,
    limit: int = 50,
    since_hours: int | None = None,
) -> list[dict]:
    """
    articles 컬렉션 조회 (created_at DESC)
    keyword: 단일 키워드 필터
    keywords: 여러 키워드 OR 필터 (Firestore 'in' 쿼리, 30개 단위 청킹)
    since_hours: 최근 N시간 이내 기사만 조회 (None이면 전체)
    """
    db = get_db()

    # 시간 필터용 cutoff 계산
    cutoff = None
    if since_hours:
        cutoff = datetime.now(timezone.utc) - timedelta(hours=since_hours)

    def _apply_time_filter(docs: list[dict]) -> list[dict]:
        """클라이언트 사이드 시간 필터 (복합 인덱스 없이 동작)"""
        if cutoff is None:
            return docs
        cutoff_iso = cutoff.isoformat()
        return [d for d in docs if (d.get("created_at") or "") >= cutoff_iso]

    if keyword:
        query = db.collection("articles").where(
            filter=firestore.FieldFilter("keyword", "==", keyword)
        ).limit(limit * 3)
        results = [_doc_to_dict(doc) for doc in query.stream()]
        results = _apply_time_filter(results)
        results.sort(key=lambda x: x.get("created_at") or "", reverse=True)
        return results[:limit]

    if keywords:
        # Firestore 'in' 쿼리는 최대 30개 — 30개 단위로 청킹
        per_chunk_limit = max(limit * 3, 30)
        all_results = []
        for i in range(0, len(keywords), 30):
            chunk = keywords[i:i + 30]
            query = db.collection("articles").where(
                filter=firestore.FieldFilter("keyword", "in", chunk)
            ).limit(per_chunk_limit)
            all_results.extend(_doc_to_dict(doc) for doc in query.stream())

        all_results = _apply_time_filter(all_results)
        all_results.sort(key=lambda x: x.get("created_at") or "", reverse=True)
        return all_results[:limit]

    # 필터 없음 — 전체 최신 기사
    query = db.collection("articles").order_by(
        "created_at", direction=firestore.Query.DESCENDING
    ).limit(limit)
    results = [_doc_to_dict(doc) for doc in query.stream()]
    return _apply_time_filter(results)[:limit]


def fetch_article_by_id(doc_id: str) -> dict | None:
    """단일 기사 조회"""
    db = get_db()
    doc = db.collection("articles").document(doc_id).get()
    if not doc.exists:
        return None
    return _doc_to_dict(doc)


def fetch_today_opening() -> dict | None:
    """오늘의 사전 생성된 오프닝 조회 (openings/{YYYY-MM-DD})
    Firestore에서 메타데이터 + GCS에서 오디오 읽기
    """
    db = get_db()
    kst = timezone(timedelta(hours=9))
    today_key = datetime.now(kst).strftime("%Y-%m-%d")

    doc = db.collection("openings").document(today_key).get()
    if not doc.exists:
        return None

    d = doc.to_dict()
    gcs_path = d.get("opening_audio_gcs", "")
    if not gcs_path:
        return None

    # GCS에서 오디오 읽어서 base64로 변환
    audio_b64 = read_audio_from_gcs(gcs_path)
    if not audio_b64:
        return None

    return {
        "opening_script": d.get("opening_script", ""),
        "opening_audio_base64": audio_b64,
        "summary_cards": d.get("summary_cards", []),
        "date": d.get("date", ""),
    }


def fetch_categories() -> list[dict]:
    """keyword별 기사 수 집계"""
    db = get_db()
    docs = db.collection("articles").select(["keyword"]).stream()

    counter: Counter[str] = Counter()
    for doc in docs:
        kw = doc.to_dict().get("keyword", "기타")
        counter[kw] += 1

    return [
        {"name": name, "article_count": count}
        for name, count in counter.most_common()
    ]
