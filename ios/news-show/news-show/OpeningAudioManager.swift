// OpeningAudioManager.swift
// DJ ROUM 오프닝 오디오 재생 — base64 mp3 디코딩 → AVAudioPlayer
// + progress 추적 (문장 하이라이트 동기화용)

import Foundation
import AVFoundation
import Combine

@MainActor
class OpeningAudioManager: NSObject, ObservableObject, AVAudioPlayerDelegate {

    static let shared = OpeningAudioManager()

    // MARK: - Published

    @Published var isPlaying = false
    @Published var isReady = false       // 오디오 데이터 로드 완료
    @Published var isFinished = false
    /// 재생 진행률 0.0 ~ 1.0
    @Published var progress: Double = 0.0
    /// 전체 오디오 길이 (초)
    @Published var duration: TimeInterval = 0

    // MARK: - Callbacks

    /// 오프닝 오디오 재생 완료 시 호출
    var onFinish: (() -> Void)?

    // MARK: - Private

    private var player: AVAudioPlayer?
    private var progressTimer: Timer?

    private override init() {
        super.init()
    }

    // MARK: - 오디오 세션

    private func activateSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
        } catch {
            print("[Opening] 오디오 세션 활성화 실패: \(error)")
        }
    }

    // MARK: - base64 → 준비 (프리버퍼)

    /// base64 인코딩된 mp3 데이터를 미리 로드 (프리버퍼링)
    func prepare(base64Audio: String) {
        guard let audioData = Data(base64Encoded: base64Audio) else {
            print("[Opening] base64 디코딩 실패")
            return
        }

        do {
            player = try AVAudioPlayer(data: audioData, fileTypeHint: "mp3")
            player?.delegate = self
            player?.volume = 1.0
            player?.prepareToPlay()
            duration = player?.duration ?? 0
            progress = 0.0
            isReady = true
            isFinished = false
            print("[Opening] 오프닝 오디오 준비 완료 (duration: \(duration)초)")
        } catch {
            print("[Opening] AVAudioPlayer 생성 실패: \(error)")
        }
    }

    // MARK: - 재생

    /// 프리버퍼된 오디오 즉시 재생
    func play() {
        guard let player = player, isReady else {
            print("[Opening] 오디오 준비 안 됨 — play() 무시")
            return
        }

        activateSession()
        player.play()
        isPlaying = true
        isFinished = false
        startProgressTimer()
        print("[Opening] 오프닝 오디오 재생 시작")
    }

    func pause() {
        player?.pause()
        isPlaying = false
        stopProgressTimer()
    }

    func resume() {
        player?.play()
        isPlaying = true
        startProgressTimer()
    }

    func stop() {
        stopProgressTimer()
        player?.stop()
        player = nil
        isPlaying = false
        isReady = false
        isFinished = false
        progress = 0.0
        duration = 0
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
        guard let player = player, duration > 0 else { return }
        progress = player.currentTime / duration
    }

    // MARK: - AVAudioPlayerDelegate

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.stopProgressTimer()
            self.progress = 1.0
            self.isPlaying = false
            self.isFinished = true
            print("[Opening] 오프닝 오디오 재생 완료 (success: \(flag))")
            self.onFinish?()
        }
    }
}
