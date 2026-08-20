"""
Ollama 로컬 LLM을 이용한 뉴스 요약 모듈
- gpt-oss:20b 모델 사용
- format 옵션 미사용 (gpt-oss:20b 비호환)
- 응답에서 JSON 추출 파싱
- 재시도 로직 포함
"""
from __future__ import annotations

import json
import re

import httpx

from models import Article
from utils import setup_logger, truncate_text

logger = setup_logger("summarizer")

SUMMARIZE_PROMPT = """다음 뉴스 기사를 심층 분석하고 5개 핵심 요약 포인트를 작성하세요.

규칙:
- 한국어로 작성
- 정확히 5개의 핵심 요약 포인트
- 중립적이고 사실적인 톤
- 각 포인트는 반드시 3~4문장으로 충분히 상세하게 작성
- 각 포인트에 배경 맥락, 구체적 수치/기업명, 그리고 향후 전망이나 함의를 포함
- 독자가 원문 기사를 읽지 않아도 전체 맥락을 이해할 수 있을 정도로 충분한 정보를 담을 것
- 반드시 아래 JSON 형식으로만 응답

제목: {title}
내용: {content}

{{"summary": ["첫번째 포인트 (3~4문장)", "두번째 포인트 (3~4문장)", "세번째 포인트 (3~4문장)", "네번째 포인트 (3~4문장)", "다섯번째 포인트 (3~4문장)"]}}"""

FALLBACK_PROMPT = """다음 뉴스를 한국어 5개 핵심 포인트로 상세히 요약하세요. 각 포인트는 3~4문장으로 작성. JSON으로만 응답.

제목: {title}
내용: {content}

{{"summary": ["포인트1 (3~4문장)", "포인트2 (3~4문장)", "포인트3 (3~4문장)", "포인트4 (3~4문장)", "포인트5 (3~4문장)"]}}"""


class NewsSummarizer:
    """Ollama 기반 뉴스 요약기"""

    MAX_CONTENT_LENGTH = 2000
    # 하루 1회(새벽) 실행이라 첫 요약은 gpt-oss 콜드 로딩(12GB)이 포함됨 → 넉넉히
    TIMEOUT = 180.0

    def __init__(self, model: str, endpoint: str):
        self.model = model
        self.endpoint = endpoint
        self.client = httpx.Client(timeout=self.TIMEOUT)

    def check_health(self) -> bool:
        """Ollama 서버 상태 확인"""
        try:
            base_url = self.endpoint.rsplit("/api", 1)[0]
            resp = self.client.get(f"{base_url}/api/tags")
            return resp.status_code == 200
        except Exception:
            return False

    def summarize_articles(self, articles: list[Article]) -> list[Article]:
        """기사 리스트 일괄 요약"""
        total = len(articles)
        success = 0
        fail = 0

        for i, article in enumerate(articles, 1):
            logger.info("요약 중 [%d/%d]: %s", i, total, article.title[:50])
            summary = self._summarize_single(article)
            article.summary = summary

            if summary and not summary[0].startswith(article.title):
                success += 1
            else:
                fail += 1

        logger.info("요약 완료: 성공 %d건, 실패 %d건", success, fail)
        return articles

    def _summarize_single(self, article: Article) -> list[str]:
        """단일 기사 요약 (재시도 포함)"""
        content = truncate_text(
            f"{article.title}\n{article.description}",
            self.MAX_CONTENT_LENGTH,
        )

        # 1차 시도
        result = self._call_ollama(
            SUMMARIZE_PROMPT.format(title=article.title, content=content)
        )
        parsed = self._parse_summary_json(result)
        if parsed:
            return parsed

        logger.warning("1차 JSON 파싱 실패, 재시도: %s", article.title[:40])

        # 2차 시도 (단순화된 프롬프트)
        result = self._call_ollama(
            FALLBACK_PROMPT.format(title=article.title, content=content)
        )
        parsed = self._parse_summary_json(result)
        if parsed:
            return parsed

        # 최종 폴백: 단순 요약
        logger.warning("2차 JSON 파싱도 실패, 폴백 요약 저장: %s", article.title[:40])
        return [f"{article.title} - {article.description[:200]}"]

    def _call_ollama(self, prompt: str) -> str:
        """Ollama API 호출 (format 옵션 미사용 - gpt-oss:20b 호환)"""
        try:
            resp = self.client.post(
                self.endpoint,
                json={
                    "model": self.model,
                    "prompt": prompt,
                    "stream": False,
                    "options": {
                        "temperature": 0.3,
                        "num_predict": 2048,
                    },
                },
            )
            resp.raise_for_status()
            return resp.json().get("response", "")
        except httpx.ReadTimeout:
            logger.error("Ollama 타임아웃 (%ss)", self.TIMEOUT)
            return ""
        except httpx.HTTPError as e:
            logger.error("Ollama 요청 실패: %s", e)
            return ""

    @staticmethod
    def _parse_summary_json(raw: str) -> list[str] | None:
        """Ollama 응답에서 summary JSON 추출 및 파싱"""
        if not raw:
            return None

        # 1) 전체가 JSON인 경우
        try:
            data = json.loads(raw.strip())
            summary = data.get("summary")
            if isinstance(summary, list) and len(summary) >= 1:
                return [str(s) for s in summary[:5]]
        except (json.JSONDecodeError, KeyError, TypeError):
            pass

        # 2) 응답 내에 JSON이 포함된 경우 정규식 추출
        match = re.search(
            r'\{\s*"summary"\s*:\s*\[.*?\]\s*\}', raw, re.DOTALL
        )
        if match:
            try:
                data = json.loads(match.group())
                summary = data.get("summary")
                if isinstance(summary, list) and len(summary) >= 1:
                    return [str(s) for s in summary[:5]]
            except (json.JSONDecodeError, KeyError, TypeError):
                pass

        return None

    def close(self):
        self.client.close()

    def __enter__(self):
        return self

    def __exit__(self, *args):
        self.close()
