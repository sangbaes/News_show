// APIClient.swift
// 뉴스 브리핑 API 클라이언트

import Foundation

// MARK: - Models

struct BriefingNote: Codable, Identifiable {
    let id: String
    let category: String
    let date: String
    let createdAt: String
    let briefing: String
    let articles: [ArticleSummary]
    let articleCount: Int
    var isRead: Bool

    enum CodingKeys: String, CodingKey {
        case id, category, date, briefing, articles
        case createdAt = "created_at"
        case articleCount = "article_count"
        case isRead = "is_read"
    }
}

struct ArticleSummary: Codable, Identifiable {
    var id: String { title }
    let title: String
    let summary: String
    let link: String
    let source: String
    let pubDate: String?

    enum CodingKeys: String, CodingKey {
        case title, summary, link, source
        case pubDate = "pub_date"
    }
}

struct BriefingNoteList: Codable {
    let notes: [BriefingNote]
    let total: Int
}

struct CategoryInfo: Codable, Identifiable {
    var id: String { name }
    let name: String
    let latestDate: String?
    let unreadCount: Int

    enum CodingKeys: String, CodingKey {
        case name
        case latestDate = "latest_date"
        case unreadCount = "unread_count"
    }
}

// MARK: - API Client

class APIClient: ObservableObject {
    static let shared = APIClient()

    // ⚠️ 실제 배포 시 변경 필요
    private var baseURL = "https://YOUR_CLOUD_RUN_URL"
    private var apiKey = "YOUR_API_KEY"

    func configure(baseURL: String, apiKey: String) {
        self.baseURL = baseURL
        self.apiKey = apiKey
    }

    // MARK: - 카테고리 목록

    func fetchCategories() async throws -> [CategoryInfo] {
        let data = try await request(path: "/api/categories")
        return try JSONDecoder().decode([CategoryInfo].self, from: data)
    }

    // MARK: - 노트 목록

    func fetchNotes(
        category: String? = nil,
        limit: Int = 20,
        unreadOnly: Bool = false
    ) async throws -> [BriefingNote] {
        var params: [String: String] = ["limit": "\(limit)"]
        if let category { params["category"] = category }
        if unreadOnly { params["unread_only"] = "true" }

        let data = try await request(path: "/api/notes", params: params)
        let result = try JSONDecoder().decode(BriefingNoteList.self, from: data)
        return result.notes
    }

    // MARK: - 노트 상세

    func fetchNote(id: String) async throws -> BriefingNote {
        let data = try await request(path: "/api/notes/\(id)")
        return try JSONDecoder().decode(BriefingNote.self, from: data)
    }

    // MARK: - 읽음 처리

    func markAsRead(noteId: String) async throws {
        _ = try await request(path: "/api/notes/\(noteId)/read", method: "POST")
    }

    // MARK: - HTTP Request

    private func request(
        path: String,
        method: String = "GET",
        params: [String: String] = [:]
    ) async throws -> Data {
        var components = URLComponents(string: baseURL + path)!
        if !params.isEmpty {
            components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        }

        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              200..<300 ~= httpResponse.statusCode else {
            throw APIError.serverError
        }
        return data
    }
}

enum APIError: Error, LocalizedError {
    case serverError
    case notFound

    var errorDescription: String? {
        switch self {
        case .serverError: return "서버 오류가 발생했습니다"
        case .notFound: return "노트를 찾을 수 없습니다"
        }
    }
}
