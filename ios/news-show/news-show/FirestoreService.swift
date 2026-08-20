import Foundation
import FirebaseFirestore

/// 카테고리별 추천 키워드 정보
struct KeywordCategoryInfo: Identifiable {
    let name: String
    let keywords: [String]
    var id: String { name }
}

final class FirestoreService {
    static let shared = FirestoreService()
    private init() {}

    private let db = Firestore.firestore()

    /// 워커가 저장한 articles 컬렉션에서 읽기
    /// P1: created_at 기준 최신순 정렬
    func fetchNews(category: String? = nil, limit: Int = 50) async throws -> [BriefingNote] {
        var query: Query = db.collection("articles")
            .order(by: "created_at", descending: true)
            .limit(to: limit)

        if let category, !category.isEmpty {
            query = query.whereField("keyword", isEqualTo: category)
        }

        let snapshot = try await query.getDocuments()

        return snapshot.documents.compactMap { doc in
            decodeArticle(docId: doc.documentID, data: doc.data())
        }
    }

    func makeCategories(from notes: [BriefingNote]) -> [CategoryInfo] {
        let grouped = Dictionary(grouping: notes, by: { $0.category })
        return grouped.keys.sorted().map { cat in
            CategoryInfo(name: cat, unreadCount: grouped[cat]?.filter { !$0.isRead }.count ?? 0)
        }
    }

    // MARK: - 유저 키워드

    /// 유저의 저장된 키워드 목록 조회
    func fetchUserKeywords(userId: String) async throws -> [String] {
        let doc = try await db.collection("users").document(userId).getDocument()
        guard doc.exists, let data = doc.data() else { return [] }
        return data["keywords"] as? [String] ?? []
    }

    /// 유저 키워드 저장 (merge — 문서가 없으면 자동 생성)
    func saveUserKeywords(userId: String, keywords: [String]) async throws {
        try await db.collection("users").document(userId).setData(
            ["keywords": keywords],
            merge: true
        )
    }

    /// 유저 문서 초기 생성 (이미 있으면 무시)
    func ensureUserDocument(userId: String) async throws {
        let doc = try await db.collection("users").document(userId).getDocument()
        if !doc.exists {
            try await db.collection("users").document(userId).setData([
                "keywords": [String](),
                "created_at": FieldValue.serverTimestamp()
            ])
        }
    }

    // MARK: - 추천 키워드

    /// 워커가 저장한 주간 추천 키워드 조회 (flat 배열)
    func fetchRecommendedKeywords() async throws -> [String] {
        let doc = try await db.collection("recommendations").document("weekly").getDocument()
        guard doc.exists, let data = doc.data() else { return [] }
        return data["keywords"] as? [String] ?? []
    }

    /// 카테고리별 추천 키워드 조회 (categories 필드 우선, 없으면 flat fallback)
    func fetchRecommendedKeywordsWithCategories() async throws -> [KeywordCategoryInfo] {
        let doc = try await db.collection("recommendations").document("weekly").getDocument()
        guard doc.exists, let data = doc.data() else { return [] }

        // 카테고리 형식 파싱
        if let cats = data["categories"] as? [[String: Any]] {
            let result = cats.compactMap { cat -> KeywordCategoryInfo? in
                guard let name = cat["name"] as? String,
                      let keywords = cat["keywords"] as? [String],
                      !keywords.isEmpty else { return nil }
                return KeywordCategoryInfo(name: name, keywords: keywords)
            }
            if !result.isEmpty { return result }
        }

        // Fallback: flat 배열을 단일 카테고리로 래핑
        let flat = data["keywords"] as? [String] ?? []
        return flat.isEmpty ? [] : [KeywordCategoryInfo(name: "추천", keywords: flat)]
    }

    /// 워커 articles 문서 → BriefingNote 변환
    /// 워커 필드: title, url, keyword, published_at, summary([String]), created_at
    private func decodeArticle(docId: String, data: [String: Any]) -> BriefingNote? {
        let title = data["title"] as? String ?? "(제목 없음)"
        let keyword = data["keyword"] as? String ?? "기타"
        let url = data["url"] as? String ?? ""
        let summaryList = data["summary"] as? [String] ?? []

        // 날짜 포맷: created_at (Firestore Timestamp) → String
        let date: String
        if let ts = data["created_at"] as? Timestamp {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            date = formatter.string(from: ts.dateValue())
        } else {
            date = ""
        }

        // summary 배열을 합쳐서 briefing 텍스트 생성
        let briefing = summaryList.enumerated().map { i, s in
            "\(i + 1). \(s)"
        }.joined(separator: "\n")

        // 원문 기사 1개 (자기 자신)
        let article = ArticleSummary(
            id: docId,
            title: title,
            source: keyword,
            link: url,
            summary: summaryList
        )

        return BriefingNote(
            id: docId,
            category: keyword,
            date: date,
            briefing: briefing,
            articleCount: 1,
            isRead: ReadStatusStore.shared.isRead(docId),
            articles: [article]
        )
    }
}
