// SignalMusicManager.swift
// 로고 시그널 음악 재생 — 처음 10초 볼륨 높게, 이후 백그라운드 BGM으로 페이드다운

import Foundation
import AVFoundation
import Combine

@MainActor
class SignalMusicManager: NSObject, ObservableObject, AVAudioPlayerDelegate {

    static let shared = SignalMusicManager()

    // MARK: - Published

    @Published var isPlaying = false
    /// 시그널 구간(10초)이 끝나고 BGM 모드로 전환되었는지
    @Published var isBackgroundMode = false

    // MARK: - Config

    /// 시그널 구간 길이 (초)
    private let signalDuration: TimeInterval = 10.0
    /// 페이드 전환 시간 (초)
    private let fadeDuration: TimeInterval = 1.0
    /// 시그널 구간 볼륨
    private let signalVolume: Float = 1.0
    /// 백그라운드 BGM 볼륨
    private let bgmVolume: Float = 0.05

    // MARK: - Callbacks

    /// 시그널 구간(10초) 완료 시 호출 — 오프닝 브리핑 시작 타이밍
    var onSignalPhaseComplete: (() -> Void)?

    // MARK: - Private

    private var player: AVAudioPlayer?
    private var fadeTimer: Timer?
    private var signalTimer: Timer?

    private override init() {
        super.init()
    }

    // MARK: - 오디오 세션

    private func activateSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            // duckOthers: 다른 오디오와 공존 가능하게
            try session.setCategory(.playback, mode: .default, options: [.duckOthers])
            try session.setActive(true)
        } catch {
            print("[Signal] 오디오 세션 활성화 실패: \(error)")
        }
    }

    // MARK: - 재생

    /// 시그널 음악 시작 — 앱 시작 시 호출
    func play() {
        guard let url = Bundle.main.url(forResource: "roum_signal", withExtension: "mp3") else {
            print("[Signal] roum_signal.mp3 파일을 찾을 수 없음")
            return
        }

        activateSession()

        do {
            player = try AVAudioPlayer(contentsOf: url)
            player?.delegate = self
            player?.numberOfLoops = 0   // 반복 없이 1회 재생 (2분 전체)
            player?.volume = signalVolume
            player?.prepareToPlay()
            player?.play()

            isPlaying = true
            isBackgroundMode = false

            print("[Signal] 시그널 음악 시작 (볼륨 \(signalVolume))")

            // 10초 후 BGM으로 페이드다운
            scheduleSignalEnd()

        } catch {
            print("[Signal] 재생 실패: \(error)")
        }
    }

    // MARK: - 시그널 → BGM 전환

    private func scheduleSignalEnd() {
        signalTimer?.invalidate()
        signalTimer = Timer.scheduledTimer(
            withTimeInterval: signalDuration,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.fadeToBackground()
            }
        }
    }

    /// 볼륨을 부드럽게 bgmVolume으로 낮춤
    private func fadeToBackground() {
        guard let player = player, isPlaying else { return }

        let steps = 20                                       // 페이드 단계 수
        let interval = fadeDuration / Double(steps)          // 각 단계 간격
        let volumeStep = (signalVolume - bgmVolume) / Float(steps)
        var currentStep = 0

        fadeTimer?.invalidate()
        fadeTimer = Timer.scheduledTimer(
            withTimeInterval: interval,
            repeats: true
        ) { [weak self] timer in
            Task { @MainActor [weak self] in
                guard let self = self else {
                    timer.invalidate()
                    return
                }

                currentStep += 1
                let newVolume = self.signalVolume - (volumeStep * Float(currentStep))
                self.player?.volume = max(newVolume, self.bgmVolume)

                if currentStep >= steps {
                    timer.invalidate()
                    self.player?.volume = self.bgmVolume
                    self.isBackgroundMode = true
                    print("[Signal] BGM 모드 전환 완료 (볼륨 \(self.bgmVolume))")

                    // 콜백 — 오프닝 브리핑 시작 가능
                    self.onSignalPhaseComplete?()
                }
            }
        }
    }

    // MARK: - 볼륨 제어 (외부에서 동적 조절 가능)

    /// BGM 볼륨 직접 설정
    func setBGMVolume(_ volume: Float) {
        guard isBackgroundMode else { return }
        player?.volume = max(0, min(volume, 1.0))
    }

    /// TTS/오프닝 오디오와 겹칠 때 볼륨 더 낮추기
    func duckForVoice() {
        guard isBackgroundMode else { return }
        player?.volume = 0.03
    }

    /// TTS/오프닝 오디오 끝난 후 볼륨 복원
    func restoreFromDuck() {
        guard isBackgroundMode else { return }
        player?.volume = bgmVolume
    }

    // MARK: - 정지 / 페이드아웃 종료

    /// 즉시 정지
    func stop() {
        fadeTimer?.invalidate()
        signalTimer?.invalidate()
        player?.stop()
        player = nil
        isPlaying = false
        isBackgroundMode = false
    }

    /// 부드럽게 페이드아웃 후 정지
    func fadeOutAndStop(duration: TimeInterval = 1.0) {
        guard let player = player, isPlaying else { return }

        let steps = 20
        let interval = duration / Double(steps)
        let currentVolume = player.volume
        let volumeStep = currentVolume / Float(steps)
        var currentStep = 0

        fadeTimer?.invalidate()
        fadeTimer = Timer.scheduledTimer(
            withTimeInterval: interval,
            repeats: true
        ) { [weak self] timer in
            Task { @MainActor [weak self] in
                guard let self = self else {
                    timer.invalidate()
                    return
                }

                currentStep += 1
                let newVolume = currentVolume - (volumeStep * Float(currentStep))
                self.player?.volume = max(newVolume, 0)

                if currentStep >= steps {
                    timer.invalidate()
                    self.stop()
                    print("[Signal] 페이드아웃 완료, 정지")
                }
            }
        }
    }

    // MARK: - AVAudioPlayerDelegate

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.isBackgroundMode = false
            print("[Signal] 시그널 음악 자연 종료 (success: \(flag))")
        }
    }
}
