#!/bin/bash
# ──────────────────────────────────────────────
# 아침 뉴스 브리핑 재생
#
# 재생 트리거는 AI_chatbot(카메라 출근 인식)이 담당한다.
# 그쪽 프로그램에서 이 스크립트를 호출하기만 하면 된다:
#   /Users/sangbaekim/Project/Lab1/News_show/worker/play_briefing.sh
#
# 동작:
#   1) 시그널 징글(roum_signal.mp3) 재생
#   2) 새벽에 미리 렌더링된 오늘의 브리핑 음성(latest.aiff) 재생
#   - 오늘 음성이 없으면 say(유나)로 안내 멘트 즉석 재생
# ──────────────────────────────────────────────
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BRIEFING_DIR="$SCRIPT_DIR/briefing"
# 짧은 시그널 인트로(5초, 페이드아웃). 없으면 원본 풀트랙 대신 앞부분만.
JINGLE="$SCRIPT_DIR/assets/signal_intro.m4a"
FULL_SIGNAL="$PROJECT_DIR/roum_signal.mp3"
INTRO_SECONDS=7.5
VOICE="Yuna (Premium)"

# 중복 재생 방지: 이미 브리핑 재생 중이면 종료
if pgrep -f "afplay.*briefing" > /dev/null 2>&1; then
    echo ">>> 이미 브리핑이 재생 중입니다. 중복 실행 방지."
    exit 0
fi

LATEST_AUDIO="$BRIEFING_DIR/latest.aiff"
TODAY_AUDIO="$BRIEFING_DIR/briefing_$(date '+%Y%m%d').aiff"

# 오늘자 파일 우선, 없으면 latest
if [ -f "$TODAY_AUDIO" ]; then
    AUDIO="$TODAY_AUDIO"
elif [ -f "$LATEST_AUDIO" ]; then
    AUDIO="$LATEST_AUDIO"
else
    AUDIO=""
fi

# 1) 시그널 인트로 (짧게)
if [ -f "$JINGLE" ]; then
    afplay "$JINGLE" 2>/dev/null || true
elif [ -f "$FULL_SIGNAL" ]; then
    # 인트로 파일이 없으면 풀트랙을 앞 INTRO_SECONDS 초만 재생 후 정지
    afplay "$FULL_SIGNAL" 2>/dev/null &
    JPID=$!
    sleep "$INTRO_SECONDS"
    kill "$JPID" 2>/dev/null || true
fi

# 2) 브리핑 본문
if [ -n "$AUDIO" ]; then
    echo ">>> 브리핑 재생: $AUDIO"
    afplay "$AUDIO"
else
    echo ">>> 오늘 브리핑 음성이 없습니다. 안내 멘트 재생."
    say -v "$VOICE" "안녕하세요. 오늘의 뉴스 브리핑이 아직 준비되지 않았습니다."
fi
