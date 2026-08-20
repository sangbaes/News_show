// PlaylistEngine.swift
// DJ ROUM 플레이리스트 재생 엔진
// — 낭독(base64 mp3) + Apple Music 교차 재생
// — RadioCoordinator 패턴 기반, 사전 생성된 TTS 오디오 사용
//
// 큐 구조: [narration, narration, music_break, narration, narration, music_break, ...]
// narration  → base64 mp3 디코딩 → AVAudioPlayer
// music_break → Apple Music 1곡 (MusicManager)

import Foundation
import AVFoundation
import MusicKit
import Combine

// MARK: - 재생 상태

enum PlaylistEngineState: Equatable {
    case idle
    case loadingPlaylist          // 플레이리스트 API 호출 중
    case playingNarration         // 기사 낭독 오디오 재생 중
    case playingMusic             // Apple Music 재생 중
    case paused(PausedFrom)       // 일시정지
    case finished                 // 전체 재생 완료
    case error(String)

    enum PausedFrom: Equatable {
        case narration
        case music
    }
}

// MARK: - PlaylistEngine

@MainActor
class PlaylistEngine: NSObject, ObservableObject, AVAudioPlayerDelegate {

    // MARK: - Published (UI 바인딩용)

    @Published var state: PlaylistEngineState = .idle
    @Published var currentItem: PlaylistItem?         // 현재 재생 중인 아이템
    @Published var currentIndex: Int = 0              // 큐 내 현재 위치
    @Published var totalItems: Int = 0                // 큐 전체 아이템 수
    @Published var narrationProgress: Double = 0.0    // 현재 낭독 진행률 0.0~1.0
    @Published var narrationDuration: TimeInterval = 0

    // MARK: - Managers

    let music = MusicManager()

    // MARK: - Private — 낭독 오디오

    private var narrationPlayer: AVAudioPlayer?
    private var progressTimer: Timer?

    // MARK: - Private — 큐

    private var queue: [PlaylistItem] = []

    // MARK: - Init

    override init() {
        super.init()
    }

    // MARK: - 오디오 세션

    private func activateForNarration() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
        } catch {
            print("[PlaylistEngine] 낭독 오디오 세션 활성화 실패: \(error)")
        }
    }

    // MARK: - 재생 시작

    /// 플레이리스트 + Apple Music 플레이리스트 ID로 재생 시작
    func start(playlist: PlaylistResponse, musicPlaylistID: MusicItemID?) async {
        // 기존 재생 정리
        stopAll()

        // 큐 세팅
        queue = playlist.items
        totalItems = queue.count
        currentIndex = 0

        // Apple Music 플레이리스트 로드 (있으면)
        if let pid = musicPlaylistID {
            let loaded = await music.loadPlaylist(id: pid)
            if !loaded {
                print("[PlaylistEngine] Apple Music 플레이리스트 로드 실패 — 음악 스킵")
                // music_break 아이템은 자동 스킵됨
            }
        }

        // 음악 콜백 설정
        music.onFinish = { [weak self] in
            Task { @MainActor [weak self] in
                self?.advanceToNext()
            }
        }

        print("[PlaylistEngine] ▶️ 재생 시작 (총 \(totalItems)개 아이템)")

        // 첫 아이템 재생
        playCurrentItem()
    }

    /// Apple Music 없이 낭독만 재생 (음악 아이템은 자동 스킵)
    func startNarrationOnly(playlist: PlaylistResponse) async {
        await start(playlist: playlist, musicPlaylistID: nil)
    }

    // MARK: - 큐 진행

    private func playCurrentItem() {
        guard currentIndex < queue.count else {
            // 큐 끝
            state = .finished
            currentItem = nil
            narrationProgress = 0
            print("[PlaylistEngine] ✅ 전체 재생 완료")
            return
        }

        let item = queue[currentIndex]
        currentItem = item

        switch item.type {
        case "narration":
            playNarration(item)

        case "music_break":
            playMusicBreak()

        default:
            print("[PlaylistEngine] 알 수 없는 아이템 타입: \(item.type), 스킵")
            advanceToNext()
        }
    }

    /// 다음 아이템으로 진행
    private func advanceToNext() {
        currentIndex += 1
        playCurrentItem()
    }

    // MARK: - 낭독 재생 (base64 mp3 → AVAudioPlayer)

    private func playNarration(_ item: PlaylistItem) {
        // 음악이 재생 중이면 먼저 정지
        music.stop()

        guard !item.audioBase64.isEmpty,
              let audioData = Data(base64Encoded: item.audioBase64) else {
            print("[PlaylistEngine] ⚠️ 낭독 오디오 데이터 없음, 스킵: \(item.title)")
            advanceToNext()
            return
        }

        do {
            activateForNarration()

            narrationPlayer = try AVAudioPlayer(data: audioData, fileTypeHint: "mp3")
            narrationPlayer?.delegate = self
            narrationPlayer?.volume = 1.0
            narrationPlayer?.prepareToPlay()
            narrationDuration = narrationPlayer?.duration ?? 0
            narrationProgress = 0.0

            // 약간의 딜레이 후 재생 (오디오 세션 전환 안정화)
            Task {
                try? await Task.sleep(nanoseconds: 300_000_000)  // 0.3초
                narrationPlayer?.play()
                state = .playingNarration
                startProgressTimer()
                print("[PlaylistEngine] 🎙️ 낭독 재생: [\(currentIndex + 1)/\(totalItems)] \(item.keyword) — \(item.title)")
            }
        } catch {
            print("[PlaylistEngine] 낭독 AVAudioPlayer 생성 실패: \(error)")
            advanceToNext()
        }
    }

    // MARK: - 음악 재생 (Apple Music 1곡)

    private func playMusicBreak() {
        // 낭독이 재생 중이면 먼저 정지
        stopNarration()

        // Apple Music 트랙이 로드되어 있는지 확인
        guard music.isAuthorized else {
            print("[PlaylistEngine] 🎵 음악 스킵 (권한 없음)")
            advanceToNext()
            return
        }

        state = .playingMusic
        print("[PlaylistEngine] 🎵 음악 재생 시작")

        // 약간의 딜레이 후 음악 시작 (오디오 세션 전환 안정화)
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)  // 0.5초
            await music.playNext()

            // playNext 내부에서 트랙이 없으면 onFinish 호출됨 → advanceToNext
        }
    }

    // MARK: - Progress 타이머

    private func startProgressTimer() {
        stopProgressTimer()
        progressTimer = Timer.scheduledTimer(
            withTimeInterval: 0.1,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateProgress()
            }
        }
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func updateProgress() {
        guard let player = narrationPlayer, narrationDuration > 0 else { return }
        narrationProgress = player.currentTime / narrationDuration
    }

    // MARK: - AVAudioPlayerDelegate (낭독 완료)

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.stopProgressTimer()
            self.narrationProgress = 1.0
            print("[PlaylistEngine] 🎙️ 낭독 완료 (success: \(flag))")
            self.advanceToNext()
        }
    }

    // MARK: - 컨트롤

    /// 일시정지
    func pause() {
        switch state {
        case .playingNarration:
            narrationPlayer?.pause()
            stopProgressTimer()
            state = .paused(.narration)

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
        case .paused(.narration):
            activateForNarration()
            narrationPlayer?.play()
            startProgressTimer()
            state = .playingNarration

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
        case .playingNarration, .playingMusic:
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
        case .playingNarration, .paused(.narration):
            stopNarration()
            advanceToNext()

        case .playingMusic, .paused(.music):
            music.stop()
            // onFinish 콜백 수동 호출 방지 — 직접 진행
            music.onFinish = nil
            advanceToNext()
            // 콜백 재설정
            music.onFinish = { [weak self] in
                Task { @MainActor [weak self] in
                    self?.advanceToNext()
                }
            }

        default:
            break
        }
    }

    /// 전체 정지
    func stopAll() {
        stopNarration()
        music.stop()
        music.onFinish = nil
        queue = []
        currentIndex = 0
        totalItems = 0
        currentItem = nil
        narrationProgress = 0
        narrationDuration = 0
        state = .idle
    }

    /// 낭독 오디오만 정지
    private func stopNarration() {
        stopProgressTimer()
        narrationPlayer?.stop()
        narrationPlayer = nil
        narrationProgress = 0
        narrationDuration = 0
    }

    // MARK: - 상태 텍스트

    var statusText: String {
        switch state {
        case .idle:
            return "대기 중"
        case .loadingPlaylist:
            return "플레이리스트 준비 중..."
        case .playingNarration:
            return "🎙️ 기사 낭독 중 (\(currentIndex + 1)/\(totalItems))"
        case .playingMusic:
            return "🎵 음악 재생 중 (\(currentIndex + 1)/\(totalItems))"
        case .paused(.narration):
            return "⏸️ 낭독 일시정지"
        case .paused(.music):
            return "⏸️ 음악 일시정지"
        case .finished:
            return "✅ DJ ROUM 브리핑 완료"
        case .error(let msg):
            return "❌ \(msg)"
        }
    }

    var isActive: Bool {
        switch state {
        case .playingNarration, .playingMusic, .paused:
            return true
        default:
            return false
        }
    }

    /// 낭독 아이템 중 현재 몇 번째 기사인지 (UI 표시용)
    var currentNarrationNumber: Int {
        let narrations = queue.prefix(currentIndex + 1).filter { $0.type == "narration" }
        return narrations.count
    }

    /// 전체 낭독 아이템 수
    var totalNarrations: Int {
        queue.filter { $0.type == "narration" }.count
    }
}
