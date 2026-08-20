"""
키워드 추천 모듈
- 1순위: OpenAI API (gpt-4o-mini)
- 2순위: Ollama 로컬 LLM (gpt-oss:20b) — OpenAI 키 미설정 또는 실패 시 자동 폴백
- 카테고리별 추천 지원 (경제, 기술, 사회, 문화, 국제, 스포츠)
"""
from __future__ import annotations

import json
import re
from datetime import datetime

import httpx

from models import KeywordCategory, WeeklyRecommendation
from utils import setup_logger

logger = setup_logger("recommender")

RECOMMENDATION_PROMPT = """당신은 한국 뉴스 트렌드 분석 전문가입니다.

현재 사용자들이 구독 중인 키워드:
{user_keywords}

최근 수집된 뉴스 기사 주제:
{article_topics}

위 정보를 바탕으로, 사용자들이 관심을 가질 만한 새로운 뉴스 키워드를 카테고리별로 추천해주세요.

규칙:
- 기존 키워드와 중복되지 않는 새로운 키워드
- 한국어로 작성
- 현재 트렌드와 시의성을 반영
- 카테고리: 경제, 기술, 사회, 문화, 국제, 스포츠
- 각 카테고리 3~4개씩, 총 20개 내외
- 너무 광범위하지 않고 구체적인 키워드

반드시 아래 JSON 형식으로만 응답하세요:
{{"categories": [{{"name": "경제", "keywords": ["키워드1", "키워드2", "키워드3"]}}, {{"name": "기술", "keywords": ["키워드4", "키워드5", "키워드6"]}}, {{"name": "사회", "keywords": ["키워드7", "키워드8", "키워드9"]}}, {{"name": "문화", "keywords": ["키워드10", "키워드11", "키워드12"]}}, {{"name": "국제", "keywords": ["키워드13", "키워드14", "키워드15"]}}, {{"name": "스포츠", "keywords": ["키워드16", "키워드17", "키워드18"]}}]}}"""


class KeywordRecommender:
    """키워드 추천기 (OpenAI → Ollama 폴백)"""

    def __init__(
        self,
        openai_api_key: str = "",
        ollama_endpoint: str = "http://localhost:11434/api/generate",
        ollama_model: str = "gpt-oss:20b",
    ):
        self.openai_api_key = openai_api_key
        self.ollama_endpoint = ollama_endpoint
        self.ollama_model = ollama_model

    def generate_weekly(
        self,
        user_keywords: list[str],
        article_titles: list[str],
    ) -> WeeklyRecommendation:
        """주간 추천 키워드 생성"""
        logger.info("주간 추천 키워드 생성 시작")

        keywords_text = ", ".join(user_keywords) if user_keywords else "없음"
        topics_text = "\n".join(
            f"- {t}" for t in article_titles[:50]
        ) if article_titles else "없음"

        prompt = RECOMMENDATION_PROMPT.format(
            user_keywords=keywords_text,
            article_topics=topics_text,
        )

        # 1순위: OpenAI
        if self.openai_api_key:
            result = self._try_openai(prompt)
            if result:
                return result
            logger.warning("OpenAI 실패, Ollama 폴백으로 전환")

        # 2순위: Ollama 로컬
        result = self._try_ollama(prompt)
        if result:
            return result

        logger.error("추천 키워드 생성 실패 (OpenAI + Ollama 모두 실패)")
        return WeeklyRecommendation(generated_at=datetime.now(), keywords=[])

    # ─── OpenAI ───

    def _try_openai(self, prompt: str) -> WeeklyRecommendation | None:
        """OpenAI API로 키워드 추천"""
        try:
            from openai import OpenAI

            client = OpenAI(api_key=self.openai_api_key)
            response = client.chat.completions.create(
                model="gpt-4o-mini",
                messages=[
                    {"role": "system", "content": "JSON으로만 응답하세요."},
                    {"role": "user", "content": prompt},
                ],
                response_format={"type": "json_object"},
                temperature=0.7,
                max_tokens=1024,
            )
            raw = response.choices[0].message.content
            result = self._parse_response(raw)
            if result:
                total = sum(len(c.keywords) for c in result.categories) if result.categories else len(result.keywords)
                logger.info("OpenAI 추천 키워드 %d개 생성 완료", total)
                return result
        except Exception as e:
            logger.error("OpenAI API 호출 실패: %s", e)
        return None

    # ─── Ollama ───

    def _try_ollama(self, prompt: str) -> WeeklyRecommendation | None:
        """Ollama 로컬 LLM으로 키워드 추천"""
        logger.info("Ollama (%s)로 추천 키워드 생성 중...", self.ollama_model)
        try:
            client = httpx.Client(timeout=120.0)
            resp = client.post(
                self.ollama_endpoint,
                json={
                    "model": self.ollama_model,
                    "prompt": prompt,
                    "stream": False,
                    "options": {
                        "temperature": 0.7,
                        "num_predict": 1024,
                    },
                },
            )
            resp.raise_for_status()
            raw = resp.json().get("response", "")
            client.close()

            result = self._parse_response(raw)
            if result:
                total = sum(len(c.keywords) for c in result.categories) if result.categories else len(result.keywords)
                logger.info("Ollama 추천 키워드 %d개 생성 완료", total)
                return result
        except Exception as e:
            logger.error("Ollama 추천 키워드 생성 실패: %s", e)
        return None

    # ─── 파싱 ───

    @staticmethod
    def _parse_response(raw: str) -> WeeklyRecommendation | None:
        """응답에서 카테고리 또는 키워드 배열 추출"""
        if not raw:
            return None

        now = datetime.now()

        # 1) 카테고리 형식 파싱 시도
        categories = KeywordRecommender._parse_categorized(raw)
        if categories:
            flat_keywords = []
            for cat in categories:
                flat_keywords.extend(cat.keywords)
            return WeeklyRecommendation(
                generated_at=now,
                keywords=flat_keywords,
                categories=categories,
            )

        # 2) 기존 flat 형식 fallback
        keywords = KeywordRecommender._parse_keywords(raw)
        if keywords:
            return WeeklyRecommendation(generated_at=now, keywords=keywords)

        return None

    @staticmethod
    def _parse_categorized(raw: str) -> list[KeywordCategory]:
        """카테고리별 키워드 파싱"""
        data = None

        # JSON 전체 파싱
        try:
            data = json.loads(raw.strip())
        except (json.JSONDecodeError, TypeError):
            # 정규식으로 JSON 블록 추출
            match = re.search(r'\{.*"categories"\s*:\s*\[.*\].*\}', raw, re.DOTALL)
            if match:
                try:
                    data = json.loads(match.group())
                except (json.JSONDecodeError, TypeError):
                    pass

        if not data or "categories" not in data:
            return []

        cats_raw = data["categories"]
        if not isinstance(cats_raw, list):
            return []

        categories = []
        for cat in cats_raw:
            if not isinstance(cat, dict):
                continue
            name = cat.get("name", "")
            kws = cat.get("keywords", [])
            if name and isinstance(kws, list) and kws:
                categories.append(KeywordCategory(
                    name=str(name),
                    keywords=[str(k) for k in kws],
                ))

        return categories if categories else []

    @staticmethod
    def _parse_keywords(raw: str) -> list[str]:
        """응답에서 keywords 배열 추출 (flat 형식)"""
        if not raw:
            return []

        # 1) 전체 JSON
        try:
            data = json.loads(raw.strip())
            kw = data.get("keywords", [])
            if isinstance(kw, list) and len(kw) >= 1:
                return [str(k) for k in kw[:20]]
        except (json.JSONDecodeError, KeyError, TypeError):
            pass

        # 2) 정규식 추출
        match = re.search(
            r'\{\s*"keywords"\s*:\s*\[.*?\]\s*\}', raw, re.DOTALL
        )
        if match:
            try:
                data = json.loads(match.group())
                kw = data.get("keywords", [])
                if isinstance(kw, list) and len(kw) >= 1:
                    return [str(k) for k in kw[:20]]
            except (json.JSONDecodeError, KeyError, TypeError):
                pass

        return []
