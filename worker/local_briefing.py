"""
로컬 아침 브리핑 생성 모듈 (OpenAI 불필요)
──────────────────────────────────────────
- Ollama gpt-oss:20b로 하루치 기사 → 하나의 자연스러운 아침 브리핑 스크립트 생성
- macOS `say` (Yuna Premium)로 음성 파일(.aiff) 사전 렌더링
- 결과물을 briefing/ 에 저장 + latest.* 로 심볼릭 갱신
  → 재생 트리거(AI_chatbot 카메라)는 play_briefing.sh 를 호출하기만 하면 됨
"""
from __future__ import annotations

import re
import shutil
import subprocess
from datetime import datetime, timedelta, timezone
from pathlib import Path

import httpx

from models import Article
from utils import setup_logger

logger = setup_logger("local_briefing")

KST = timezone(timedelta(hours=9))

# ── DJ ROUM 브리핑 페르소나 (spoken Korean, TTS 전용 · 마크다운 금지) ──
BRIEFING_SYSTEM_PROMPT = """당신은 'DJ 로움', 한국의 아침 경제·시사 라디오 앵커입니다.

말투:
- 활기차고 명료하되 전문적인 남성 앵커 톤.
- 아침을 여는 라디오 진행자처럼 청취자에게 하루를 시작할 에너지를 줍니다.
- 문장은 짧고 리듬감 있게. 한 문장 10~15단어.
- 자연스러운 구어체 한국어. 듣기 편하게.

규칙:
- 투자 권유·가격 예측 금지. 필요하면 '관전 포인트'로 제시.
- 헤드라인 나열이 아니라 흐름과 맥락 중심.
- 숫자는 쉽게 풀어서.
- 마크다운·이모지·불릿·별표·해시태그·메타설명 절대 금지. 오직 낭독할 문장만.
- 전부 한국어로."""


class LocalBriefingGenerator:
    """Ollama 스크립트 + macOS say(유나) 로컬 렌더링 브리핑 생성기"""

    TIMEOUT = 180.0

    def __init__(
        self,
        ollama_endpoint: str,
        ollama_model: str,
        output_dir: str,
        voice: str = "Yuna (Premium)",
        rate: int = 195,
        top_n: int = 8,
    ):
        self.endpoint = ollama_endpoint
        self.model = ollama_model
        self.output_dir = Path(output_dir)
        self.output_dir.mkdir(parents=True, exist_ok=True)
        self.voice = voice
        self.rate = rate
        self.top_n = top_n
        self.client = httpx.Client(timeout=self.TIMEOUT)

    # ─── 공개 진입점 ───

    def build(self, articles: list[Article]) -> dict | None:
        """기사 리스트 → 브리핑 스크립트 생성 + 음성 렌더링. 결과 dict 반환."""
        today_label = datetime.now(KST).strftime("%Y년 %m월 %d일 %A")
        date_key = datetime.now(KST).strftime("%Y%m%d")

        summarized = [a for a in articles if a.summary]
        if not summarized:
            logger.warning("요약된 기사 없음 — 기본 안내 브리핑 생성")
            script = (
                f"안녕하세요, DJ 로움입니다. {today_label}, 좋은 아침입니다. "
                "오늘은 아직 새로 전해드릴 뉴스가 준비되지 않았습니다. "
                "잠시 후 다시 업데이트해 드리겠습니다. 오늘도 좋은 하루 보내세요."
            )
        else:
            picked = summarized[: self.top_n]
            logger.info("브리핑 스크립트 생성 시작 (기사 %d건)", len(picked))
            script = self._generate_script(picked, today_label)
            if not script:
                logger.error("브리핑 스크립트 생성 실패")
                return None
            logger.info("브리핑 스크립트 생성 완료 (%d자)", len(script))

        # 스크립트 저장
        txt_path = self.output_dir / f"briefing_{date_key}.txt"
        txt_path.write_text(script, encoding="utf-8")
        shutil.copyfile(txt_path, self.output_dir / "latest.txt")

        # 음성 렌더링
        aiff_path = self.output_dir / f"briefing_{date_key}.aiff"
        if not self._render_audio(txt_path, aiff_path):
            logger.error("음성 렌더링 실패")
            return {"script": script, "script_path": str(txt_path), "audio_path": ""}

        shutil.copyfile(aiff_path, self.output_dir / "latest.aiff")
        logger.info("브리핑 음성 렌더링 완료: %s", aiff_path.name)

        return {
            "script": script,
            "script_path": str(txt_path),
            "audio_path": str(aiff_path),
            "date_key": date_key,
        }

    # ─── Ollama 스크립트 생성 ───

    def _generate_script(self, articles: list[Article], today_label: str) -> str:
        blocks = []
        for i, art in enumerate(articles, 1):
            summary_text = " ".join(art.summary[:2]) if art.summary else ""
            blocks.append(f"{i}. [{art.keyword}] {art.title}\n   {summary_text}")
        articles_text = "\n".join(blocks)

        user_prompt = f"""오늘 날짜: {today_label}

오늘의 주요 뉴스({len(articles)}건):
{articles_text}

위 뉴스로 아침 라디오 브리핑 원고를 작성하세요.
구성: (1) 인사 + 오늘 한 줄 요약, (2) 주요 뉴스를 자연스럽게 이어서 소개,
(3) 짧은 '오늘의 관전 포인트', (4) 마무리 인사.
전체 700~1000자, 낭독할 문장만 출력하세요."""

        raw = self._call_ollama(user_prompt)
        return self._clean(raw)

    def _call_ollama(self, user_prompt: str) -> str:
        try:
            resp = self.client.post(
                self.endpoint,
                json={
                    "model": self.model,
                    "system": BRIEFING_SYSTEM_PROMPT,
                    "prompt": user_prompt,
                    "stream": False,
                    "think": False,  # qwen3 추론 모드 off — 곧바로 낭독 원고만 생성
                    "options": {
                        "temperature": 0.7,
                        "num_predict": 4096,
                    },
                },
            )
            resp.raise_for_status()
            data = resp.json()
            if data.get("done_reason") == "length":
                logger.warning("Ollama 응답이 토큰 한도에서 잘렸습니다 (num_predict 부족 가능)")
            return data.get("response", "")
        except httpx.HTTPError as e:
            logger.error("Ollama 호출 실패: %s", e)
            return ""

    @staticmethod
    def _clean(raw: str) -> str:
        """gpt-oss 사고블록/마크다운 제거 → 순수 낭독 텍스트"""
        if not raw:
            return ""
        text = raw
        # <think>...</think> 등 사고 블록 제거
        text = re.sub(r"<think>.*?</think>", "", text, flags=re.DOTALL | re.IGNORECASE)
        text = re.sub(r"</?think>", "", text, flags=re.IGNORECASE)
        # 마크다운 기호 제거
        text = re.sub(r"[*#`>_]+", "", text)
        # 불릿/번호 머리표 제거
        text = re.sub(r"^\s*[-•]\s*", "", text, flags=re.MULTILINE)
        # 과도한 공백 정리
        text = re.sub(r"\n{3,}", "\n\n", text).strip()
        return text

    # ─── macOS say 렌더링 ───

    def _render_audio(self, txt_path: Path, out_path: Path) -> bool:
        try:
            subprocess.run(
                [
                    "say",
                    "-v", self.voice,
                    "-r", str(self.rate),
                    "-f", str(txt_path),
                    "-o", str(out_path),
                ],
                check=True,
                capture_output=True,
                timeout=300,
            )
            return out_path.exists()
        except FileNotFoundError:
            logger.error("`say` 명령을 찾을 수 없습니다 (macOS 전용)")
        except subprocess.CalledProcessError as e:
            logger.error("say 렌더링 오류: %s", e.stderr.decode(errors="ignore"))
        except subprocess.TimeoutExpired:
            logger.error("say 렌더링 타임아웃")
        return False

    def close(self):
        self.client.close()
