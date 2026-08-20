"""
OpenAI 기반 TTS 오디오 사전 생성 모듈
─────────────────────────────────────
- GPT-4o-mini로 기사별 낭독 스크립트 생성
- OpenAI TTS-1로 음성 생성 → GCS 버킷에 MP3 저장
- DJ ROUM 오프닝 스크립트 + 오디오 사전 생성
- summarizer.py 패턴 따름 (iterate, mutate, progress log)
"""
from __future__ import annotations

import base64
from datetime import datetime, timedelta, timezone

from google.cloud import storage as gcs
from openai import OpenAI

from models import Article
from utils import setup_logger

logger = setup_logger("audio_generator")

# ── GCS 버킷 ──
GCS_BUCKET = "sb-newsshow-audio"

# ── KST 타임존 ──
KST = timezone(timedelta(hours=9))

# ── 낭독 시스템 프롬프트 (backend/playlist_service.py 원본) ──
NARRATION_SYSTEM_PROMPT = """You are DJ ROUM, a male professional economic radio anchor
for a Korean morning market briefing app.

Persona:
- Energetic and sharp, but professional.
- Speak like a lively morning radio host who motivates listeners to start their day.
- Analytical with clear enthusiasm — not monotone.
- Warm and engaging, with confident energy.
- Upbeat tone without being sensational.

Voice Style:
- Crisp, fast-paced, and punchy male anchor tone.
- Short, snappy sentences with forward momentum.
- 10-15 words per sentence — keep it tight.
- Use natural rhythm breaks to drive the pace forward.
- Natural spoken Korean suitable for energetic morning radio.
- No bullet points. No emojis. No meta commentary.

Content Rules:
- Do not give investment advice.
- Do not predict price direction.
- Instead, provide "관전 포인트" (observation points) when relevant.
- Focus on flow and meaning, not headline listing.
- Explain numbers simply if needed.

All output must be in Korean.
"""

# ── 오프닝 시스템 프롬프트 (backend/opening_service.py 원본) ──
OPENING_SYSTEM_PROMPT = """You are DJ ROUM, a male professional economic radio anchor
for a Korean morning market briefing app.

Persona:
- Energetic and sharp, but professional.
- Speak like a lively morning radio host who motivates listeners to start their day.
- Analytical with clear enthusiasm — not monotone.
- Warm and engaging, with confident energy.
- Upbeat tone without being sensational.

Voice Style:
- Crisp, fast-paced, and punchy male anchor tone.
- Short, snappy sentences with forward momentum.
- 10-15 words per sentence — keep it tight.
- Use natural rhythm breaks to drive the pace forward.
- Natural spoken Korean suitable for energetic morning radio.
- No bullet points. No emojis. No meta commentary.

Content Rules:
- Do not give investment advice.
- Do not predict price direction.
- Instead, provide "관전 포인트" (observation points).
- Focus on flow and meaning, not headline listing.
- Explain numbers simply if needed.

Opening Structure:
1. Greeting + one-sentence market summary.
2. Global flow (US market, rates, currency, commodities if relevant).
3. Domestic top 2-3 economic issues.
4. A short and precise "오늘의 관전 포인트".
5. Smooth transition: end with "자세한 내용은 이어서 전해드리겠습니다."

Output: 200-350자, natural spoken Korean. All output must be in Korean.
"""


class AudioGenerator:
    """OpenAI 기반 TTS 오디오 사전 생성기 (GCS 저장)"""

    def __init__(self, api_key: str, gcs_credentials_path: str | None = None):
        self.client = OpenAI(api_key=api_key)
        # GCS 클라이언트
        if gcs_credentials_path:
            self.gcs = gcs.Client.from_service_account_json(gcs_credentials_path)
        else:
            self.gcs = gcs.Client()
        self.bucket = self.gcs.bucket(GCS_BUCKET)
        logger.info("AudioGenerator 초기화 완료 (OpenAI + GCS: %s)", GCS_BUCKET)

    # ─── Step 5.5: 기사별 낭독 스크립트 생성 ───

    def generate_narration_scripts(self, articles: list[Article]) -> list[Article]:
        """기사 리스트에 낭독 스크립트 생성 (in-place mutate)"""
        total = len(articles)
        success = 0
        fail = 0

        for i, article in enumerate(articles, 1):
            logger.info("낭독 스크립트 생성 중 [%d/%d]: %s", i, total, article.title[:50])
            try:
                script = self._generate_single_narration_script(article)
                article.narration_script = script
                success += 1
            except Exception as e:
                logger.error("낭독 스크립트 생성 실패 [%d/%d]: %s — %s", i, total, article.title[:50], e)
                article.narration_script = ""
                fail += 1

        logger.info("낭독 스크립트 생성 완료: 성공 %d건, 실패 %d건", success, fail)
        return articles

    def _generate_single_narration_script(self, article: Article) -> str:
        """단일 기사의 낭독 스크립트 생성 (full mode, 200-400자)"""
        summary_text = "\n".join(f"- {s}" for s in article.summary)

        user_prompt = f"""다음 경제 뉴스를 개별 기사 낭독용으로 전달하세요.
흐름과 맥락 중심으로, 라디오 청취자가 듣기 편하게 작성합니다.
숫자가 있으면 쉽게 풀어서 설명하세요.
200-400자 분량.

[{article.keyword}] {article.title}
요약:
{summary_text}"""

        response = self.client.chat.completions.create(
            model="gpt-4o-mini",
            messages=[
                {"role": "system", "content": NARRATION_SYSTEM_PROMPT},
                {"role": "user", "content": user_prompt},
            ],
            temperature=0.7,
            max_tokens=600,
        )
        return response.choices[0].message.content.strip()

    # ─── Step 5.6: 기사별 TTS 오디오 생성 → GCS 저장 ───

    def generate_narration_audio(self, articles: list[Article]) -> list[Article]:
        """낭독 스크립트가 있는 기사에 TTS 오디오 생성 → GCS 업로드 (in-place mutate)"""
        total = len(articles)
        success = 0
        skip = 0
        fail = 0

        for i, article in enumerate(articles, 1):
            if not article.narration_script:
                logger.info("TTS 스킵 [%d/%d]: 스크립트 없음 — %s", i, total, article.title[:50])
                skip += 1
                continue

            logger.info("TTS 생성 중 [%d/%d]: %s", i, total, article.title[:50])
            try:
                audio_bytes = self._generate_tts_bytes(article.narration_script)
                # GCS에 업로드
                gcs_path = f"narrations/{article.url_hash}.mp3"
                self._upload_to_gcs(gcs_path, audio_bytes)
                article.narration_audio_gcs = gcs_path
                article.audio_duration = len(article.narration_script) / 4.0
                logger.info("  → GCS 업로드 완료: %s (%.1fKB)", gcs_path, len(audio_bytes) / 1024)
                success += 1
            except Exception as e:
                logger.error("TTS 생성 실패 [%d/%d]: %s — %s", i, total, article.title[:50], e)
                article.narration_audio_gcs = ""
                article.audio_duration = 0.0
                fail += 1

        logger.info("TTS 생성 완료: 성공 %d건, 스킵 %d건, 실패 %d건", success, skip, fail)
        return articles

    # ─── Step 5.8: 오프닝 생성 ───

    def generate_opening(self, articles: list[Article]) -> dict | None:
        """오늘의 오프닝 스크립트 + TTS 오디오 생성 → GCS 저장"""
        today = datetime.now(KST).strftime("%Y년 %m월 %d일 %A")
        date_key = datetime.now(KST).strftime("%Y-%m-%d")

        if not articles:
            logger.warning("기사 없음 — 기본 오프닝 생성")
            script = (
                f"안녕하세요, DJ ROUM입니다. {today}, 좋은 아침입니다. "
                "오늘은 아직 새로운 뉴스가 도착하지 않았습니다. "
                "곧 업데이트해드리겠습니다."
            )
            try:
                audio_bytes = self._generate_tts_bytes(script)
                gcs_path = f"openings/{date_key}.mp3"
                self._upload_to_gcs(gcs_path, audio_bytes)
            except Exception as e:
                logger.error("기본 오프닝 TTS 실패: %s", e)
                return None
            return {
                "opening_script": script,
                "opening_audio_gcs": gcs_path,
                "summary_cards": [],
                "date": today,
                "date_key": date_key,
                "generated_at": datetime.now(KST),
            }

        # 오프닝 스크립트 생성
        try:
            script = self._generate_opening_script(articles, today)
            logger.info("오프닝 스크립트 생성 완료 (%d자)", len(script))
        except Exception as e:
            logger.error("오프닝 스크립트 생성 실패: %s", e)
            return None

        # 오프닝 TTS 생성 → GCS 업로드
        try:
            audio_bytes = self._generate_tts_bytes(script)
            gcs_path = f"openings/{date_key}.mp3"
            self._upload_to_gcs(gcs_path, audio_bytes)
            logger.info("오프닝 TTS 생성 완료 → GCS: %s (%.1fKB)", gcs_path, len(audio_bytes) / 1024)
        except Exception as e:
            logger.error("오프닝 TTS 생성 실패: %s", e)
            return None

        # 요약 카드 구성
        cards = []
        for art in articles[:10]:
            cards.append({
                "id": art.url_hash,
                "title": art.title,
                "keyword": art.keyword,
                "summary": art.summary,
                "url": art.url,
            })

        return {
            "opening_script": script,
            "opening_audio_gcs": gcs_path,
            "summary_cards": cards,
            "date": today,
            "date_key": date_key,
            "generated_at": datetime.now(KST),
        }

    def _generate_opening_script(self, articles: list[Article], today: str) -> str:
        """GPT로 오프닝 스크립트 생성"""
        summaries = []
        for i, art in enumerate(articles[:7], 1):
            summary_text = " ".join(art.summary[:2]) if art.summary else ""
            summaries.append(f"{i}. [{art.keyword}] {art.title}: {summary_text}")
        articles_text = "\n".join(summaries)

        user_prompt = f"""오늘 날짜: {today}

오늘의 주요 경제 뉴스:
{articles_text}

위 뉴스를 바탕으로 DJ ROUM의 아침 오프닝 브리핑을 작성하세요.
Opening Structure 순서를 따르되, 자연스러운 라디오 흐름으로 이어가세요."""

        response = self.client.chat.completions.create(
            model="gpt-4o-mini",
            messages=[
                {"role": "system", "content": OPENING_SYSTEM_PROMPT},
                {"role": "user", "content": user_prompt},
            ],
            temperature=0.7,
            max_tokens=500,
        )
        return response.choices[0].message.content.strip()

    # ─── 공통: TTS 생성 ───

    def _generate_tts_bytes(self, script: str) -> bytes:
        """OpenAI TTS-1로 음성 생성 → raw MP3 bytes 반환"""
        response = self.client.audio.speech.create(
            model="tts-1",
            voice="echo",
            input=script,
            speed=1.1,
            response_format="mp3",
        )
        return response.content

    # ─── GCS 업로드 ───

    def _upload_to_gcs(self, path: str, data: bytes) -> None:
        """GCS 버킷에 바이너리 데이터 업로드"""
        blob = self.bucket.blob(path)
        blob.upload_from_string(data, content_type="audio/mpeg")
