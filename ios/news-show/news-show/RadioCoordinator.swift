// RadioCoordinator.swift
// 상태 머신 — TTS(기사 2개) + Apple Music(노래 1곡) 교차 재생 오케스트레이터

import Foundation
import MusicKit
import Combine

// MARK: - 재생 큐 아이템

enum PlaybackItem {
    case article(BriefingNote)   // TTS로 재생
    case music                    // Apple Music 1곡
}

// MARK: - 라디오 상태

enum RadioState: Equatable {
    case idle
    case playingArticle          // TTS 기사 재생 중
    case playingMusic            // 음악 재생 중
    case paused(PausedFrom)      // 일시정지 (어디서 멈췄는지)
    case finished

    enum PausedFrom: Equatable {
        case article
        case music
    }
}

// MARK: - RadioCoordinator

@MainActor
class RadioCoordinator: ObservableObject {

    // MARK: Published

    @Published var state: RadioState = .idle
    @Published var currentArticle: BriefingNote?    // 현재 재생 중인 기사 (UI 표시용)
    @Published var currentIndex: Int = 0            // 큐 인덱스
    @Published var totalItems: Int = 0              // 큐 전체 아이템 수
    @Published var speechRate: Float = 0.5

    // MARK: Managers

    let tts = TTSManager.shared
    let music = MusicManager()

    // MARK: Private

    private var queue: [PlaybackItem] = []
    private var cancellables = Set<AnyCancellable>()

    init() {
        setupCallbacks()
    }

    // MARK: - 콜백 설정

    private func setupCallbacks() {
        // TTS 끝남 → 다음 아이템
        tts.onFinish = { [weak self] in
            Task { @MainActor [weak self] in
                self?.advanceToNext()
            }
        }

        // 음악 끝남 → 다음 아이템
        music.onFinish = { [weak self] in
            Task { @MainActor [weak self] in
                self?.advanceToNext()
            }
        }
    }

    // MARK: - 큐 생성 (음악1 → 기사2 → 음악1 → 기사2 패턴)

    private func buildQueue(articles: [BriefingNote]) -> [PlaybackItem] {
        var items: [PlaybackItem] = []
        let articleChunkSize = 2

        // 첫 곡으로 시작
        items.append(.music)

        for (index, article) in articles.enumerated() {
            items.append(.article(article))

            // 기사 2개마다 음악 1곡 삽입
            if (index + 1) % articleChunkSize == 0 && index < articles.count - 1 {
                items.append(.music)
            }
        }

        return items
    }

    // MARK: - 시작

    /// 라디오 모드 시작
    /// - Parameters:
    ///   - articles: 재생할 기사 목록
    ///   - playlistID: Apple Music 플레이리스트 ID
    ///   - rate: TTS 속도 (기본 0.5)
    func start(articles: [BriefingNote], playlistID: MusicItemID, rate: Float = 0.5) async {
        // 기존 재생 정리
        stop()

        speechRate = rate

        // 음악 플레이리스트 로드
        let loaded = await music.loadPlaylist(id: playlistID)
        if !loaded {
            print("플레이리스트 로드 실패 - 음악 없이 기사만 재생")
        }

        // 큐 생성
        queue = buildQueue(articles: articles)

        // 음악 로드 실패 시 음악 아이템 제거
        if !loaded {
            queue = queue.filter { item in
                if case .music = item { return false }
                return true
            }
        }

        totalItems = queue.count
        currentIndex = 0

        // 첫 아이템 재생
        playCurrentItem()
    }

    // MARK: - 재생 진행

    private func playCurrentItem() {
        guard currentIndex < queue.count else {
            state = .finished
            currentArticle = nil
            return
        }

        let item = queue[currentIndex]

        switch item {
        case .article(let note):
            // 음악이 재생 중이면 먼저 정지
            music.stop()

            currentArticle = note
            state = .playingArticle

            // 약간의 딜레이 후 TTS 시작 (오디오 세션 전환 안정화)
            Task {
                try? await Task.sleep(nanoseconds: 300_000_000) // 0.3초
                let ttsText = "\(note.category) 뉴스. \(note.articles.first?.title ?? "")\n\(note.briefing)"
                tts.speak(ttsText, rate: speechRate)
            }

        case .music:
            // TTS가 재생 중이면 먼저 정지
            tts.stop()

            currentArticle = nil
            state = .playingMusic

            // 약간의 딜레이 후 음악 시작 (오디오 세션 전환 안정화)
            Task {
                try? await Task.sleep(nanoseconds: 500_000_000) // 0.5초
                await music.playNext()
            }
        }
    }

    /// 다음 아이템으로 진행
    private func advanceToNext() {
        currentIndex += 1
        playCurrentItem()
    }

    // MARK: - 컨트롤

    /// 일시정지
    func pause() {
        switch state {
        case .playingArticle:
            tts.pause()
            state = .paused(.article)

        case .playingMusic:
            music.pause()
            state = .paused(.music)

        default:
            break
        }
    }

    /// 재개
    func resume() {
        switch state {
        case .paused(.article):
            tts.resume()
            state = .playingArticle

        case .paused(.music):
            Task {
                await music.resume()
            }
            state = .playingMusic

        default:
            break
        }
    }

    /// 일시정지/재개 토글
    func togglePlayPause() {
        switch state {
        case .playingArticle, .playingMusic:
            pause()
        case .paused:
            resume()
        default:
            break
        }
    }

    /// 현재 아이템 스킵 → 다음으로
    func skip() {
        switch state {
        case .playingArticle, .paused(.article):
            tts.stop()
            tts.onFinish = nil  // stop으로 인한 중복 호출 방지
            advanceToNext()
            // 콜백 재설정
            setupCallbacks()

        case .playingMusic, .paused(.music):
            music.stop()
            music.onFinish = nil
            advanceToNext()
            setupCallbacks()

        default:
            break
        }
    }

    /// 전체 정지
    func stop() {
        tts.stop()
        music.stop()
        queue = []
        currentIndex = 0
        totalItems = 0
        currentArticle = nil
        state = .idle

        // 콜백 재설정
        setupCallbacks()
    }

    // MARK: - 속도 변경

    func setRate(_ rate: Float) {
        speechRate = rate
        // 현재 기사 재생 중이면 다시 시작 (속도 반영)
        if case .playingArticle = state, let article = currentArticle {
            tts.stop()
            tts.onFinish = nil
            let ttsText = "\(article.category) 뉴스. \(article.articles.first?.title ?? "")\n\(article.briefing)"
            // 콜백 재설정 후 재생
            setupCallbacks()
            tts.speak(ttsText, rate: rate)
            state = .playingArticle
        }
    }

    // MARK: - 상태 텍스트

    var statusText: String {
        switch state {
        case .idle:
            return "라디오 대기 중"
        case .playingArticle:
            return "📰 기사 읽는 중 (\(currentIndex + 1)/\(totalItems))"
        case .playingMusic:
            return "🎵 음악 재생 중 (\(currentIndex + 1)/\(totalItems))"
        case .paused(.article):
            return "⏸️ 기사 일시정지"
        case .paused(.music):
            return "⏸️ 음악 일시정지"
        case .finished:
            return "✅ 라디오 완료"
        }
    }

    var isActive: Bool {
        switch state {
        case .playingArticle, .playingMusic, .paused:
            return true
        default:
            return false
        }
    }
}
