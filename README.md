# 📰 뉴스 브리핑 앱 (News Briefing App)

관심 분야의 뉴스를 자동 수집 → AI 요약 → 노트 정리 → iPhone TTS로 읽어주는 앱

## 아키텍처

```
┌─────────────────┐     ┌──────────────────────┐     ┌─────────────────┐
│  로컬 워커       │     │  Google Cloud Run     │     │  iPhone 앱      │
│  (Mac Mini)      │────▶│  (REST API)           │◀────│  (SwiftUI)      │
│                  │     │                       │     │                 │
│ • 네이버 뉴스 API │     │ • FastAPI             │     │ • 노트 목록/상세 │
│ • Ollama 요약    │     │ • Firestore 연동      │     │ • TTS 재생      │
│ • Firestore 업로드│     │ • 인증 (API Key)      │     │ • 분야별 필터   │
│ • cron 스케줄링   │     │                       │     │ • 푸시 알림     │
└─────────────────┘     └──────────────────────┘     └─────────────────┘
```

## 기술 스택

| 구성 요소 | 기술 |
|-----------|------|
| 뉴스 수집 | 네이버 검색 API (뉴스) |
| AI 요약 | Ollama (llama3.1 또는 gemma2) |
| 백엔드 API | Python FastAPI on Cloud Run |
| 데이터베이스 | Google Firestore |
| iOS 앱 | SwiftUI + AVSpeechSynthesizer |
| 로컬 워커 | Python + cron |

## 디렉토리 구조

```
news-briefing-app/
├── backend/          # Cloud Run API 서버
│   ├── main.py       # FastAPI 앱
│   ├── models.py     # Pydantic 모델
│   ├── firestore_client.py  # Firestore 연동
│   ├── requirements.txt
│   └── Dockerfile
├── worker/           # 로컬 뉴스 수집 워커
│   ├── collector.py  # 네이버 뉴스 수집
│   ├── summarizer.py # Ollama 요약
│   ├── uploader.py   # Firestore 업로드
│   ├── main.py       # 워커 메인 (스케줄러)
│   ├── config.yaml   # 관심 분야/키워드 설정
│   └── requirements.txt
└── ios/              # iPhone 앱
    └── NewsBriefing/ # Xcode 프로젝트
```

## 데이터 흐름

1. **워커** (매 2시간 cron) → 네이버 뉴스 API로 키워드별 뉴스 수집
2. **워커** → Ollama로 각 기사 요약 + 분야별 브리핑 노트 생성
3. **워커** → Firestore에 노트 저장
4. **Cloud Run API** → iPhone 앱에서 요청 시 Firestore 데이터 조회/반환
5. **iPhone 앱** → 노트 표시 + AVSpeechSynthesizer로 TTS 재생

## 설정 방법

### 1. 네이버 API 키 발급
- https://developers.naver.com 에서 애플리케이션 등록
- 검색 API (뉴스 검색) 활성화
- Client ID / Client Secret 메모

### 2. Firebase 프로젝트 설정
- Firebase Console에서 프로젝트 생성
- Firestore Database 생성 (아시아 리전 추천)
- 서비스 계정 키 JSON 다운로드

### 3. Ollama 설치
```bash
# Mac에서
brew install ollama
ollama pull llama3.1:8b   # 또는 gemma2:9b
```

### 4. Cloud Run 배포
```bash
cd backend
gcloud run deploy news-briefing-api \
  --source . \
  --region asia-northeast3 \
  --allow-unauthenticated
```
