// RadioPlayerView.swift
// 라디오 모드 전용 UI — 플레이리스트 선택 → 기사 TTS + 음악 교차 재생

import SwiftUI
import MusicKit

// MARK: - 라디오 플레이어 (메인 뷰)

struct RadioPlayerView: View {
    let articles: [BriefingNote]
    @StateObject private var coordinator = RadioCoordinator()
    @State private var showPlaylistPicker = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // 상단 헤더
            radioHeader

            if showPlaylistPicker && !coordinator.isActive {
                // 플레이리스트 선택 화면
                PlaylistPickerView(music: coordinator.music) { playlistID in
                    showPlaylistPicker = false
                    await coordinator.start(
                        articles: articles,
                        playlistID: playlistID,
                        rate: coordinator.speechRate
                    )
                }
            } else {
                // 재생 화면
                radioPlaybackView
            }
        }
        .navigationTitle("라디오 모드")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await coordinator.music.requestAuthorization()
            await coordinator.music.loadUserPlaylists()
        }
        .onDisappear {
            coordinator.stop()
        }
    }

    // MARK: - 상단 헤더

    private var radioHeader: some View {
        HStack {
            Circle()
                .fill(.red)
                .frame(width: 10, height: 10)
                .opacity(coordinator.isActive ? 1 : 0.3)

            Text("라디오 모드")
                .font(.headline)

            Spacer()

            if coordinator.totalItems > 0 {
                Text("\(coordinator.currentIndex + 1)/\(coordinator.totalItems)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text("\(articles.count)개 기사")
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.15))
                .clipShape(Capsule())
        }
        .padding()
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - 재생 뷰

    private var radioPlaybackView: some View {
        ScrollView {
            VStack(spacing: 20) {
                // 현재 재생 중인 콘텐츠 표시
                currentContentCard

                // 컨트롤 버튼
                controlButtons

                // 속도 조절
                speedSelector

                // 상태 텍스트
                Text(coordinator.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                // 완료 시 다시 시작 버튼
                if coordinator.state == .finished {
                    finishedView
                }
            }
            .padding()
        }
    }

    // MARK: - 현재 콘텐츠 카드

    private var currentContentCard: some View {
        VStack(spacing: 16) {
            switch coordinator.state {
            case .playingArticle, .paused(.article):
                articleCard

            case .playingMusic, .paused(.music):
                musicCard

            case .finished:
                finishedCard

            default:
                idleCard
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - 기사 카드

    private var articleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "newspaper.fill")
                    .foregroundColor(.accentColor)
                Text("기사 재생 중")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.accentColor)
                Spacer()

                if let article = coordinator.currentArticle {
                    Text(article.category)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.15))
                        .clipShape(Capsule())
                }
            }

            if let article = coordinator.currentArticle {
                // 기사 제목
                Text(article.articles.first?.title ?? article.category)
                    .font(.headline)
                    .lineLimit(2)

                // TTS 진행 바
                ProgressView(value: coordinator.tts.progress)
                    .tint(.accentColor)

                // 브리핑 텍스트 (듣다가 글로 볼 수 있음)
                Divider()

                Text("브리핑 내용")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text(article.briefing)
                    .font(.body)
                    .lineSpacing(6)
                    .foregroundStyle(.primary)
            }
        }
    }

    // MARK: - 음악 카드

    private var musicCard: some View {
        VStack(spacing: 16) {
            HStack {
                Image(systemName: "music.note")
                    .foregroundColor(.pink)
                Text("음악 재생 중")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.pink)
                Spacer()
            }

            // 아트워크
            if let artwork = coordinator.music.currentArtwork {
                ArtworkImage(artwork, width: 200, height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(radius: 4)
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(.tertiarySystemGroupedBackground))
                    .frame(width: 200, height: 200)
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 60))
                            .foregroundStyle(.tertiary)
                    }
            }

            // 곡 정보
            VStack(spacing: 4) {
                Text(coordinator.music.currentSongTitle ?? "곡 로딩 중...")
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)

                Text(coordinator.music.currentArtistName ?? "")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - 대기 / 완료 카드

    private var idleCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "radio")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("라디오 대기 중")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private var finishedCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 48))
                .foregroundColor(.green)
            Text("모든 브리핑 완료!")
                .font(.headline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - 컨트롤 버튼

    private var controlButtons: some View {
        HStack(spacing: 32) {
            // 이전 (비활성 - 추후 확장 가능)
            Button { } label: {
                Image(systemName: "backward.fill")
                    .font(.title2)
                    .foregroundStyle(.tertiary)
            }
            .disabled(true)

            // 재생/일시정지
            Button {
                coordinator.togglePlayPause()
            } label: {
                Image(systemName: playPauseIcon)
                    .font(.system(size: 56))
                    .foregroundColor(.accentColor)
            }
            .disabled(coordinator.state == .idle || coordinator.state == .finished)

            // 스킵 (다음 아이템)
            Button {
                coordinator.skip()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.title2)
                    .foregroundColor(.accentColor)
            }
            .disabled(!coordinator.isActive)

            // 정지
            Button {
                coordinator.stop()
                showPlaylistPicker = true
            } label: {
                Image(systemName: "stop.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
            .disabled(!coordinator.isActive)
        }
        .padding(.vertical, 8)
    }

    private var playPauseIcon: String {
        switch coordinator.state {
        case .paused:
            return "play.circle.fill"
        case .playingArticle, .playingMusic:
            return "pause.circle.fill"
        default:
            return "play.circle.fill"
        }
    }

    // MARK: - 속도 선택

    private var speedSelector: some View {
        HStack(spacing: 12) {
            Text("TTS 속도")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(coordinator.tts.speedOptions, id: \.1) { name, rate in
                Button {
                    coordinator.setRate(rate)
                } label: {
                    Text(name)
                        .font(.caption.weight(rate == coordinator.speechRate ? .bold : .regular))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(rate == coordinator.speechRate ? Color.accentColor : Color(.tertiarySystemGroupedBackground))
                        .foregroundStyle(rate == coordinator.speechRate ? .white : .primary)
                        .clipShape(Capsule())
                }
            }
        }
    }

    // MARK: - 완료 뷰

    private var finishedView: some View {
        VStack(spacing: 12) {
            Button {
                showPlaylistPicker = true
                coordinator.stop()
            } label: {
                Label("다시 시작", systemImage: "arrow.counterclockwise")
                    .font(.headline)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Button {
                dismiss()
            } label: {
                Text("목록으로 돌아가기")
                    .font(.subheadline)
                    .foregroundColor(.accentColor)
            }
        }
    }
}

// MARK: - 플레이리스트 선택 뷰

struct PlaylistPickerView: View {
    @ObservedObject var music: MusicManager
    let onSelect: (MusicItemID) async -> Void

    @State private var isLoading = false

    var body: some View {
        VStack(spacing: 16) {
            if !music.isAuthorized {
                // 권한 미승인
                VStack(spacing: 16) {
                    Image(systemName: "music.note.house")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)

                    Text("Apple Music 접근이 필요합니다")
                        .font(.headline)

                    Text("뉴스 사이에 음악을 재생하려면\nApple Music 권한을 허용해 주세요")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    if let error = music.authError {
                        Text(error)
                            .font(.caption)
                            .foregroundColor(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }

                    Text("⚠️ Xcode에서 MusicKit Capability와\nInfo.plist의 NSAppleMusicUsageDescription이\n추가되어 있어야 합니다")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)

                    Button {
                        Task {
                            await music.requestAuthorization()
                            if music.isAuthorized {
                                await music.loadUserPlaylists()
                            }
                        }
                    } label: {
                        Label("Apple Music 연결", systemImage: "music.note")
                            .font(.headline)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(Color.pink)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(.horizontal, 40)
                }
                .padding(.top, 60)

            } else if music.availablePlaylists.isEmpty {
                // 플레이리스트 없음
                VStack(spacing: 12) {
                    ProgressView()
                    Text("플레이리스트를 불러오는 중...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 60)

            } else {
                // 플레이리스트 목록
                VStack(alignment: .leading, spacing: 8) {
                    Text("플레이리스트를 선택하세요")
                        .font(.headline)
                        .padding(.horizontal)
                        .padding(.top, 16)

                    Text("뉴스 2개마다 선택한 플레이리스트에서 1곡이 재생됩니다")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }

                if isLoading {
                    Spacer()
                    ProgressView("라디오 시작 중...")
                    Spacer()
                } else {
                    List(music.availablePlaylists) { playlist in
                        Button {
                            isLoading = true
                            Task {
                                await onSelect(playlist.id)
                                isLoading = false
                            }
                        } label: {
                            HStack(spacing: 12) {
                                // 플레이리스트 아트워크
                                if let artwork = playlist.artwork {
                                    ArtworkImage(artwork, width: 50, height: 50)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                } else {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color(.tertiarySystemGroupedBackground))
                                        .frame(width: 50, height: 50)
                                        .overlay {
                                            Image(systemName: "music.note.list")
                                                .foregroundStyle(.tertiary)
                                        }
                                }

                                Text(playlist.name)
                                    .font(.body)
                                    .foregroundStyle(.primary)

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }

            Spacer()
        }
    }
}
