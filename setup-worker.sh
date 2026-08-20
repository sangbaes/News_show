#!/bin/bash
# 로컬 워커 설치 및 실행 스크립트

set -e

WORKER_DIR="$(cd "$(dirname "$0")/worker" && pwd)"

echo "📦 워커 의존성 설치..."
cd "$WORKER_DIR"
pip install -r requirements.txt

echo ""
echo "⚙️  설정 확인:"
echo "  1. config.yaml에서 네이버 API 키를 입력하세요"
echo "  2. Firestore 서비스 계정 JSON을 worker/ 폴더에 넣어주세요"
echo "  3. Ollama가 실행 중인지 확인: ollama serve"
echo ""

# 테스트 실행
read -p "테스트 실행 하시겠습니까? (y/n) " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    python main.py --once
fi

echo ""
echo "──────────────────────────────────────"
echo "🔄 백그라운드 데몬으로 실행하려면:"
echo ""
echo "  # macOS launchd (추천)"
echo "  아래 plist 파일을 ~/Library/LaunchAgents/에 복사 후:"
echo "  launchctl load ~/Library/LaunchAgents/com.newsbriefing.worker.plist"
echo ""
echo "  # 또는 간단히:"
echo "  nohup python main.py > worker.log 2>&1 &"
echo "──────────────────────────────────────"

# launchd plist 생성
cat > com.newsbriefing.worker.plist << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.newsbriefing.worker</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/python3</string>
        <string>${WORKER_DIR}/main.py</string>
    </array>
    <key>WorkingDirectory</key>
    <string>${WORKER_DIR}</string>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>${WORKER_DIR}/worker.log</string>
    <key>StandardErrorPath</key>
    <string>${WORKER_DIR}/worker_error.log</string>
</dict>
</plist>
EOF

echo "✅ launchd plist 생성: com.newsbriefing.worker.plist"
