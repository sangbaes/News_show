#!/bin/bash
# ──────────────────────────────────────────────
# 뉴스 워커 실행 스크립트 (서버용)
#
# 사용법:
#   ./run.sh              # 데몬 모드 (매일 05:00 자동 실행)
#   ./run.sh --once       # 1회 실행 후 종료
#   ./run.sh --install    # crontab에 매일 05:00 등록
#   ./run.sh --status     # 워커 상태 확인
#   ./run.sh --stop       # 실행 중인 워커 중지
# ──────────────────────────────────────────────

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
VENV_DIR="$SCRIPT_DIR/.venv"
PID_FILE="$SCRIPT_DIR/worker.pid"
LOG_DIR="$SCRIPT_DIR/logs"

mkdir -p "$LOG_DIR"

# ── 가상환경 자동 설정 ──
setup_venv() {
    if [ ! -d "$VENV_DIR" ]; then
        echo ">>> Python 가상환경 생성..."
        python3 -m venv "$VENV_DIR"
    fi
    source "$VENV_DIR/bin/activate"

    # 의존성 설치 (requirements.txt 변경 시에만)
    local marker="$VENV_DIR/.installed"
    if [ ! -f "$marker" ] || [ "$SCRIPT_DIR/requirements.txt" -nt "$marker" ]; then
        echo ">>> 의존성 설치..."
        pip install -q -r "$SCRIPT_DIR/requirements.txt"
        touch "$marker"
    fi
}

# ── Ollama 확인 ──
check_ollama() {
    if ! curl -s http://localhost:11434/api/tags > /dev/null 2>&1; then
        echo "⚠️  Ollama 서버가 실행 중이 아닙니다."
        echo "   ollama serve 를 먼저 실행하세요."
        exit 1
    fi
}

# ── 1회 실행 ──
run_once() {
    setup_venv
    check_ollama
    echo ">>> 워커 1회 실행 ($(date '+%Y-%m-%d %H:%M'))"
    cd "$SCRIPT_DIR"
    python main.py --once
}

# ── 데몬 실행 ──
run_daemon() {
    # 이미 실행 중인지 확인
    if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
        echo "⚠️  워커가 이미 실행 중입니다 (PID: $(cat "$PID_FILE"))"
        exit 1
    fi

    setup_venv
    check_ollama

    echo ">>> 워커 데몬 시작 (매일 05:00 실행)"
    cd "$SCRIPT_DIR"
    nohup python main.py >> "$LOG_DIR/daemon.log" 2>&1 &
    echo $! > "$PID_FILE"
    echo "    PID: $(cat "$PID_FILE")"
    echo "    로그: $LOG_DIR/daemon.log"
    echo "    중지: ./run.sh --stop"
}

# ── crontab 등록 (매일 05:00) ──
install_cron() {
    local cron_cmd="0 5 * * * cd $SCRIPT_DIR && $SCRIPT_DIR/run.sh --once >> $LOG_DIR/cron.log 2>&1"
    local existing
    existing=$(crontab -l 2>/dev/null || true)

    if echo "$existing" | grep -q "run.sh --once"; then
        echo "⚠️  이미 crontab에 등록되어 있습니다."
        echo "$existing" | grep "run.sh"
        return
    fi

    (echo "$existing"; echo "$cron_cmd") | crontab -
    echo "✅ crontab 등록 완료 (매일 05:00)"
    echo "   $cron_cmd"
    echo ""
    echo "   확인: crontab -l"
    echo "   삭제: crontab -e 에서 해당 줄 제거"
}

# ── 상태 확인 ──
show_status() {
    echo "=== 뉴스 워커 상태 ==="

    # 프로세스
    if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
        echo "  데몬: 실행 중 (PID: $(cat "$PID_FILE"))"
    else
        echo "  데몬: 중지됨"
        [ -f "$PID_FILE" ] && rm "$PID_FILE"
    fi

    # crontab
    if crontab -l 2>/dev/null | grep -q "run.sh"; then
        echo "  cron: 등록됨"
        crontab -l 2>/dev/null | grep "run.sh" | sed 's/^/        /'
    else
        echo "  cron: 미등록"
    fi

    # Ollama
    if curl -s http://localhost:11434/api/tags > /dev/null 2>&1; then
        echo "  Ollama: 실행 중"
    else
        echo "  Ollama: 중지됨"
    fi

    # 최근 로그
    local latest_log
    latest_log=$(ls -t "$LOG_DIR"/worker_*.log 2>/dev/null | head -1)
    if [ -n "$latest_log" ]; then
        echo ""
        echo "=== 최근 로그 (마지막 5줄) ==="
        tail -5 "$latest_log"
    fi
}

# ── 중지 ──
stop_daemon() {
    if [ -f "$PID_FILE" ]; then
        local pid
        pid=$(cat "$PID_FILE")
        if kill -0 "$pid" 2>/dev/null; then
            kill "$pid"
            echo "✅ 워커 중지 (PID: $pid)"
        else
            echo "  프로세스가 이미 종료됨"
        fi
        rm -f "$PID_FILE"
    else
        echo "  실행 중인 워커 없음"
    fi
}

# ── 메인 ──
case "${1:-}" in
    --once)    run_once ;;
    --install) install_cron ;;
    --status)  show_status ;;
    --stop)    stop_daemon ;;
    --help|-h)
        head -10 "$0" | tail -8
        ;;
    *)         run_daemon ;;
esac
