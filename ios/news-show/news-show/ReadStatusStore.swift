import Foundation

/// 읽음 상태를 UserDefaults에 로컬 저장
final class ReadStatusStore {
    static let shared = ReadStatusStore()
    private init() {}

    private let key = "read_article_ids"

    private var readIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: key) }
    }

    func isRead(_ articleId: String) -> Bool {
        readIDs.contains(articleId)
    }

    func markAsRead(_ articleId: String) {
        var ids = readIDs
        ids.insert(articleId)
        readIDs = ids
    }
}
