"""
뉴스 워커 메인 오케스트레이터
──────────────────────────────
파이프라인:
1. Firestore에서 전체 유저 키워드 로드
2. 글로벌 키워드 중복 제거
3. 키워드별 네이버 뉴스 수집
4. URL 해시 기반 중복 기사 제거
5. Ollama gpt-oss:20b로 기사 요약
6. Firestore에 요약 기사 저장
7. Ollama로 아침 브리핑 스크립트 생성 + macOS 유나 음성 렌더링 (로컬 재생용)
8. Ollama로 주간 추천 키워드 생성 → Firestore 저장
9. TTL 기반 오래된 기사 자동 삭제
"""
from __future__ import annotations

import signal
import sys
import time
from pathlib import Path

from collector import NaverNewsCollector
from local_briefing import LocalBriefingGenerator
from recommender import KeywordRecommender
from summarizer import NewsSummarizer
from uploader import FirestoreClient
from utils import load_config, setup_logger

logger = setup_logger("main")

SCRIPT_DIR = Path(__file__).resolve().parent


def run_pipeline(config: dict) -> None:
    """전체 파이프라인 1회 실행"""
    start_time = time.time()
    logger.info("=" * 60)
    logger.info("뉴스 워커 파이프라인 시작")
    logger.info("=" * 60)

    # ── 클라이언트 초기화 ──
    firestore_client = FirestoreClient(
        project_id=config["firestore"]["project_id"],
        credentials_path=config["firestore"].get("credentials_path"),
    )

    collector = NaverNewsCollector(
        client_id=config["naver"]["client_id"],
        client_secret=config["naver"]["client_secret"],
    )

    summarizer = NewsSummarizer(
        model=config["ollama"]["model"],
        endpoint=config["ollama"]["endpoint"],
    )

    # ── Ollama 헬스체크 ──
    if not summarizer.check_health():
        logger.error("Ollama 서버 연결 실패. 'ollama serve' 실행 여부 확인 필요")
        collector.close()
        summarizer.close()
        return

    logger.info("Ollama 서버 정상 연결 (model: %s)", config["ollama"]["model"])

    try:
        # ── STEP 1: 키워드 로드 (config 우선, 없으면 Firestore users) ──
        config_keywords = [k for k in config.get("keywords", []) if k and k.strip()]
        if config_keywords:
            keywords = config_keywords
            user_profiles = []  # 로컬 키워드 사용 — Firestore last_keywords 업데이트 스킵
            logger.info("[STEP 1] 로컬 config 키워드 사용 (%d개): %s",
                        len(keywords), ", ".join(keywords))
        else:
            logger.info("[STEP 1] Firestore 유저 키워드 로드")
            keywords, user_profiles = firestore_client.load_all_user_keywords()

        if not keywords:
            logger.warning("등록된 키워드가 없습니다. 파이프라인 종료")
            return

        # ── STEP 2: 뉴스 수집 ──
        logger.info("[STEP 2] 네이버 뉴스 수집 (키워드 %d개)", len(keywords))
        display = config.get("worker", {}).get("max_articles_per_keyword", 20)
        articles = collector.collect_all(keywords, display=display)

        if not articles:
            logger.warning("수집된 기사가 없습니다. 파이프라인 종료")
            return

        # ── STEP 3: 이미 저장된 기사 필터링 ──
        logger.info("[STEP 3] 기존 기사 중복 확인")
        existing_hashes = firestore_client.get_existing_article_hashes()
        new_articles = [a for a in articles if a.url_hash not in existing_hashes]
        logger.info(
            "신규 기사: %d건 (기존 %d건 스킵)",
            len(new_articles), len(articles) - len(new_articles),
        )

        if not new_articles:
            logger.info("신규 기사 없음. 요약 단계 스킵")
        else:
            # ── STEP 4: Ollama 요약 ──
            logger.info("[STEP 4] 기사 요약 시작 (%d건)", len(new_articles))
            summarizer.summarize_articles(new_articles)

            # ── STEP 5: Firestore 업로드 ──
            logger.info("[STEP 5] Firestore 업로드")
            firestore_client.upload_articles(new_articles)

        # ── STEP 5.5: 로컬 아침 브리핑 생성 (Ollama 스크립트 + macOS 유나 음성) ──
        briefing_cfg = config.get("briefing", {})
        output_dir = (SCRIPT_DIR / briefing_cfg.get("output_dir", "briefing"))
        briefing_gen = LocalBriefingGenerator(
            ollama_endpoint=config["ollama"]["endpoint"],
            # 브리핑 전용 모델(기본 qwen3.8:27b) — 없으면 전역 모델로 폴백
            ollama_model=briefing_cfg.get("model", config["ollama"]["model"]),
            output_dir=str(output_dir),
            voice=briefing_cfg.get("voice", "Yuna (Premium)"),
            rate=briefing_cfg.get("rate", 195),
            top_n=briefing_cfg.get("top_n", 8),
        )
        briefing_articles = new_articles if new_articles else articles
        logger.info("[STEP 5.5] 아침 브리핑 생성 (기사 %d건 기반)", len(briefing_articles))
        result = briefing_gen.build(briefing_articles)
        briefing_gen.close()
        if result and result.get("audio_path"):
            logger.info("브리핑 음성 준비 완료: %s", result["audio_path"])
        else:
            logger.warning("브리핑 음성 생성 실패")

        # ── STEP 6: 주간 추천 키워드 생성 (Ollama 로컬) ──
        logger.info("[STEP 6] 주간 추천 키워드 생성")
        recommender = KeywordRecommender(
            openai_api_key="",  # OpenAI 미사용 — Ollama 로컬만 사용
            ollama_endpoint=config["ollama"]["endpoint"],
            ollama_model=config["ollama"]["model"],
        )
        article_titles = [a.title for a in articles]
        recommendation = recommender.generate_weekly(
            user_keywords=keywords,
            article_titles=article_titles,
        )
        if recommendation.keywords:
            firestore_client.upload_recommendation(recommendation)
        else:
            logger.warning("추천 키워드 생성 실패")

        # ── STEP 7: 유저 last_keywords 업데이트 (Firestore 키워드 사용 시에만) ──
        if user_profiles:
            logger.info("[STEP 7] 유저 last_keywords 업데이트")
            firestore_client.update_user_last_keywords(user_profiles)

        # ── STEP 8: TTL — 오래된 기사 삭제 ──
        ttl_days = config.get("worker", {}).get("ttl_days", 30)
        logger.info("[STEP 8] TTL 정리 (기준: %d일)", ttl_days)
        firestore_client.delete_expired_articles(ttl_days=ttl_days)

    except Exception as e:
        logger.exception("파이프라인 실행 중 오류: %s", e)
    finally:
        collector.close()
        summarizer.close()

    elapsed = time.time() - start_time
    logger.info("=" * 60)
    logger.info("파이프라인 완료 (소요 시간: %.1f초)", elapsed)
    logger.info("=" * 60)


def main():
    config = load_config()

    def signal_handler(sig, frame):
        logger.info("종료 시그널 수신. 워커 종료")
        sys.exit(0)

    signal.signal(signal.SIGINT, signal_handler)
    signal.signal(signal.SIGTERM, signal_handler)

    schedule_time = config.get("worker", {}).get("schedule_time", "02:00")
    logger.info("뉴스 워커 시작 (예약 시간: %s)", schedule_time)

    # 즉시 1회 실행
    run_pipeline(config)

    # 스케줄 루프 (매일 지정 시간 실행)
    import schedule

    schedule.every().day.at(schedule_time).do(run_pipeline, config=config)

    while True:
        schedule.run_pending()
        time.sleep(60)


if __name__ == "__main__":
    if "--once" in sys.argv:
        config = load_config()
        run_pipeline(config)
    else:
        main()
