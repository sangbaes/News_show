"""
DJ ROUM 오프닝 브리핑 생성 서비스
- Firestore에서 최신 기사 요약 가져오기
- OpenAI GPT로 오프닝 스크립트 생성
- OpenAI TTS로 오디오 생성 → base64 반환
"""
from __future__ import annotations

import base64
import json
import os
from datetime import datetime, timezone, timedelta

from openai import OpenAI

from firestore_client import fetch_articles, fetch_today_opening

# ── OpenAI 클라이언트 ──

_client: OpenAI | None = None


def _load_api_key() -> str:
    """환경변수 우선, 없으면 secrets/open_api_key.json 파일에서 로드"""
    key = os.environ.get("OPENAI_API_KEY", "")
    if key:
        return key

    # secrets 폴더에서 읽기 (로컬 개발용)
    secrets_path = os.path.join(os.path.dirname(__file__), "..", "secrets", "open_api_key.json")
    try:
        with open(secrets_path, "r") as f:
            content = f.read().strip()
            # 'open api key= "sk-..."' 형식 파싱
            if '="' in content or '= "' in content:
                key = content.split('"')[1]
            else:
                key = content
            return key
    except FileNotFoundError:
        print("[Opening] secrets/open_api_key.json 파일 없음")
        return ""


def get_openai() -> OpenAI:
    global _client
    if _client is None:
        api_key = _load_api_key()
        _client = OpenAI(api_key=api_key)
    return _client


# ── 한국 시간 ──

KST = timezone(timedelta(hours=9))


def _today_str() -> str:
    return datetime.now(KST).strftime("%Y년 %m월 %d일 %A")


# ── 오프닝 스크립트 생성 ──

SYSTEM_PROMPT = """You are DJ ROUM, a male professional economic radio anchor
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


def generate_opening_script(articles: list[dict], today: str) -> str:
    """GPT로 오프닝 스크립트 생성"""
    client = get_openai()

    # 기사 요약 텍스트 구성
    summaries = []
    for i, art in enumerate(articles[:7], 1):
        title = art.get("title", "")
        keyword = art.get("keyword", "")
        summary_lines = art.get("summary", [])
        summary_text = " ".join(summary_lines[:2]) if summary_lines else ""
        summaries.append(f"{i}. [{keyword}] {title}: {summary_text}")

    articles_text = "\n".join(summaries)

    user_prompt = f"""오늘 날짜: {today}

오늘의 주요 경제 뉴스:
{articles_text}

위 뉴스를 바탕으로 DJ ROUM의 아침 오프닝 브리핑을 작성하세요.
Opening Structure 순서를 따르되, 자연스러운 라디오 흐름으로 이어가세요."""

    response = client.chat.completions.create(
        model="gpt-4o-mini",
        messages=[
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": user_prompt},
        ],
        temperature=0.7,
        max_tokens=500,
    )

    return response.choices[0].message.content.strip()


# ── TTS 오디오 생성 ──


def generate_opening_audio(script: str) -> str:
    """OpenAI TTS로 음성 생성 → base64 인코딩된 mp3 반환"""
    client = get_openai()

    response = client.audio.speech.create(
        model="tts-1",
        voice="echo",        # 남성, 활기차고 명료한 목소리
        input=script,
        speed=1.1,           # 약간 빠르게
        response_format="mp3",
    )

    audio_bytes = response.content
    return base64.b64encode(audio_bytes).decode("utf-8")


# ── 요약 카드 생성 ──


def build_summary_cards(articles: list[dict]) -> list[dict]:
    """기사 목록에서 요약 카드 구성"""
    cards = []
    for art in articles[:10]:
        cards.append({
            "id": art.get("id", ""),
            "title": art.get("title", ""),
            "keyword": art.get("keyword", ""),
            "summary": art.get("summary", []),
            "url": art.get("url", ""),
        })
    return cards


# ── 메인 엔트리 ──


def create_morning_opening() -> dict:
    """
    모닝 오프닝 전체 생성 파이프라인
    1순위: Firestore에서 사전 생성된 오프닝 조회
    2순위: 실시간 생성 (폴백)
    Returns: {
        opening_script: str,
        opening_audio_base64: str,
        summary_cards: [...],
        date: str,
    }
    """
    # 1순위: 사전 생성된 오프닝 확인
    pre_opening = fetch_today_opening()
    if pre_opening and pre_opening.get("opening_audio_base64"):
        print("[Opening] 사전 생성된 오프닝 사용")
        return pre_opening

    # 2순위: 실시간 생성 (폴백)
    print("[Opening] 사전 생성된 오프닝 없음 — 실시간 생성")
    today = _today_str()

    # 최신 기사 가져오기
    articles = fetch_articles(limit=10, since_hours=24)

    if not articles:
        # 기사 없으면 기본 멘트
        script = f"안녕하세요, DJ ROUM입니다. {today}, 좋은 아침입니다. 오늘은 아직 새로운 뉴스가 도착하지 않았습니다. 곧 업데이트해드리겠습니다."
        audio_b64 = generate_opening_audio(script)
        return {
            "opening_script": script,
            "opening_audio_base64": audio_b64,
            "summary_cards": [],
            "date": today,
        }

    # 2. 오프닝 스크립트 생성
    script = generate_opening_script(articles, today)

    # 3. TTS 오디오 생성
    audio_b64 = generate_opening_audio(script)

    # 4. 요약 카드 구성
    cards = build_summary_cards(articles)

    return {
        "opening_script": script,
        "opening_audio_base64": audio_b64,
        "summary_cards": cards,
        "date": today,
    }
