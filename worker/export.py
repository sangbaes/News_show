"""
Firestore에 저장된 요약 기사를 TXT 파일로 내보내기
사용법:
  python export.py              # 전체 기사 내보내기
  python export.py --limit 20   # 최근 20건
  python export.py --keyword AI  # 특정 키워드만
"""
from __future__ import annotations

import argparse
import sys
from datetime import datetime
from pathlib import Path

from google.cloud import firestore

from utils import load_config


def export_articles(
    db: firestore.Client,
    limit: int = 100,
    keyword: str | None = None,
) -> str:
    """Firestore 기사를 포맷된 텍스트로 변환"""
    query = db.collection("articles")

    if keyword:
        query = query.where("keyword", "==", keyword)

    query = query.order_by("created_at", direction=firestore.Query.DESCENDING)
    query = query.limit(limit)

    docs = list(query.stream())

    if not docs:
        return "저장된 기사가 없습니다."

    lines: list[str] = []
    lines.append("=" * 70)
    lines.append(f"  뉴스 요약 리포트 — {datetime.now().strftime('%Y-%m-%d %H:%M')}")
    lines.append(f"  총 {len(docs)}건")
    if keyword:
        lines.append(f"  필터: {keyword}")
    lines.append("=" * 70)
    lines.append("")

    for i, doc in enumerate(docs, 1):
        d = doc.to_dict()
        title = d.get("title", "")
        kw = d.get("keyword", "")
        url = d.get("url", "")
        pub = d.get("published_at")
        pub_str = pub.strftime("%Y-%m-%d %H:%M") if pub else ""
        summary = d.get("summary", [])

        lines.append(f"[{i}] [{kw}] {title}")
        if pub_str:
            lines.append(f"    발행: {pub_str}")
        lines.append(f"    URL: {url}")
        lines.append("")
        for j, s in enumerate(summary, 1):
            lines.append(f"    {j}. {s}")
        lines.append("")
        lines.append("-" * 70)
        lines.append("")

    # 추천 키워드
    rec_doc = db.collection("recommendations").document("weekly").get()
    if rec_doc.exists:
        rec = rec_doc.to_dict()
        gen_at = rec.get("generated_at")
        gen_str = gen_at.strftime("%Y-%m-%d %H:%M") if gen_at else ""
        keywords = rec.get("keywords", [])
        lines.append("")
        lines.append("=" * 70)
        lines.append(f"  주간 추천 키워드 ({gen_str})")
        lines.append("=" * 70)
        for j, k in enumerate(keywords, 1):
            lines.append(f"  {j:2d}. {k}")
        lines.append("")

    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="뉴스 요약 TXT 내보내기")
    parser.add_argument("--limit", type=int, default=100, help="최대 기사 수")
    parser.add_argument("--keyword", type=str, default=None, help="키워드 필터")
    parser.add_argument("--output", type=str, default=None, help="출력 파일 경로")
    args = parser.parse_args()

    config = load_config()
    cred = config["firestore"].get("credentials_path")
    db = firestore.Client.from_service_account_json(
        cred, project=config["firestore"]["project_id"],
    ) if cred else firestore.Client(project=config["firestore"]["project_id"])

    text = export_articles(db, limit=args.limit, keyword=args.keyword)

    # 출력 파일 결정
    if args.output:
        out_path = Path(args.output)
    else:
        out_dir = Path(__file__).parent / "output"
        out_dir.mkdir(exist_ok=True)
        out_path = out_dir / f"news_summary_{datetime.now().strftime('%Y%m%d_%H%M')}.txt"

    out_path.write_text(text, encoding="utf-8")
    print(f"✅ 내보내기 완료: {out_path}")
    print(f"   기사 수: {text.count('[') // 2}건")


if __name__ == "__main__":
    main()
