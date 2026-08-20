// NoteDetailView.swift
// 브리핑 노트 상세 + TTS 재생 화면

import SwiftUI

struct NoteDetailView: View {
    let note: BriefingNote
    @StateObject private var tts = TTSManager.shared
    @State private var speechRate: Float = 0.5
    @State private var showArticles = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {

                // 헤더
                headerSection

                // TTS 플레이어
                ttsPlayerCard

                // 브리핑 본문
                briefingSection

                // 원문 기사 목록
                articlesSection
            }
            .padding()
        }
        .navigationTitle(note.category)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            markAsRead()
        }
        .onDisappear {
            tts.stop()
        }
    }

    // MARK: - 헤더

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(note.category)
                    .font(.headline)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.15))
                    .clipShape(Capsule())

                Spacer()

                Text(note.date)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text("\(note.articleCount)개 기사 요약")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - TTS 플레이어

    private var ttsPlayerCard: some View {
        VStack(spacing: 12) {
            // 진행 바
            ProgressView(value: tts.progress)
                .tint(.accentColor)

            // 컨트롤 버튼
            HStack(spacing: 24) {
                // 속도 선택
                Menu {
                    ForEach(tts.speedOptions, id: \.1) { name, rate in
                        Button {
                            speechRate = rate
                        } label: {
                            HStack {
                                Text(name)
                                if rate == speechRate {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "gauge.with.needle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                // 재생/일시정지
                Button {
                    if tts.isSpeaking {
                        tts.togglePlayPause()
                    } else {
                        tts.speak(note.briefing, rate: speechRate)
                    }
                } label: {
                    Image(systemName: tts.isSpeaking && !tts.isPaused
                          ? "pause.circle.fill"
                          : "play.circle.fill")
                        .font(.system(size: 52))
                        .foregroundColor(.accentColor)
                }

                Spacer()

                // 정지
                Button {
                    tts.stop()
                } label: {
                    Image(systemName: "stop.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)

            // 상태 텍스트
            Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var statusText: String {
        if tts.isPaused { return "일시정지됨" }
        if tts.isSpeaking { return "재생 중..." }
        return "재생 버튼을 눌러 브리핑을 들어보세요"
    }

    // MARK: - 브리핑 본문

    private var briefingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("브리핑 내용")
                .font(.headline)

            Text(note.briefing)
                .font(.body)
                .lineSpacing(6)
                .foregroundStyle(.primary)
        }
    }

    // MARK: - 원문 기사 목록

    private var articlesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation { showArticles.toggle() }
            } label: {
                HStack {
                    Text("원문 기사 (\(note.articles.count))")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: showArticles ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.secondary)
                }
            }

            if showArticles {
                ForEach(note.articles) { article in
                    ArticleRow(article: article)
                }
            }
        }
    }

    // MARK: - 읽음 처리

    private func markAsRead() {
        ReadStatusStore.shared.markAsRead(note.id)
    }
}

// MARK: - 기사 행

struct ArticleRow: View {
    let article: ArticleSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(article.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(article.summary, id: \.self) { line in
                    Text("• \(line)")
                        .font(.body)
                }
            }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)

            HStack {
                Text(article.source)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                Spacer()

                if let url = URL(string: article.link) {
                    Link("원문 보기", destination: url)
                        .font(.caption2)
                }
            }
        }
        .padding(12)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
