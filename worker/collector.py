"""
네이버 뉴스 검색 API를 이용한 뉴스 수집 모듈
- 키워드별 뉴스 수집
- URL 해시 기반 중복 제거
- 레이트 리밋 준수
"""
from __future__ import annotations

import html
import re
import time
import urllib.parse
from datetime import datetime
from email.utils import parsedate_to_datetime

import httpx

from models import Article
from utils import setup_logger

logger = setup_logger("collector")


class NaverNewsCollector:
    """네이버 뉴스 검색 API 클라이언트"""

    BASE_URL = "https://openapi.naver.com/v1/search/news.json"
    RATE_LIMIT_DELAY = 0.3  # 초

    def __init__(self, client_id: str, client_secret: str):
        self.client = httpx.Client(
            headers={
                "X-Naver-Client-Id": client_id,
                "X-Naver-Client-Secret": client_secret,
            },
            timeout=10.0,
        )
        self._seen_hashes: set[str] = set()

    def collect_all(self, keywords: list[str], display: int = 20) -> list[Article]:
        """
        전체 키워드에 대해 뉴스 수집 후 중복 제거된 기사 리스트 반환
        """
        articles: list[Article] = []

        for keyword in keywords:
            logger.info("키워드 수집 시작: '%s'", keyword)
            fetched = self._search(keyword, display=display)
            new_count = 0

            for article in fetched:
                if article.url_hash in self._seen_hashes:
                    continue
                self._seen_hashes.add(article.url_hash)
                articles.append(article)
                new_count += 1

            logger.info(
                "키워드 '%s': %d건 수집, %d건 신규 (중복 %d건 제거)",
                keyword, len(fetched), new_count, len(fetched) - new_count,
            )
            time.sleep(self.RATE_LIMIT_DELAY)

        logger.info("전체 수집 완료: 총 %d건 (고유 기사)", len(articles))
        return articles

    def _search(self, query: str, display: int = 20) -> list[Article]:
        """네이버 뉴스 검색 API 호출"""
        params = {
            "query": query,
            "display": display,
            "sort": "date",
        }

        try:
            resp = self.client.get(self.BASE_URL, params=params)
            resp.raise_for_status()
            data = resp.json()
            items = data.get("items", [])
            return [self._parse_item(item, query) for item in items]
        except httpx.HTTPStatusError as e:
            logger.error("네이버 API HTTP 에러 (query=%s): %s", query, e.response.status_code)
            return []
        except httpx.HTTPError as e:
            logger.error("네이버 API 요청 실패 (query=%s): %s", query, e)
            return []

    def _parse_item(self, item: dict, keyword: str) -> Article:
        """API 응답 아이템을 Article로 변환"""
        url = item.get("originallink") or item.get("link", "")
        pub_date = self._parse_date(item.get("pubDate", ""))

        return Article(
            title=self._strip_html(item.get("title", "")),
            url=url,
            keyword=keyword,
            description=self._strip_html(item.get("description", "")),
            source=self._extract_source(url),
            published_at=pub_date,
        )

    @staticmethod
    def _strip_html(text: str) -> str:
        text = html.unescape(text)
        text = re.sub(r"<[^>]+>", "", text)
        return text.strip()

    @staticmethod
    def _parse_date(date_str: str) -> datetime | None:
        try:
            return parsedate_to_datetime(date_str)
        except Exception:
            return None

    @staticmethod
    def _extract_source(url: str) -> str:
        try:
            return urllib.parse.urlparse(url).netloc
        except Exception:
            return ""

    def close(self):
        self.client.close()

    def __enter__(self):
        return self

    def __exit__(self, *args):
        self.close()
