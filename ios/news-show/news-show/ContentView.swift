// ContentView.swift
// 메인 화면 - 카테고리별 브리핑 노트 목록

import SwiftUI
import Combine

struct ContentView: View {
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var coordinator: MorningBriefCoordinator
    @StateObject private var viewModel = NoteListViewModel()

    /// 오프닝 또는 뉴스 재생이 진행 중인지
    private var isOpeningActive: Bool {
        switch coordinator.phase {
        case .idle, .error:
            return false
        case .signalPlaying, .waitingForAPI, .openingPlaying,
             .openingFinished, .modeSelection, .playingPlaylist:
            return true
        }
    }

    var body: some View {
        ZStack {
            // 뉴스 리스트 (오프닝 끝난 후 표시)
            NavigationStack {
                VStack(spacing: 0) {
                    CategoryTabBar(
                        categories: viewModel.categories,
                        selected: $viewModel.selectedCategory
                    )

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
                        .onAppear {
                            viewModel.refreshReadStatus()
                        }
                    }
                }
                .navigationTitle("뉴스 브리핑")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink {
                            RadioPlayerView(articles: viewModel.notes)
                        } label: {
                            Image(systemName: "radio")
                                .foregroundColor(.accentColor)
                        }
                        .disabled(viewModel.notes.isEmpty)
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            authManager.signOut()
                        } label: {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .task {
                    await viewModel.loadAll()
                }
            }
            .opacity(isOpeningActive ? 0 : 1)

            // 오프닝 오버레이
            if isOpeningActive {
                MorningOpeningView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: isOpeningActive)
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

            // prefix(100)은 Substring이라 String으로 변환해줘야 함
            Text(String(note.briefing.prefix(100)) + "…")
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
    
    private var allNotes: [BriefingNote] = []
    private let firestore = FirestoreService.shared

    private let api = APIClient.shared

    func loadAll() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let fetched = try await firestore.fetchNews(category: selectedCategory)
            notes = fetched
            categories = firestore.makeCategories(from: fetched)
        } catch {
            print("Firestore 로드 실패: \(error)")
        }
    }
    
    func refresh() async {
        await loadAll()
    }
    
    private func applySampleData() {
        categories = [
            CategoryInfo(name: "경제", unreadCount: 1),
            CategoryInfo(name: "기술", unreadCount: 1),
        ]

        let sampleArticles: [ArticleSummary] = [
            ArticleSummary(
                id: "a1",
                title: "AI 요약 기능이 뉴스 소비 방식을 바꿀까",
                source: "샘플뉴스",
                link: "https://example.com/1",
                summary: ["핵심은 청취 중심 UX", "개인정보 최소화가 차별점", "출근 시간대에 최적화"]
            ),
            ArticleSummary(
                id: "a2",
                title: "Apple Music과 뉴스 브리핑을 결합한 새로운 포맷",
                source: "샘플데일리",
                link: "https://example.com/2",
                summary: ["뉴스 2개 후 음악 1곡", "상태 머신으로 제어", "백그라운드 재생 지원"]
            )
        ]

        allNotes = [
            BriefingNote(
                id: "n1",
                category: "기술",
                date: "2026-02-12",
                briefing: "오늘의 기술 브리핑입니다. AI 요약 품질과 개인화 추천의 균형이 핵심입니다.",
                articleCount: 2,
                isRead: false,
                articles: sampleArticles
            ),
            BriefingNote(
                id: "n2",
                category: "경제",
                date: "2026-02-12",
                briefing: "오늘의 경제 브리핑입니다. 금리, 환율, 물가 지표가 시장 심리에 영향을 주고 있습니다.",
                articleCount: 2,
                isRead: true,
                articles: sampleArticles
            )
        ]

        notes = allNotes
    }
    /// Firestore 재조회 없이 로컬 읽음 상태만 갱신
    func refreshReadStatus() {
        let store = ReadStatusStore.shared
        notes = notes.map { note in
            BriefingNote(
                id: note.id,
                category: note.category,
                date: note.date,
                briefing: note.briefing,
                articleCount: note.articleCount,
                isRead: store.isRead(note.id),
                articles: note.articles
            )
        }
        categories = FirestoreService.shared.makeCategories(from: notes)
    }

    func loadNotes() async {
        do {
            let fetched = try await firestore.fetchNews(category: selectedCategory)
            notes = fetched
            categories = firestore.makeCategories(from: fetched)
        } catch {
            print("Firestore 노트 로드 실패: \(error)")
        }
    }
}
