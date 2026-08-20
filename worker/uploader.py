"""
Firestore 연동 모듈
- 유저 키워드 로드
- 기사 저장 (해시 기반 중복 방지)
- 추천 키워드 저장
- 오래된 기사 자동 삭제 (TTL)
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

from google.cloud import firestore

from models import Article, UserProfile, WeeklyRecommendation
from utils import setup_logger

logger = setup_logger("uploader")


class FirestoreClient:
    """Firestore 읽기/쓰기 클라이언트"""

    def __init__(self, project_id: str, credentials_path: str | None = None):
        if credentials_path:
            self.db = firestore.Client.from_service_account_json(
                credentials_path, project=project_id,
            )
        else:
            self.db = firestore.Client(project=project_id)
        logger.info("Firestore 연결 완료 (project: %s)", project_id)

    # ─── 유저 키워드 로드 ───

    def load_all_user_keywords(self) -> tuple[list[str], list[UserProfile]]:
        """
        모든 유저의 키워드를 로드하고 글로벌 중복 제거된 키워드 리스트 반환
        Returns:
            (deduplicated_keywords, user_profiles)
        """
        users_ref = self.db.collection("users")
        docs = users_ref.stream()

        profiles: list[UserProfile] = []
        all_keywords: set[str] = set()

        for doc in docs:
            data = doc.to_dict()
            profile = UserProfile.from_firestore(doc.id, data)
            profiles.append(profile)
            all_keywords.update(profile.keywords)

        keywords = sorted(all_keywords)
        logger.info(
            "유저 %d명, 고유 키워드 %d개 로드",
            len(profiles), len(keywords),
        )
        return keywords, profiles

    # ─── 기사 저장 ───

    def upload_articles(self, articles: list[Article]) -> int:
        """
        기사 리스트를 Firestore에 저장
        URL 해시를 문서 ID로 사용하여 중복 방지
        Returns:
            저장된 기사 수
        """
        batch = self.db.batch()
        count = 0

        for article in articles:
            doc_ref = self.db.collection("articles").document(article.url_hash)
            batch.set(doc_ref, article.to_firestore(), merge=True)
            count += 1

            # Firestore batch는 최대 500개
            if count % 400 == 0:
                batch.commit()
                batch = self.db.batch()
                logger.info("배치 커밋: %d건", count)

        if count % 400 != 0:
            batch.commit()

        logger.info("기사 업로드 완료: 총 %d건", count)
        return count

    def get_existing_article_hashes(self) -> set[str]:
        """이미 저장된 기사의 해시 목록 조회"""
        docs = self.db.collection("articles").select(["__name__"]).stream()
        hashes = {doc.id for doc in docs}
        logger.info("기존 기사 해시 %d개 로드", len(hashes))
        return hashes

    # ─── 기사 오디오 필드 업데이트 ───

    def update_article_audio(self, articles: list[Article]) -> int:
        """
        기사별 오디오 필드만 Firestore에 merge 업데이트
        (narration_script, narration_audio_base64, audio_duration)
        Returns:
            업데이트된 기사 수
        """
        batch = self.db.batch()
        count = 0

        for article in articles:
            # GCS에 오디오가 업로드된 기사만 업데이트
            if not article.narration_audio_gcs:
                continue

            doc_ref = self.db.collection("articles").document(article.url_hash)
            audio_fields = {
                "narration_script": article.narration_script,
                "narration_audio_gcs": article.narration_audio_gcs,
                "audio_duration": article.audio_duration,
            }
            batch.set(doc_ref, audio_fields, merge=True)
            count += 1

            if count % 400 == 0:
                batch.commit()
                batch = self.db.batch()
                logger.info("오디오 배치 업데이트: %d건", count)

        if count > 0 and count % 400 != 0:
            batch.commit()

        logger.info("기사 오디오 업데이트 완료: 총 %d건", count)
        return count

    # ─── 오프닝 저장 ───

    def upload_opening(self, opening_data: dict) -> None:
        """오늘의 오프닝 데이터를 openings/{date_key} 문서에 저장"""
        date_key = opening_data.pop("date_key")  # "YYYY-MM-DD"
        doc_ref = self.db.collection("openings").document(date_key)
        doc_ref.set(opening_data)
        logger.info("오프닝 저장 완료: openings/%s", date_key)

    # ─── 추천 키워드 저장 ───

    def upload_recommendation(self, recommendation: WeeklyRecommendation) -> None:
        """주간 추천 키워드 저장"""
        doc_ref = self.db.collection("recommendations").document("weekly")
        doc_ref.set(recommendation.to_firestore())
        logger.info("추천 키워드 %d개 저장 완료", len(recommendation.keywords))

    # ─── 유저 키워드 업데이트 ───

    def update_user_last_keywords(self, profiles: list[UserProfile]) -> None:
        """각 유저의 last_keywords를 현재 keywords로 업데이트"""
        batch = self.db.batch()

        for profile in profiles:
            doc_ref = self.db.collection("users").document(profile.user_id)
            batch.update(doc_ref, {"last_keywords": profile.keywords})

        batch.commit()
        logger.info("유저 %d명 last_keywords 업데이트 완료", len(profiles))

    # ─── TTL: 오래된 기사 자동 삭제 ───

    def delete_expired_articles(self, ttl_days: int = 30) -> int:
        """
        created_at이 ttl_days보다 오래된 기사를 삭제
        Returns:
            삭제된 기사 수
        """
        cutoff = datetime.now(timezone.utc) - timedelta(days=ttl_days)
        articles_ref = self.db.collection("articles")

        # created_at < cutoff 인 문서 조회
        expired_docs = (
            articles_ref
            .where("created_at", "<", cutoff)
            .stream()
        )

        deleted = 0
        batch = self.db.batch()

        for doc in expired_docs:
            batch.delete(doc.reference)
            deleted += 1

            # Firestore batch 최대 500개
            if deleted % 400 == 0:
                batch.commit()
                batch = self.db.batch()
                logger.info("TTL 배치 삭제: %d건", deleted)

        if deleted % 400 != 0:
            batch.commit()

        if deleted > 0:
            logger.info("TTL 정리 완료: %d일 이전 기사 %d건 삭제", ttl_days, deleted)
        else:
            logger.info("TTL 정리: 삭제할 만료 기사 없음 (기준: %d일)", ttl_days)

        return deleted
