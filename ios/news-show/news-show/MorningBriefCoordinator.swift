// MorningBriefCoordinator.swift
// 앱 시작 오디오 플로우 총괄: 시그널 음악 → API 호출 → 오프닝 오디오 재생
//
// 타임라인:
//   [0초] 시그널 음악 시작 + API 호출 병렬 시작
//   [10초] 시그널 페이드다운 → 오프닝 오디오 시작 (API 응답 이미 도착한 경우)
//   만약 API가 늦으면 → API 응답 도착 후 1초 뒤 오프닝 재생

import Foundation
import Combine

/// 오프닝 플로우 상태
enum OpeningPhase: Equatable {
    case idle
    case signalPlaying          // 시그널 음악 재생 중 (API 호출 진행 중)
    case waitingForAPI          // 시그널 끝났지만 API 아직 안 옴
    case openingPlaying         // 오프닝 오디오 재생 중
    case openingFinished        // 오프닝 완료 → 플레이리스트 로딩 중
    case modeSelection          // (레거시) 모드 선택 대기
    case playingPlaylist        // 뉴스 플레이리스트 재생 중
    case error(String)          // 에러
}

/// 사용자 선택 모드
enum BriefingMode {
    case fullNarration          // A: 음악 + 전체 기사 낭독
    case shortSummary           // B: 음악 + 짧은 요약
}

@MainActor
class MorningBriefCoordinator: NSObject, ObservableObject {

    // MARK: - Published

    @Published var phase: OpeningPhase = .idle
    @Published var morningData: MorningOpeningResponse?
    @Published var isLoading = false
    @Published var selectedMode: BriefingMode?
    @Published var playlistData: PlaylistResponse?
    @Published var isPlaylistLoading = false
    @Published var userKeywords: [String] = []
    @Published var recommendedKeywords: [String] = []
    @Published var recommendedCategories: [KeywordCategoryInfo] = []
    @Published var isKeywordsLoading = false
    @Published var showKeywordSettings = false
    @Published var keywordSaveError: String? = nil

    // MARK: - Managers

    let signalMusic = SignalMusicManager.shared
    let openingAudio = OpeningAudioManager.shared
    let playlistEngine = PlaylistEngine()

    // MARK: - Private

    /// API 응답이 도착했는지
    private var apiReady = false
    /// 시그널 구간이 끝났는지
    private var signalEnded = false
    /// Combine 구독 저장소
    private var cancellables = Set<AnyCancellable>()
    /// 플레이리스트 전용 URLSession (타임아웃 5분 — TTS 생성 시간 고려)
    private lazy var playlistSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 300   // 5분
        config.timeoutIntervalForResource = 360  // 6분
        return URLSession(configuration: config)
    }()
    /// 첫 로그인 시 추천 키워드가 없을 때 사용할 시드 키워드
    private let seedKeywords = [
        "경제", "주식", "부동산", "금리", "환율",
        "ETF", "채권", "연금", "절세", "재테크",
        "AI", "반도체", "클라우드", "사이버보안", "SaaS",
        "삼성전자", "테슬라", "비트코인", "전기차", "스타트업",
    ]

    // MARK: - Config

    /// 백엔드 URL (Cloud Run)
    private var backendURL = "https://news-api-38999298417.asia-northeast3.run.app"

    private override init() {
        super.init()
        // PlaylistEngine 완료 감지 → 뉴스 리스트 화면으로 전환
        playlistEngine.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }
                if state == .finished && self.phase == .playingPlaylist {
                    print("[Coordinator] 플레이리스트 재생 완료 → 뉴스 리스트로 전환")
                    self.phase = .idle
                }
            }
            .store(in: &cancellables)
    }

    static let shared = MorningBriefCoordinator()

    // MARK: - 메인 플로우 시작

    /// 앱 시작 시 호출 — 시그널 음악 + API 호출 동시 시작
    func startMorningFlow() {
        guard phase == .idle else { return }

        // 상태 초기화
        apiReady = false
        signalEnded = false
        phase = .signalPlaying
        isLoading = true

        // 1. 시그널 음악 시작
        signalMusic.onSignalPhaseComplete = { [weak self] in
            Task { @MainActor [weak self] in
                self?.onSignalPhaseComplete()
            }
        }
        signalMusic.play()

        // 2. API 호출 병렬 시작
        Task {
            await fetchMorningOpening()
        }
    }

    // MARK: - API 호출

    private func fetchMorningOpening() async {
        guard let url = URL(string: "\(backendURL)/opening") else {
            phase = .error("잘못된 URL")
            isLoading = false
            return
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)

            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                phase = .error("서버 오류: \(code)")
                isLoading = false
                return
            }

            let decoder = JSONDecoder()
            let result = try decoder.decode(MorningOpeningResponse.self, from: data)

            morningData = result
            isLoading = false

            // base64 오디오 프리버퍼
            openingAudio.prepare(base64Audio: result.openingAudioBase64)
            apiReady = true

            print("[Coordinator] API 응답 수신, 오디오 프리버퍼 완료")

            // 시그널이 이미 끝났으면 즉시 오프닝 시작
            if signalEnded {
                startOpeningAudio()
            }

        } catch {
            print("[Coordinator] API 호출 실패: \(error)")
            phase = .error("네트워크 오류: \(error.localizedDescription)")
            isLoading = false
        }
    }

    // MARK: - 시그널 → 오프닝 전환

    /// 시그널 10초 구간 완료 콜백
    private func onSignalPhaseComplete() {
        signalEnded = true
        print("[Coordinator] 시그널 구간 완료")

        if apiReady {
            // API 이미 도착 → 바로 오프닝 시작
            startOpeningAudio()
        } else {
            // API 아직 안 옴 → 대기
            phase = .waitingForAPI
            print("[Coordinator] API 응답 대기 중...")
        }
    }

    /// 오프닝 오디오 재생 시작
    private func startOpeningAudio() {
        guard openingAudio.isReady else {
            print("[Coordinator] 오프닝 오디오 준비 안 됨")
            return
        }

        // 시그널 BGM 볼륨 더 낮추기 (보이스와 겹치므로)
        signalMusic.duckForVoice()

        // 오프닝 완료 콜백 설정
        openingAudio.onFinish = { [weak self] in
            Task { @MainActor [weak self] in
                self?.onOpeningFinished()
            }
        }

        // 약간의 간격 후 재생 (부드러운 전환)
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)  // 0.5초
            phase = .openingPlaying
            openingAudio.play()
            print("[Coordinator] 오프닝 오디오 재생 시작")
        }
    }

    // MARK: - 오프닝 스킵

    /// 시그널/오프닝 오디오를 건너뛰고 바로 뉴스 재생 시작
    func skipOpening() {
        guard phase == .signalPlaying || phase == .waitingForAPI || phase == .openingPlaying else { return }
        print("[Coordinator] 오프닝 스킵 요청")
        openingAudio.stop()
        signalMusic.restoreFromDuck()
        onOpeningFinished()
    }

    // MARK: - 오프닝 완료

    private func onOpeningFinished() {
        phase = .openingFinished
        signalMusic.restoreFromDuck()  // BGM 볼륨 복원
        print("[Coordinator] 오프닝 완료 → 뉴스 자동 재생 시작")

        // 키워드 프리페치 + 바로 전체 낭독 모드 시작 (모드 선택 스킵)
        Task {
            await fetchKeywords()
            selectMode(.fullNarration)
        }
    }

    // MARK: - 키워드 로드

    private func fetchKeywords() async {
        isKeywordsLoading = true

        // 유저 키워드 + 추천 카테고리 병렬 로드
        async let userKW = loadUserKeywords()
        async let recCats = loadRecommendedCategories()

        userKeywords = await userKW
        recommendedCategories = await recCats
        // flat 배열도 유지 (하위 호환)
        recommendedKeywords = recommendedCategories.flatMap { $0.keywords }
        isKeywordsLoading = false

        // 첫 로그인 (키워드 없음) → 자동으로 키워드 설정 화면 표시
        if userKeywords.isEmpty {
            if recommendedKeywords.isEmpty {
                recommendedKeywords = seedKeywords
                recommendedCategories = [KeywordCategoryInfo(name: "추천", keywords: seedKeywords)]
            }
            showKeywordSettings = true
            print("[Coordinator] 첫 로그인 감지 — 키워드 설정 화면 자동 표시")
        }

        print("[Coordinator] 키워드 로드 완료 — 내 키워드: \(userKeywords.count)개, 추천 카테고리: \(recommendedCategories.count)개, 추천 키워드: \(recommendedKeywords.count)개")
    }

    private func loadUserKeywords() async -> [String] {
        guard let userId = AuthManager.shared.userId else { return [] }
        do {
            return try await FirestoreService.shared.fetchUserKeywords(userId: userId)
        } catch {
            print("[Coordinator] 유저 키워드 로드 실패: \(error)")
            return []
        }
    }

    private func loadRecommendedCategories() async -> [KeywordCategoryInfo] {
        do {
            return try await FirestoreService.shared.fetchRecommendedKeywordsWithCategories()
        } catch {
            print("[Coordinator] 추천 키워드 카테고리 로드 실패: \(error)")
            return []
        }
    }

    /// 키워드 저장 (KeywordSelectionView에서 호출)
    func saveKeywords(_ keywords: [String]) {
        let previousKeywords = userKeywords
        userKeywords = keywords
        keywordSaveError = nil

        guard let userId = AuthManager.shared.userId else {
            userKeywords = previousKeywords
            keywordSaveError = "로그인이 필요합니다"
            print("[Coordinator] 키워드 저장 실패: 로그인 필요")
            return
        }

        Task {
            do {
                try await FirestoreService.shared.saveUserKeywords(userId: userId, keywords: keywords)
                keywordSaveError = nil
                print("[Coordinator] 키워드 저장 완료: \(keywords)")
            } catch {
                userKeywords = previousKeywords
                keywordSaveError = "저장 실패. 다시 시도해주세요."
                print("[Coordinator] 키워드 저장 실패: \(error)")
            }
        }
    }

    // MARK: - 모드 선택

    /// 사용자가 모드를 선택했을 때 호출
    func selectMode(_ mode: BriefingMode) {
        selectedMode = mode

        switch mode {
        case .fullNarration:
            print("[Coordinator] 모드 선택: A — 음악 + 전체 기사 낭독 (15~20분)")
        case .shortSummary:
            print("[Coordinator] 모드 선택: B — 음악 + 짧은 요약 (7~10분)")
        }

        // 플레이리스트 API 호출
        Task {
            await fetchPlaylist(for: mode)
        }
    }

    // MARK: - 플레이리스트 API 호출

    private func fetchPlaylist(for mode: BriefingMode) async {
        let endpoint = mode == .fullNarration ? "playlist/full" : "playlist/summary"

        // 키워드가 있으면 쿼리 파라미터 추가
        var urlString = "\(backendURL)/\(endpoint)"
        if !userKeywords.isEmpty {
            let joined = userKeywords.joined(separator: ",")
            if let encoded = joined.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                urlString += "?keywords=\(encoded)"
            }
        }

        guard let url = URL(string: urlString) else {
            print("[Coordinator] 플레이리스트 URL 오류")
            signalMusic.fadeOutAndStop()
            phase = .idle
            return
        }

        isPlaylistLoading = true
        print("[Coordinator] 플레이리스트 요청 시작: \(endpoint)")

        do {
            // 플레이리스트 생성은 GPT 스크립트 + TTS로 수 분 소요 → 전용 세션 사용
            let (data, response) = try await playlistSession.data(from: url)

            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                // 응답 본문에서 에러 상세 추출
                let detail = String(data: data, encoding: .utf8) ?? "알 수 없는 오류"
                print("[Coordinator] 플레이리스트 서버 오류: \(code) — \(detail)")
                isPlaylistLoading = false
                signalMusic.fadeOutAndStop()
                phase = .error("서버 오류 (\(code)). 잠시 후 다시 시도해주세요.")
                return
            }

            let decoder = JSONDecoder()
            let playlist = try decoder.decode(PlaylistResponse.self, from: data)
            playlistData = playlist

            // ── 응답 구조 로깅 ──
            print("[Coordinator] ✅ 플레이리스트 수신 완료")
            print("  mode: \(playlist.mode)")
            print("  total_items: \(playlist.totalItems)")
            print("  estimated_minutes: \(playlist.estimatedMinutes)")
            for (i, item) in playlist.items.enumerated() {
                if item.type == "narration" {
                    let audioSize = item.audioBase64.count
                    print("  [\(i)] narration — \(item.keyword) | \(item.title) | script: \(item.script.prefix(40))… | audio: \(audioSize)chars | ~\(item.durationEstimate)s")
                } else {
                    print("  [\(i)] music_break (after article \(item.afterIndex ?? -1))")
                }
            }

            isPlaylistLoading = false

            // 시그널 음악 페이드아웃 → 재생 엔진 시작
            signalMusic.fadeOutAndStop()

            // 플레이리스트 엔진으로 재생 시작
            // Apple Music 플레이리스트가 선택되어 있으면 전달, 없으면 낭독만
            if let musicPID = playlistEngine.music.selectedPlaylistID {
                await playlistEngine.start(playlist: playlist, musicPlaylistID: musicPID)
            } else {
                await playlistEngine.startNarrationOnly(playlist: playlist)
            }

            // 팟캐스트 스타일 재생 UI 표시
            phase = .playingPlaylist

        } catch {
            print("[Coordinator] 플레이리스트 요청 실패: \(error)")
            isPlaylistLoading = false
            signalMusic.fadeOutAndStop()
            phase = .error("플레이리스트 로드 실패")
        }
    }

    // MARK: - 정지

    func stop() {
        signalMusic.stop()
        openingAudio.stop()
        playlistEngine.stopAll()
        phase = .idle
        apiReady = false
        signalEnded = false
        morningData = nil
        selectedMode = nil
        playlistData = nil
        isLoading = false
        isPlaylistLoading = false
    }
}
