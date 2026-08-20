"""
DJ ROUM 재생 플레이리스트 생성 서비스
- full: 기사별 전체 낭독용 TTS 오디오 생성
- summary: 기사별 짧은 요약 TTS 오디오 생성
"""
from __future__ import annotations

from opening_service import get_openai, generate_opening_audio
from firestore_client import fetch_articles, read_audio_from_gcs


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


def _generate_narration_script(article: dict, mode: str) -> str:
    """기사 1건의 낭독 스크립트 생성 (GPT)"""
    client = get_openai()

    title = article.get("title", "")
    keyword = article.get("keyword", "")
    summary_lines = article.get("summary", [])
    summary_text = "\n".join(f"- {s}" for s in summary_lines)

    if mode == "full":
        user_prompt = f"""다음 경제 뉴스를 개별 기사 낭독용으로 전달하세요.
흐름과 맥락 중심으로, 라디오 청취자가 듣기 편하게 작성합니다.
숫자가 있으면 쉽게 풀어서 설명하세요.
200-400자 분량.

[{keyword}] {title}
요약:
{summary_text}"""
    else:  # summary
        user_prompt = f"""다음 경제 뉴스를 핵심만 간결하게 전달하세요.
2-3문장으로 맥락과 포인트를 짧게 짚어주세요.
80-150자 분량.

[{keyword}] {title}
요약:
{summary_text}"""

    response = client.chat.completions.create(
        model="gpt-4o-mini",
        messages=[
            {"role": "system", "content": NARRATION_SYSTEM_PROMPT},
            {"role": "user", "content": user_prompt},
        ],
        temperature=0.7,
        max_tokens=600 if mode == "full" else 300,
    )

    return response.choices[0].message.content.strip()


def build_playlist(mode: str, keywords: list[str] | None = None) -> dict:
    """
    재생 플레이리스트 생성
    mode: "full" | "summary"
    keywords: 사용자 선택 키워드 (없으면 전체)

    Returns: {
        mode: str,
        items: [
            {
                id: str,
                type: "narration",
                title: str,
                keyword: str,
                script: str,
                audio_base64: str,
                duration_estimate: float,
            },
            {
                type: "music_break",
                after_index: int,
            },
            ...
        ],
        total_items: int,
        estimated_minutes: float,
    }
    """
    article_limit = 10 if mode == "full" else 7
    # 최근 24시간 기사만 대상 (어제 워커가 수집한 기사)
    articles = fetch_articles(keywords=keywords, limit=article_limit, since_hours=24)

    # 키워드 매칭 기사가 없으면 → 전체 최신 기사로 fallback
    if not articles and keywords:
        print(f"[Playlist] 키워드 매칭 기사 없음 ({keywords}) → 전체 최신 기사로 fallback")
        articles = fetch_articles(limit=article_limit, since_hours=24)

    if not articles:
        # 최근 24시간 기사도 없으면 빈 플레이리스트 반환
        return {
            "mode": mode,
            "items": [],
            "total_items": 0,
            "estimated_minutes": 0.0,
        }

    items = []
    narration_count = 0

    for i, article in enumerate(articles):
        # 사전 생성된 오디오 확인 (GCS 경로 기반)
        pre_script = article.get("narration_script", "")
        gcs_path = article.get("narration_audio_gcs", "")
        pre_duration = article.get("audio_duration", 0.0)

        if pre_script and gcs_path:
            # GCS에서 오디오 읽기 → base64
            pre_audio = read_audio_from_gcs(gcs_path)
            if pre_audio:
                # 사전 생성 데이터 사용 (즉시 응답)
                script = pre_script
                audio_b64 = pre_audio
                duration_est = pre_duration if pre_duration > 0 else len(script) / 4.0
            else:
                # GCS 읽기 실패 → 실시간 fallback
                print(f"[Playlist] GCS 읽기 실패, 실시간 TTS 생성: {article.get('title', '')[:40]}")
                script = _generate_narration_script(article, mode)
                audio_b64 = generate_opening_audio(script)
                duration_est = len(script) / 4.0
        else:
            # 폴백: 실시간 생성 (사전 생성 데이터 없는 경우)
            print(f"[Playlist] 실시간 TTS 생성 (pre-gen 없음): {article.get('title', '')[:40]}")
            script = _generate_narration_script(article, mode)
            audio_b64 = generate_opening_audio(script)
            duration_est = len(script) / 4.0

        items.append({
            "id": article.get("id", ""),
            "type": "narration",
            "title": article.get("title", ""),
            "keyword": article.get("keyword", ""),
            "script": script,
            "audio_base64": audio_b64,
            "duration_estimate": round(duration_est, 1),
        })

        narration_count += 1

        # 기사 2개마다 음악 쉬는 시간 삽입
        if narration_count % 2 == 0 and i < len(articles) - 1:
            items.append({
                "id": f"music_{i}",
                "type": "music_break",
                "title": "",
                "keyword": "",
                "script": "",
                "audio_base64": "",
                "duration_estimate": 0,
                "after_index": i,
            })

    # 총 예상 시간
    total_narration_sec = sum(
        it["duration_estimate"] for it in items if it["type"] == "narration"
    )
    music_breaks = sum(1 for it in items if it["type"] == "music_break")
    # 음악 1곡 평균 3.5분
    total_minutes = (total_narration_sec / 60) + (music_breaks * 3.5)

    return {
        "mode": mode,
        "items": items,
        "total_items": len(items),
        "estimated_minutes": round(total_minutes, 1),
    }
