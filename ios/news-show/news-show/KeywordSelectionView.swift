// KeywordSelectionView.swift
// 풀스크린 키워드 설정 화면
// 내 키워드 + 직접 입력 + 추천 트렌드 키워드 칩 UI

import SwiftUI

struct KeywordSelectionView: View {
    @EnvironmentObject var coordinator: MorningBriefCoordinator

    /// 사용자가 현재 선택한 키워드 (로컬 편집용)
    @State private var selectedKeywords: Set<String> = []
    /// 커스텀 키워드 입력 텍스트
    @State private var customKeywordText: String = ""
    /// 추천 키워드 검색 텍스트
    @State private var searchText: String = ""
    /// 텍스트 필드 포커스 상태
    @FocusState private var isTextFieldFocused: Bool

    var body: some View {
        ZStack {
            // 다크 배경
            LinearGradient(
                colors: [Color.black, Color(red: 0.08, green: 0.08, blue: 0.15)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .onTapGesture {
                isTextFieldFocused = false
            }

            VStack(spacing: 0) {
                // 상단 헤더
                headerBar
                    .padding(.top, 16)

                // 메인 컨텐츠
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        // 안내 문구
                        VStack(alignment: .leading, spacing: 6) {
                            Text("관심 있는 키워드를 선택하세요")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(.white.opacity(0.7))

                            Text("선택한 키워드로 맞춤 뉴스가 준비됩니다")
                                .font(.system(size: 13))
                                .foregroundColor(.white.opacity(0.4))
                        }

                        // 에러 배너
                        if let error = coordinator.keywordSaveError {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 13))
                                Text(error)
                                    .font(.system(size: 13))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(Color.red.opacity(0.3))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(Color.red.opacity(0.5), lineWidth: 1)
                                    )
                            )
                        }

                        if coordinator.isKeywordsLoading {
                            HStack {
                                Spacer()
                                VStack(spacing: 12) {
                                    ProgressView()
                                        .tint(.orange)
                                    Text("키워드 불러오는 중...")
                                        .font(.system(size: 13))
                                        .foregroundColor(.white.opacity(0.4))
                                }
                                Spacer()
                            }
                            .padding(.vertical, 40)
                        } else {
                            // 직접 입력 섹션
                            customInputSection

                            // 내 키워드 섹션
                            if !selectedKeywords.isEmpty {
                                keywordSection(
                                    title: "내 키워드",
                                    icon: "star.fill",
                                    keywords: Array(selectedKeywords).sorted(),
                                    accentColor: .orange,
                                    isSelected: true
                                )
                            }

                            // 추천 키워드 검색 바
                            if !coordinator.recommendedCategories.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 13))
                                        .foregroundColor(.white.opacity(0.4))

                                    TextField("추천 키워드 검색...", text: $searchText)
                                        .font(.system(size: 14))
                                        .foregroundColor(.white)
                                        .submitLabel(.search)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(.white.opacity(0.06))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(.white.opacity(0.12), lineWidth: 1)
                                        )
                                )
                            }

                            // 카테고리별 추천 키워드 섹션
                            ForEach(filteredCategories) { category in
                                keywordSection(
                                    title: category.name,
                                    icon: iconForCategory(category.name),
                                    keywords: category.keywords,
                                    accentColor: colorForCategory(category.name),
                                    isSelected: false
                                )
                            }

                            // 키워드가 하나도 없는 경우
                            if selectedKeywords.isEmpty && coordinator.recommendedCategories.isEmpty {
                                VStack(spacing: 12) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 32))
                                        .foregroundColor(.white.opacity(0.2))
                                    Text("위 입력란에서 관심 키워드를 직접 추가해보세요")
                                        .font(.system(size: 14))
                                        .foregroundColor(.white.opacity(0.4))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 40)
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .padding(.bottom, 100) // 하단 버튼 공간 확보
                }

                // 하단 저장 버튼
                bottomSaveBar
            }
        }
        .onAppear {
            selectedKeywords = Set(coordinator.userKeywords)
        }
    }

    // MARK: - 상단 헤더

    private var headerBar: some View {
        HStack {
            // 타이틀
            VStack(alignment: .leading, spacing: 2) {
                Text("관심 키워드 설정")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)

                Text("\(selectedKeywords.count)개 선택됨 (최대 15개 권장)")
                    .font(.system(size: 12))
                    .foregroundColor(selectedKeywords.count > 15 ? .red : .orange)
            }

            Spacer()

            // 닫기 버튼
            Button {
                coordinator.showKeywordSettings = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white.opacity(0.6))
                    .padding(10)
                    .background(Circle().fill(.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    // MARK: - 직접 입력 섹션

    private var customInputSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 섹션 헤더
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.green)

                Text("직접 입력")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.6))
            }

            HStack(spacing: 8) {
                TextField("키워드 입력...", text: $customKeywordText)
                    .font(.system(size: 14))
                    .foregroundColor(.white)
                    .focused($isTextFieldFocused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(.white.opacity(0.12), lineWidth: 1)
                            )
                    )
                    .submitLabel(.done)
                    .onSubmit { addCustomKeyword() }

                Button {
                    addCustomKeyword()
                } label: {
                    Text("추가")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(isValidCustomKeyword
                                      ? Color.orange
                                      : .white.opacity(0.1))
                        )
                }
                .buttonStyle(.plain)
                .disabled(!isValidCustomKeyword)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(.white.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(.white.opacity(0.06), lineWidth: 1)
                )
        )
    }

    // MARK: - 키워드 섹션

    private func keywordSection(
        title: String,
        icon: String,
        keywords: [String],
        accentColor: Color,
        isSelected: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // 섹션 헤더
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundColor(accentColor)

                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.6))
            }

            // 칩 레이아웃
            FlowLayout(spacing: 8) {
                ForEach(keywords, id: \.self) { keyword in
                    KeywordChip(
                        text: keyword,
                        isSelected: selectedKeywords.contains(keyword),
                        accentColor: accentColor
                    ) {
                        toggleKeyword(keyword)
                    }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(.white.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(.white.opacity(0.06), lineWidth: 1)
                )
        )
    }

    // MARK: - 하단 저장 바

    private var bottomSaveBar: some View {
        VStack(spacing: 0) {
            Divider()
                .background(.white.opacity(0.1))

            Button {
                saveAndClose()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                    Text(hasChanges ? "저장하기" : "닫기")
                        .font(.system(size: 16, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(hasChanges ? Color.orange : .white.opacity(0.15))
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .background(.black.opacity(0.8))
    }

    // MARK: - Helpers

    /// 커스텀 키워드 유효성 확인
    private var isValidCustomKeyword: Bool {
        let trimmed = customKeywordText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 20 && !selectedKeywords.contains(trimmed)
    }

    /// 커스텀 키워드 추가
    private func addCustomKeyword() {
        let trimmed = customKeywordText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 20, !selectedKeywords.contains(trimmed) else { return }
        selectedKeywords.insert(trimmed)
        customKeywordText = ""
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// 카테고리별 추천 키워드 (이미 선택한 것 제외 + 검색 필터)
    private var filteredCategories: [KeywordCategoryInfo] {
        coordinator.recommendedCategories.compactMap { category in
            let filtered = category.keywords.filter { keyword in
                !selectedKeywords.contains(keyword) &&
                (searchText.isEmpty || keyword.localizedCaseInsensitiveContains(searchText))
            }
            guard !filtered.isEmpty else { return nil }
            return KeywordCategoryInfo(name: category.name, keywords: filtered)
        }
    }

    /// 카테고리별 아이콘
    private func iconForCategory(_ name: String) -> String {
        switch name {
        case "경제": return "chart.line.uptrend.xyaxis"
        case "기술": return "cpu"
        case "사회": return "person.3.fill"
        case "문화": return "theatermasks.fill"
        case "국제": return "globe"
        case "스포츠": return "sportscourt.fill"
        default: return "flame.fill"
        }
    }

    /// 카테고리별 색상
    private func colorForCategory(_ name: String) -> Color {
        switch name {
        case "경제": return .green
        case "기술": return .cyan
        case "사회": return .purple
        case "문화": return .pink
        case "국제": return .blue
        case "스포츠": return .yellow
        default: return .cyan
        }
    }

    /// 변경사항 있는지 확인
    private var hasChanges: Bool {
        selectedKeywords != Set(coordinator.userKeywords)
    }

    private func toggleKeyword(_ keyword: String) {
        if selectedKeywords.contains(keyword) {
            selectedKeywords.remove(keyword)
        } else {
            selectedKeywords.insert(keyword)
        }
    }

    private func saveAndClose() {
        if hasChanges {
            let keywords = Array(selectedKeywords).sorted()
            coordinator.saveKeywords(keywords)
        }
        coordinator.showKeywordSettings = false
    }
}

// MARK: - 키워드 칩 컴포넌트

struct KeywordChip: View {
    let text: String
    let isSelected: Bool
    let accentColor: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(text)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))

                if isSelected {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                }
            }
            .foregroundColor(isSelected ? .white : .white.opacity(0.6))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(isSelected ? accentColor.opacity(0.3) : .white.opacity(0.06))
                    .overlay(
                        Capsule()
                            .stroke(isSelected ? accentColor.opacity(0.6) : .white.opacity(0.12), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - FlowLayout (가변 줄바꿈 레이아웃)

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = layout(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = layout(proposal: proposal, subviews: subviews)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y),
                proposal: .unspecified
            )
        }
    }

    private func layout(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, positions: [CGPoint]) {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)

            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }

            positions.append(CGPoint(x: x, y: y))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        return (
            size: CGSize(width: maxWidth, height: y + rowHeight),
            positions: positions
        )
    }
}
