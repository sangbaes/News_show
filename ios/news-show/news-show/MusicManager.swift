// MusicManager.swift
// MusicKit 기반 Apple Music 플레이리스트 로드 & 곡 재생 (1곡씩)

import Foundation
import AVFoundation
import MusicKit
import Combine

@MainActor
class MusicManager: ObservableObject {

    // MARK: - Published

    @Published var isPlaying = false
    @Published var isAuthorized = false
    @Published var authError: String?
    @Published var currentSongTitle: String?
    @Published var currentArtistName: String?
    @Published var currentArtwork: Artwork?

    /// 사용자가 선택 가능한 플레이리스트 목록
    @Published var availablePlaylists: [PlaylistInfo] = []
    @Published var selectedPlaylistID: MusicItemID?

    // MARK: - Callbacks

    /// 곡 재생이 끝나면 코디네이터에 알림
    var onFinish: (() -> Void)?

    // MARK: - Private

    /// 플레이리스트에서 로드한 트랙 목록 (셔플됨)
    private var tracks: [Track] = []
    private var trackIndex = 0
    private var playbackObserver: AnyCancellable?
    /// 곡 길이 (초) — 끝남 감지용
    private var currentTrackDuration: TimeInterval = 0
    /// 이전 체크 때의 playbackTime — 정지 상태 감지용
    private var lastPlaybackTime: TimeInterval = 0
    /// playbackTime이 변하지 않은 횟수
    private var stuckCount = 0

    /// ApplicationMusicPlayer는 권한 승인 후에만 접근
    private var player: ApplicationMusicPlayer {
        ApplicationMusicPlayer.shared
    }

    // MARK: - 권한 요청

    func requestAuthorization() async {
        let status = await MusicAuthorization.request()
        isAuthorized = (status == .authorized)
        if !isAuthorized {
            switch status {
            case .authorized:
                break
            case .denied:
                authError = "Apple Music 접근이 거부되었습니다. 설정에서 허용해 주세요."
            case .restricted:
                authError = "Apple Music이 이 기기에서 제한되어 있습니다."
            case .notDetermined:
                authError = "Apple Music 권한을 아직 선택하지 않았습니다."
            @unknown default:
                authError = "Apple Music 권한 상태를 확인할 수 없습니다."
            }
        }
    }

    // MARK: - 플레이리스트 검색 (사용자 라이브러리)

    func loadUserPlaylists() async {
        guard isAuthorized else { return }

        do {
            let request = MusicLibraryRequest<Playlist>()
            let response = try await request.response()

            availablePlaylists = response.items.map { playlist in
                PlaylistInfo(
                    id: playlist.id,
                    name: playlist.name,
                    artwork: playlist.artwork
                )
            }
        } catch {
            print("[Music] 플레이리스트 로드 실패: \(error)")
        }
    }

    // MARK: - 플레이리스트에서 곡 로드

    func loadPlaylist(id: MusicItemID) async -> Bool {
        guard isAuthorized else { return false }
        selectedPlaylistID = id

        do {
            var request = MusicLibraryRequest<Playlist>()
            request.filter(matching: \.id, equalTo: id)
            let response = try await request.response()

            guard let playlist = response.items.first else {
                print("[Music] 플레이리스트를 찾을 수 없음: \(id)")
                return false
            }

            print("[Music] 플레이리스트 찾음: \(playlist.name)")

            let detailedPlaylist = try await playlist.with([.tracks])

            guard let loadedTracks = detailedPlaylist.tracks, !loadedTracks.isEmpty else {
                print("[Music] 플레이리스트에 트랙이 없음")
                return false
            }

            // 트랙 목록 저장 & 셔플
            tracks = Array(loadedTracks).shuffled()
            trackIndex = 0
            print("[Music] 트랙 \(tracks.count)곡 로드 & 셔플 완료")
            return true
        } catch {
            print("[Music] 플레이리스트 로드 실패: \(error)")
            return false
        }
    }

    // MARK: - 오디오 세션 (음악용)

    private func activateForMusic() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            print("[Music] 오디오 세션 활성화 실패: \(error)")
        }
    }

    // MARK: - 다음 곡 재생 (1곡만)

    func playNext() async {
        guard isAuthorized else {
            print("[Music] 권한 없음 - 스킵")
            onFinish?()
            return
        }

        guard !tracks.isEmpty else {
            print("[Music] 트랙 목록 비어있음 - 스킵")
            onFinish?()
            return
        }

        // 인덱스 순환
        if trackIndex >= tracks.count {
            trackIndex = 0
            tracks.shuffle()
        }

        let track = tracks[trackIndex]
        trackIndex += 1

        // 음악 재생용 오디오 세션 설정
        activateForMusic()

        do {
            // ★ 핵심: 큐에 1곡만 넣어서 자동 다음곡 방지
            player.queue = [track]
            player.state.repeatMode = MusicPlayer.RepeatMode.none

            print("[Music] player.play() 시도: \(track.title)")
            try await player.play()
            isPlaying = true

            // 현재 곡 정보 업데이트
            currentSongTitle = track.title
            currentArtistName = track.artistName
            currentArtwork = track.artwork
            currentTrackDuration = track.duration ?? 0
            lastPlaybackTime = 0
            stuckCount = 0

            print("[Music] 재생 시작: \(track.title) - \(track.artistName), duration: \(currentTrackDuration)초")
            observePlaybackEnd()
        } catch {
            print("[Music] 곡 재생 실패: \(error)")
            isPlaying = false
            onFinish?()
        }
    }

    // MARK: - 재생 상태 감시

    private func observePlaybackEnd() {
        playbackObserver?.cancel()

        playbackObserver = Timer.publish(every: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    self.checkPlaybackStatus()
                }
            }
    }

    private func checkPlaybackStatus() {
        guard isPlaying else { return }

        let status = player.state.playbackStatus
        let currentTime = player.playbackTime

        // 방법 1: stopped면 확실히 끝남
        if status == .stopped {
            print("[Music] 곡 끝남 (stopped)")
            songDidEnd()
            return
        }

        // 방법 2: duration 대비 현재 시간이 거의 끝에 도달 + 재생이 멈춤
        if currentTrackDuration > 0 && currentTime >= currentTrackDuration - 1.0 && status != .playing {
            print("[Music] 곡 끝남 (duration 도달: \(currentTime)/\(currentTrackDuration))")
            songDidEnd()
            return
        }

        // 방법 3: 재생 중이 아닌데 시간이 안 변하면 (곡이 끝나서 paused 된 상태)
        if status != .playing {
            if abs(currentTime - lastPlaybackTime) < 0.1 {
                stuckCount += 1
                // 1.5초 동안 (0.5초 간격 × 3회) 시간이 안 변하고 재생 중도 아니면 → 끝남
                if stuckCount >= 3 && currentTime > 5.0 {
                    print("[Music] 곡 끝남 (stuck 감지: time=\(currentTime), status=\(status))")
                    songDidEnd()
                    return
                }
            } else {
                stuckCount = 0
            }
        } else {
            stuckCount = 0
        }

        lastPlaybackTime = currentTime
    }

    private func songDidEnd() {
        isPlaying = false
        playbackObserver?.cancel()
        player.stop()  // 확실히 정지
        onFinish?()
    }

    // MARK: - 제어

    func pause() {
        guard isAuthorized else { return }
        player.pause()
        isPlaying = false
    }

    func resume() async {
        guard isAuthorized else { return }
        do {
            try await player.play()
            isPlaying = true
        } catch {
            print("[Music] 재개 실패: \(error)")
        }
    }

    func stop() {
        guard isAuthorized else { return }
        player.stop()
        isPlaying = false
        currentSongTitle = nil
        currentArtistName = nil
        currentArtwork = nil
        playbackObserver?.cancel()
        currentTrackDuration = 0
        lastPlaybackTime = 0
        stuckCount = 0
    }
}

// MARK: - 플레이리스트 정보 모델

struct PlaylistInfo: Identifiable {
    let id: MusicItemID
    let name: String
    let artwork: Artwork?
}
