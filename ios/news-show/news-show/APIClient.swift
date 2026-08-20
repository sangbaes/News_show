import Foundation

final class APIClient {
    static let shared = APIClient()
    private init() {}

    // TODO: 실제 Cloud Run URL로 교체
    private var baseURL = "https://YOUR_CLOUD_RUN_URL"
    // TODO: 임시 키 방식(나중에 Apple 로그인 토큰 방식으로 교체 예정)
    private var apiKey = "YOUR_API_KEY"

    func configure(baseURL: String, apiKey: String) {
        self.baseURL = baseURL
        self.apiKey = apiKey
    }

    // MARK: - Public API

    func fetchCategories() async throws -> [CategoryInfo] {
        // 아직 서버 스펙 확정 전이면 임시로 빈 배열 반환해도 됨
        // 실제 연결을 원하면 아래 request 구현을 사용
        return try await request(path: "/categories", method: "GET", responseType: [CategoryInfo].self)
    }

    func fetchNotes(category: String? = nil) async throws -> [BriefingNote] {
        var path = "/notes"
        if let category, !category.isEmpty {
            path += "?category=\(category.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? category)"
        }
        return try await request(path: path, method: "GET", responseType: [BriefingNote].self)
    }
    // MARK: - Read status

    func markAsRead(noteId: String) async {
        // 서버 연동 전: 로컬 로그만
        print("📖 markAsRead: \(noteId)")
    }
    // MARK: - Core request

    private func request<T: Decodable>(
        path: String,
        method: String,
        responseType: T.Type
    ) async throws -> T {
        guard let url = URL(string: baseURL + path) else {
            throw URLError(.badURL)
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")

        let (data, response) = try await URLSession.shared.data(for: req)

        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200...299).contains(http.statusCode) else {
            // 서버가 에러 바디를 보내면 로그에 찍히게
            let body = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "APIClient",
                          code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) \(body)"])
        }

        return try JSONDecoder().decode(T.self, from: data)
    }
}
