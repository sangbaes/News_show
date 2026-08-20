// MorningOpeningView.swift
// DJ ROUM 모닝 오프닝 화면 — 라디오 프로그램 스타일
// 시그널 → 오프닝 오디오 재생 중 스크립트 문장별 하이라이트

import SwiftUI

struct MorningOpeningView: View {
    @EnvironmentObject var coordinator: MorningBriefCoordinator

    /// 스크립트를 문장 단위로 분리
    private var sentences: [String] {
        guard let script = coordinator.morningData?.openingScript else { return [] }
        return script.splitIntoSentences()
    }

    /// 현재 하이라이트 중인 문장 인덱스
    private var currentSentenceIndex: Int {
        guard !sentences.isEmpty else { return 0 }
        let progress = coordinator.openingAudio.progress
        let index = Int(progress * Double(sentences.count))
        return min(index, sentences.count - 1)
    }

    var body: some View {
        ZStack {
            // 배경 그라데이션
            LinearGradient(
                colors: [Color.black, Color(red: 0.08, green: 0.08, blue: 0.15)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // 상단 DJ ROUM 헤더
                headerSection
                    .padding(.top, 20)

                Spacer(minLength: 16)

                // 메인 컨텐츠: phase에 따라 분기
                switch coordinator.phase {
                case .idle:
                    EmptyView()

                case .signalPlaying:
                    signalPlayingView

                case .waitingForAPI:
                    waitingView

                case .openingPlaying:
                    scriptView

                case .openingFinished:
                    scriptView  // 스크립트 전체 표시 유지 (잠시 후 재생 시작)

                case .modeSelection:
                    modeSelectionView  // 레거시 — 현재 도달하지 않음

                case .playingPlaylist:
                    playlistPlayingView

                case .error(let msg):
                    errorView(msg)
                }

                Spacer(minLength: 16)

                // 하단 진행 바 + 날짜
                bottomSection
                    .padding(.bottom, 30)
            }
            .padding(.horizontal, 24)
        }
    }

    // MARK: - 헤더

    private var headerSection: some View {
        VStack(spacing: 8) {
            // 이퀄라이저 아이콘
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.orange)
                        .frame(width: 4, height: barHeight(for: i))
                        .animation(
                            coordinator.phase == .openingPlaying || coordinator.phase == .signalPlaying
                            ? .easeInOut(duration: 0.4).repeatForever(autoreverses: true).delay(Double(i) * 0.1)
                            : .default,
                            value: coordinator.phase
                        )
                }
            }
            .frame(height: 24)

            Text("DJ ROUM")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundColor(.white)

            Text("MORNING ECONOMIC BRIEFING")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(.orange.opacity(0.8))
                .tracking(2)

            // ON AIR 인디케이터
            if coordinator.phase == .openingPlaying || coordinator.phase == .signalPlaying {
                HStack(spacing: 6) {
                    Circle()
                        .fill(.red)
                        .frame(width: 8, height: 8)
                        .shadow(color: .red, radius: 4)

                    Text("ON AIR")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.red)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Capsule().stroke(.red.opacity(0.5), lineWidth: 1))
                .transition(.opacity)
            }
        }
    }

    // MARK: - 시그널 재생 중

    private var signalPlayingView: some View {
        VStack(spacing: 20) {
            // 음파 애니메이션 대체 — 심플한 펄스
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .stroke(Color.orange.opacity(0.3 - Double(i) * 0.1), lineWidth: 1.5)
                        .frame(width: 80 + CGFloat(i) * 40)
                        .scaleEffect(coordinator.phase == .signalPlaying ? 1.2 : 0.8)
                        .animation(
                            .easeInOut(duration: 1.5).repeatForever(autoreverses: true).delay(Double(i) * 0.3),
                            value: coordinator.phase
                        )
                }

                Image(systemName: "radio")
                    .font(.system(size: 32))
                    .foregroundColor(.orange)
            }
            .frame(height: 200)

            if coordinator.isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(.orange)
                    Text("브리핑 준비 중...")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.6))
                }
            }
        }
    }

    // MARK: - API 대기 중

    private var waitingView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .tint(.orange)
                .scaleEffect(1.2)

            Text("DJ ROUM이 뉴스를 정리하고 있습니다...")
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.7))
        }
    }

    // MARK: - 스크립트 뷰 (문장별 하이라이트)

    private var scriptView: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(sentences.enumerated()), id: \.offset) { index, sentence in
                        SentenceRow(
                            text: sentence,
                            state: sentenceState(for: index)
                        )
                        .id(index)
                    }
                }
                .padding(.vertical, 8)
            }
            .onChange(of: currentSentenceIndex) { _, newIndex in
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(newIndex, anchor: .center)
                }
            }
        }
    }

    // MARK: - 모드 선택 뷰

    private var modeSelectionView: some View {
        VStack(spacing: 24) {
            // 안내 문구 + 기어 아이콘
            HStack(alignment: .top) {
                Spacer()

                VStack(spacing: 6) {
                    Text("어떤 모드로 들으시겠어요?")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.white)

                    Text("DJ ROUM이 준비한 오늘의 경제 뉴스")
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.5))
                }

                Spacer()

                // 기어 아이콘 — 키워드 설정
                Button {
                    coordinator.showKeywordSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 18))
                        .foregroundColor(.white.opacity(0.5))
                        .padding(8)
                        .background(Circle().fill(.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }

            // 현재 키워드 미리보기
            if !coordinator.userKeywords.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Image(systemName: "tag.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.orange.opacity(0.6))

                        ForEach(coordinator.userKeywords, id: \.self) { kw in
                            Text(kw)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.6))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(.white.opacity(0.06))
                                        .overlay(Capsule().stroke(.white.opacity(0.1), lineWidth: 0.5))
                                )
                        }
                    }
                }
            } else {
                Button {
                    coordinator.showKeywordSettings = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 12))
                        Text("관심 키워드를 설정해보세요")
                            .font(.system(size: 13))
                    }
                    .foregroundColor(.orange.opacity(0.7))
                }
                .buttonStyle(.plain)
            }

            // Option A: 전체 낭독
            ModeButton(
                icon: "book.fill",
                title: "전체 기사 낭독",
                subtitle: "Music + Full Article Narration",
                duration: "약 15~20분",
                accentColor: .orange
            ) {
                coordinator.selectMode(.fullNarration)
            }

            // Option B: 짧은 요약
            ModeButton(
                icon: "text.badge.checkmark",
                title: "짧은 요약 모드",
                subtitle: "Music + Short Summary",
                duration: "약 7~10분",
                accentColor: .cyan
            ) {
                coordinator.selectMode(.shortSummary)
            }
        }
        .fullScreenCover(isPresented: $coordinator.showKeywordSettings) {
            KeywordSelectionView()
                .environmentObject(coordinator)
        }
        .transition(.asymmetric(
            insertion: .opacity.combined(with: .move(edge: .bottom)),
            removal: .opacity
        ))
    }

    // MARK: - 팟캐스트 스타일 재생 뷰

    private var playlistPlayingView: some View {
        let engine = coordinator.playlistEngine

        return VStack(spacing: 16) {
            // ── 키워드 뱃지 + 기사 카운터 ──
            HStack {
                if let keyword = engine.currentItem?.keyword, !keyword.isEmpty {
                    Text(keyword)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.orange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(.orange.opacity(0.15))
                        )
                }

                Spacer()

                Text("\(engine.currentNarrationNumber) / \(engine.totalNarrations)")
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.5))
            }

            // ── 기사 제목 ──
            if engine.currentItem?.type == "narration" {
                Text(engine.currentItem?.title ?? "")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // 음악 브레이크
                HStack(spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.system(size: 20))
                        .foregroundColor(.cyan)
                    Text("잠시 음악 감상")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(.cyan)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 12)
            }

            // ── 낭독 스크립트 텍스트 ──
            if engine.currentItem?.type == "narration",
               let script = engine.currentItem?.script, !script.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    Text(script)
                        .font(.system(size: 15))
                        .foregroundColor(.white.opacity(0.7))
                        .lineSpacing(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 200)
            }

            Spacer(minLength: 8)

            // ── 진행 바 + 시간 ──
            if engine.state == .playingNarration || engine.state == .paused(.narration) {
                VStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(.white.opacity(0.15))
                                .frame(height: 3)

                            RoundedRectangle(cornerRadius: 2)
                                .fill(.orange)
                                .frame(width: geo.size.width * engine.narrationProgress, height: 3)
                                .animation(.linear(duration: 0.1), value: engine.narrationProgress)
                        }
                    }
                    .frame(height: 3)

                    HStack {
                        Text(formatTime(engine.narrationDuration * engine.narrationProgress))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.white.opacity(0.4))
                        Spacer()
                        Text(formatTime(engine.narrationDuration))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.white.opacity(0.4))
                    }
                }
            }

            // ── 컨트롤 버튼 ──
            HStack(spacing: 32) {
                // 일시정지 / 재개
                Button {
                    engine.togglePlayPause()
                } label: {
                    let isPaused: Bool = {
                        if case .paused = engine.state { return true }
                        return false
                    }()
                    Image(systemName: isPaused ? "play.circle.fill" : "pause.circle.fill")
                        .font(.system(size: 44))
                        .foregroundColor(.white.opacity(0.9))
                }
                .buttonStyle(.plain)

                // 다음 뉴스
                Button {
                    engine.skip()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 24))
                        Text("다음 뉴스")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 8)

            // ── 키워드 설정 버튼 ──
            Button {
                coordinator.showKeywordSettings = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12))
                    Text("키워드 설정")
                        .font(.system(size: 12))
                }
                .foregroundColor(.white.opacity(0.35))
            }
            .buttonStyle(.plain)
        }
        .fullScreenCover(isPresented: $coordinator.showKeywordSettings) {
            KeywordSelectionView()
                .environmentObject(coordinator)
        }
        .transition(.asymmetric(
            insertion: .opacity.combined(with: .move(edge: .bottom)),
            removal: .opacity
        ))
    }

    /// 시간 포맷 (초 → m:ss)
    private func formatTime(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: - 에러 뷰

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40))
                .foregroundColor(.orange)

            Text(message)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.7))
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - 하단 영역

    private var bottomSection: some View {
        VStack(spacing: 12) {
            // 진행률 바
            if coordinator.phase == .openingPlaying {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(.white.opacity(0.15))
                            .frame(height: 3)

                        RoundedRectangle(cornerRadius: 2)
                            .fill(.orange)
                            .frame(width: geo.size.width * coordinator.openingAudio.progress, height: 3)
                            .animation(.linear(duration: 0.1), value: coordinator.openingAudio.progress)
                    }
                }
                .frame(height: 3)
            }

            // 스킵 버튼 (시그널/대기/오프닝 재생 중에만 표시)
            if coordinator.phase == .signalPlaying
                || coordinator.phase == .waitingForAPI
                || coordinator.phase == .openingPlaying {
                Button {
                    coordinator.skipOpening()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 12))
                        Text("건너뛰기")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.5))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(.white.opacity(0.08))
                            .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 1))
                    )
                }
                .buttonStyle(.plain)
            }

            // 날짜
            if let date = coordinator.morningData?.date {
                Text(date)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.4))
            }
        }
    }

    // MARK: - Helpers

    private func sentenceState(for index: Int) -> SentenceRow.State {
        if coordinator.phase == .openingFinished {
            return .spoken   // 오프닝 완료 → 전부 읽음 표시
        }
        if index < currentSentenceIndex {
            return .spoken
        } else if index == currentSentenceIndex {
            return .current
        } else {
            return .upcoming
        }
    }

    private func barHeight(for index: Int) -> CGFloat {
        let isActive = coordinator.phase == .openingPlaying || coordinator.phase == .signalPlaying
        let heights: [CGFloat] = isActive ? [12, 20, 16, 22, 14] : [6, 6, 6, 6, 6]
        return heights[index % heights.count]
    }
}

// MARK: - 문장 행 컴포넌트

struct SentenceRow: View {
    let text: String
    let state: State

    enum State {
        case upcoming   // 아직 안 읽음
        case current    // 현재 읽는 중
        case spoken     // 이미 읽음
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // 좌측 인디케이터
            Circle()
                .fill(indicatorColor)
                .frame(width: 6, height: 6)
                .padding(.top, 7)
                .shadow(color: state == .current ? .orange : .clear, radius: 4)

            Text(text)
                .font(.system(size: fontSize, weight: fontWeight))
                .foregroundColor(textColor)
                .lineSpacing(4)
                .animation(.easeInOut(duration: 0.3), value: state)
        }
    }

    private var indicatorColor: Color {
        switch state {
        case .upcoming: return .white.opacity(0.2)
        case .current:  return .orange
        case .spoken:   return .orange.opacity(0.5)
        }
    }

    private var textColor: Color {
        switch state {
        case .upcoming: return .white.opacity(0.3)
        case .current:  return .white
        case .spoken:   return .white.opacity(0.6)
        }
    }

    private var fontSize: CGFloat {
        state == .current ? 17 : 15
    }

    private var fontWeight: Font.Weight {
        state == .current ? .semibold : .regular
    }
}

// MARK: - 모드 선택 버튼

struct ModeButton: View {
    let icon: String
    let title: String
    let subtitle: String
    let duration: String
    let accentColor: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                // 아이콘
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(0.15))
                        .frame(width: 52, height: 52)

                    Image(systemName: icon)
                        .font(.system(size: 22))
                        .foregroundColor(accentColor)
                }

                // 텍스트
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)

                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.4))
                }

                Spacer()

                // 시간
                VStack(alignment: .trailing, spacing: 2) {
                    Image(systemName: "clock")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.3))

                    Text(duration)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.5))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .buttonStyle(ModeButtonStyle(accentColor: accentColor))
    }
}

/// ScrollView 안에서도 정상 작동하는 커스텀 ButtonStyle
struct ModeButtonStyle: ButtonStyle {
    let accentColor: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(.white.opacity(configuration.isPressed ? 0.08 : 0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(accentColor.opacity(0.3), lineWidth: 1)
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeInOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - String Extension — 한국어 문장 분리

extension String {
    /// 텍스트를 문장 단위로 분리 (한국어 + 영어 호환)
    func splitIntoSentences() -> [String] {
        // 줄바꿈 먼저 분리, 그 후 문장부호로 분리
        let lines = self.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        var sentences: [String] = []
        for line in lines {
            // 마침표, 느낌표, 물음표 뒤에서 분리
            let parts = line.splitBySentenceEndings()
            sentences.append(contentsOf: parts)
        }

        return sentences.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// 문장부호(. ! ?) 기준으로 분리
    fileprivate func splitBySentenceEndings() -> [String] {
        var result: [String] = []
        var current = ""

        for char in self {
            current.append(char)
            if char == "." || char == "!" || char == "?" {
                let trimmed = current.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    result.append(trimmed)
                }
                current = ""
            }
        }

        // 마지막에 문장부호 없이 끝난 텍스트
        let trimmed = current.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            result.append(trimmed)
        }

        return result
    }
}
