import Foundation

struct CategoryInfo: Identifiable, Codable, Hashable {
    var id: String { name }
    let name: String
    let unreadCount: Int
}

struct BriefingNote: Identifiable, Codable, Hashable {
    let id: String

    let category: String
    let date: String
    let briefing: String
    let articleCount: Int
    let isRead: Bool

    // 원문 기사 목록 (없으면 빈 배열)
    let articles: [ArticleSummary]

    enum CodingKeys: String, CodingKey {
        case id, category, date, briefing, articleCount, isRead, articles
    }

    init(
        id: String,
        category: String,
        date: String,
        briefing: String,
        articleCount: Int,
        isRead: Bool,
        articles: [ArticleSummary] = []
    ) {
        self.id = id
        self.category = category
        self.date = date
        self.briefing = briefing
        self.articleCount = articleCount
        self.isRead = isRead
        self.articles = articles
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        category = try c.decode(String.self, forKey: .category)
        date = try c.decode(String.self, forKey: .date)
        briefing = try c.decode(String.self, forKey: .briefing)
        articleCount = try c.decode(Int.self, forKey: .articleCount)
        isRead = try c.decode(Bool.self, forKey: .isRead)
        articles = try c.decodeIfPresent([ArticleSummary].self, forKey: .articles) ?? []
    }
}
struct ArticleSummary: Identifiable, Codable, Hashable {
    let id: String

    let title: String
    let source: String      // ✅ 이 줄이 핵심
    let link: String
    let summary: [String]
}

// MARK: - DJ ROUM 모닝 오프닝

struct MorningOpeningResponse: Codable {
    let openingScript: String
    let openingAudioBase64: String
    let summaryCards: [SummaryCard]
    let date: String

    enum CodingKeys: String, CodingKey {
        case openingScript = "opening_script"
        case openingAudioBase64 = "opening_audio_base64"
        case summaryCards = "summary_cards"
        case date
    }
}

struct SummaryCard: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let keyword: String
    let summary: [String]
    let url: String
}

// MARK: - DJ ROUM 재생 플레이리스트

struct PlaylistItem: Identifiable, Codable, Hashable {
    let id: String
    let type: String              // "narration" | "music_break"
    let title: String
    let keyword: String
    let script: String
    let audioBase64: String
    let durationEstimate: Double
    let afterIndex: Int?

    enum CodingKeys: String, CodingKey {
        case id, type, title, keyword, script
        case audioBase64 = "audio_base64"
        case durationEstimate = "duration_estimate"
        case afterIndex = "after_index"
    }
}

struct PlaylistResponse: Codable {
    let mode: String              // "full" | "summary"
    let items: [PlaylistItem]
    let totalItems: Int
    let estimatedMinutes: Double

    enum CodingKeys: String, CodingKey {
        case mode, items
        case totalItems = "total_items"
        case estimatedMinutes = "estimated_minutes"
    }
}
