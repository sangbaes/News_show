// ContentView.swift
// 메인 화면 - 카테고리별 브리핑 노트 목록


struct ContentView: View {
    @StateObject private var viewModel = NoteListViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 카테고리 필터 탭
                CategoryTabBar(
                    categories: viewModel.categories,
                    selected: $viewModel.selectedCategory
                )

                // 노트 목록
                if viewModel.isLoading {
                    Spacer()
                    ProgressView("뉴스 불러오는 중...")
                    Spacer()
                } else if viewModel.notes.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "newspaper")
                            .font(.system(size: 48))
                            .foregroundStyle(.secondary)
                        Text("아직 브리핑이 없습니다")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                } else {
                    List(viewModel.notes) { note in
                        NavigationLink(destination: NoteDetailView(note: note)) {
                            NoteRowView(note: note)
                        }
                    }
                    .listStyle(.plain)
                    .refreshable {
                        await viewModel.refresh()
                    }
                }
            }
            .navigationTitle("📰 뉴스 브리핑")
            .task {
                await viewModel.loadAll()
            }
        }
    }
}

// MARK: - 카테고리 탭 바

struct CategoryTabBar: View {
    let categories: [CategoryInfo]
    @Binding var selected: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // 전체 탭
                CategoryChip(
                    name: "전체",
                    unreadCount: categories.reduce(0) { $0 + $1.unreadCount },
                    isSelected: selected == nil
                ) {
                    selected = nil
                }

                ForEach(categories) { cat in
                    CategoryChip(
                        name: cat.name,
                        unreadCount: cat.unreadCount,
                        isSelected: selected == cat.name
                    ) {
                        selected = cat.name
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(.systemGroupedBackground))
    }
}

struct CategoryChip: View {
    let name: String
    let unreadCount: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(name)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                if unreadCount > 0 {
                    Text("\(unreadCount)")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.red)
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(isSelected ? Color.accentColor : Color(.systemBackground))
            .foregroundStyle(isSelected ? .white : .primary)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.clear : Color(.separator), lineWidth: 0.5)
            )
        }
    }
}

// MARK: - 노트 행

struct NoteRowView: View {
    let note: BriefingNote

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(note.category)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.15))
                    .clipShape(Capsule())

                Spacer()

                Text(note.date)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if !note.isRead {
                    Circle()
                        .fill(.blue)
                        .frame(width: 8, height: 8)
                }
            }

            Text(note.briefing.prefix(100) + "...")
                .font(.subheadline)
                .lineLimit(2)
                .foregroundStyle(.secondary)

            Text("\(note.articleCount)개 기사")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - ViewModel

@MainActor
class NoteListViewModel: ObservableObject {
    @Published var categories: [CategoryInfo] = []
    @Published var notes: [BriefingNote] = []
    @Published var selectedCategory: String? = nil {
        didSet { Task { await loadNotes() } }
    }
    @Published var isLoading = false

    private let api = APIClient.shared

    func loadAll() async {
        isLoading = true
        async let cats = api.fetchCategories()
        async let noteList = api.fetchNotes()
        do {
            categories = try await cats
            notes = try await noteList
        } catch {
            print("로드 실패: \(error)")
        }
        isLoading = false
    }

    func loadNotes() async {
        do {
            notes = try await api.fetchNotes(category: selectedCategory)
        } catch {
            print("노트 로드 실패: \(error)")
        }
    }

    func refresh() async {
        await loadAll()
    }
}
