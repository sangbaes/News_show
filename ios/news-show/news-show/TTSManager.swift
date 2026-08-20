// TTSManager.swift
// AVSpeechSynthesizer 기반 TTS 관리자

import AVFoundation
import Combine

class TTSManager: NSObject, ObservableObject {
    static let shared = TTSManager()

    private let synthesizer = AVSpeechSynthesizer()

    @Published var isSpeaking = false
    @Published var isPaused = false
    @Published var progress: Double = 0.0  // 0.0 ~ 1.0

    /// 라디오 코디네이터가 TTS 완료 시점을 감지하기 위한 콜백
    var onFinish: (() -> Void)?

    private var totalLength: Int = 0
    private var currentPosition: Int = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: - 오디오 세션 설정

    /// TTS 재생 전 오디오 세션 활성화 (음악을 duck)
    func activateAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
            try session.setActive(true)
        } catch {
            print("TTS 오디오 세션 활성화 실패: \(error)")
        }
    }

    /// TTS 재생 완료 후 오디오 세션 비활성화 (다른 오디오 소스에 양보)
    func deactivateAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            print("TTS 오디오 세션 비활성화 실패: \(error)")
        }
    }

    // MARK: - 재생

    func speak(_ text: String, rate: Float = 0.5) {
        stop()

        activateAudioSession()

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ko-KR")
        utterance.rate = rate          // 0.0 ~ 1.0 (기본 0.5)
        utterance.pitchMultiplier = 1.0
        utterance.preUtteranceDelay = 0.3
        utterance.postUtteranceDelay = 0.1

        totalLength = text.count
        currentPosition = 0

        synthesizer.speak(utterance)
        isSpeaking = true
        isPaused = false
    }

    // MARK: - 제어

    func pause() {
        guard isSpeaking, !isPaused else { return }
        synthesizer.pauseSpeaking(at: .word)
        isPaused = true
    }

    func resume() {
        guard isPaused else { return }
        activateAudioSession()
        synthesizer.continueSpeaking()
        isPaused = false
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
        isPaused = false
        progress = 0.0
    }

    func togglePlayPause() {
        if isPaused {
            resume()
        } else if isSpeaking {
            pause()
        }
    }

    // MARK: - 속도 조절

    /// 느림(0.3) / 보통(0.5) / 빠름(0.6)
    var speedOptions: [(String, Float)] {
        [("느림", 0.35), ("보통", 0.5), ("빠름", 0.6)]
    }
}

// MARK: - AVSpeechSynthesizerDelegate

extension TTSManager: AVSpeechSynthesizerDelegate {
    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        currentPosition = characterRange.location + characterRange.length
        if totalLength > 0 {
            DispatchQueue.main.async {
                self.progress = Double(self.currentPosition) / Double(self.totalLength)
            }
        }
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        DispatchQueue.main.async {
            self.isSpeaking = false
            self.isPaused = false
            self.progress = 1.0
            // TTS 끝나면 오디오 세션 비활성화 → 음악이 재생 가능
            self.deactivateAudioSession()
            self.onFinish?()
        }
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        DispatchQueue.main.async {
            self.isSpeaking = false
            self.isPaused = false
            self.progress = 0.0
            self.deactivateAudioSession()
        }
    }
}
