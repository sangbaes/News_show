# AI_chatbot 작업 프롬프트 — 출근 인식 시 아침 뉴스 브리핑 자동 재생

아래 내용을 `/Users/sangbaekim/Project/Lab1/AI_chatbot` 에서 실행하는 Claude Code 세션에 그대로 붙여넣어 사용하세요.

---

## 배경

옆 프로젝트 **News_show**가 매일 새벽 05:00(cron)에 그날의 아침 뉴스 브리핑 음성을 미리 만들어 둔다.
재생은 **트리거만 있으면 되는 상태**로, 아래 한 줄만 실행하면 "7.5초 시그널 → 유나(Premium) 음성 브리핑(약 2분)"이 스피커로 재생된다:

```bash
/Users/sangbaekim/Project/Lab1/News_show/worker/play_briefing.sh
```

- 이 스크립트는 순차 재생(afplay)이며 자체적으로 **중복 재생 방지 가드**(이미 브리핑 재생 중이면 즉시 종료)를 가진다.
- 오늘자 음성이 없으면 안내 멘트를 say로 대신 재생하므로, 그냥 호출만 하면 된다.

## 목표

이 프로젝트(`vision/greeter.py`)가 **등록된 사용자(사무실 주인)의 얼굴을 아침에 처음 인식**했을 때 —
즉 "출근"으로 판단되는 순간 — **약 60초 뒤에 위 `play_briefing.sh`를 1회 호출**해 뉴스 브리핑이 자동으로 나오게 한다.

## 현재 구조 (확인된 사실)

- `vision/greeter.py`가 얼굴 인식 인사 데몬. cron(`cron_guard.sh` → `greet.sh ensure`)이 08~22시에 살아있도록 유지하며, 죽지 않으면 **같은 프로세스가 계속 실행**된다(매분 재시작 아님).
- 등록자 인식 시 `play_greeting(name, voice)`가 호출된다. 같은 대상 재인사 쿨다운은 `GREET_COOLDOWN = 3600`초(1시간).
- 인사 오디오는 재생 큐(`_enqueue_play`)로 겹치지 않게 하나씩 재생된다.
- 손들기 등 이벤트는 **트리거 파일 남기기 + `notify_voice_daemon()`** 패턴으로 다른 컴포넌트에 넘기는 선례가 있다 — 뉴스 트리거도 이 "비침습적" 스타일을 따를 것.
- 등록 얼굴/이름은 `vision/faces/` 에 있고, 인사 문구는 `GREET_KNOWN_FORMAT = "{name}님 안녕하세요"`.

## 요구사항

1. **트리거 시점**: 등록된 주인(owner)이 인식되어 인사가 나가는 시점. 낯선 얼굴/미등록 인사에는 트리거하지 않는다. (특정 등록자만 대상으로 하려면 이름을 상수로 지정 가능하게.)
2. **지연**: 인식 후 기본 **60초** 뒤 재생. 상수/설정값으로 조정 가능하게.
3. **하루 1회만**: 그날 이미 재생했으면 다시 트리거하지 않는다. **반드시 파일 기반 마커**로 판단할 것(예: `vision/.briefing_played_YYYYMMDD` 또는 상태파일에 날짜 기록). 데몬이 종일 떠 있지만, 재시작·크래시에도 하루 1회가 보장되어야 하므로 인메모리 변수만으로는 불가.
4. **아침 시간대 한정**: 출근 아침에만(예: 06:00~11:00 사이 첫 인식). 그 외 시간대의 등록자 인식에는 트리거하지 않는다. 시간창은 상수로.
5. **비침습/비블로킹**: greeter의 인식 루프나 인사 재생을 절대 막지 않는다. 지연 60초와 브리핑 재생(약 2분)은 **별도 스레드/백그라운드 프로세스(fire-and-forget)** 로 처리한다.
6. **기존 인사 동작을 깨지 않는다.** 뉴스 트리거는 순수 추가 기능.
7. **on/off 스위치**: 상단 상수(예: `BRIEFING_ENABLED = True`)로 켜고 끌 수 있게.

## 구현 가이드 (권장)

- `greeter.py` 상단에 설정 상수 추가:
  ```python
  BRIEFING_ENABLED = True
  BRIEFING_SCRIPT = "/Users/sangbaekim/Project/Lab1/News_show/worker/play_briefing.sh"
  BRIEFING_DELAY_SEC = 60
  BRIEFING_WINDOW = (6, 11)          # 06:00~11:00 사이 첫 인식만
  BRIEFING_OWNER = None              # None이면 아무 등록자, 이름 지정 시 그 사람만
  BRIEFING_MARKER_DIR = HERE         # 날짜 마커 파일 위치
  ```
- 등록자 인식→인사 경로(`play_greeting` 호출 지점 근처)에 `maybe_trigger_briefing(name)` 한 줄 추가.
- `maybe_trigger_briefing(name)`:
  1. `BRIEFING_ENABLED` 확인, `BRIEFING_OWNER` 지정 시 이름 일치 확인.
  2. 현재 시각이 `BRIEFING_WINDOW` 안인지 확인.
  3. 오늘 날짜 마커 파일 존재 → 이미 재생함, 그냥 리턴.
  4. **마커 파일을 먼저 생성**(경쟁 방지)한 뒤, 데몬 스레드 하나 띄워: `time.sleep(BRIEFING_DELAY_SEC)` → `subprocess.Popen([BRIEFING_SCRIPT])` (fire-and-forget, 출력 무시).
  5. 예외는 로깅만 하고 greeter 흐름에 영향 주지 않기.
- 마커는 하루 지나면 자연히 파일명이 바뀌므로 오래된 마커는 방치해도 무방(원하면 청소 로직 추가).

## 엣지 케이스

- 데몬이 재생 지연 60초 사이에 재시작되면 예약 스레드는 사라지지만 마커는 남는다 → 그날은 재생 안 됨. 허용 가능(하루 1회 보장이 우선). 더 견고히 하려면 마커에 "예약함/재생함" 상태를 나눠도 되지만 과설계는 지양.
- 브리핑 재생 중 사용자가 여러 번 인식돼도 `play_briefing.sh`의 자체 중복 가드 + 날짜 마커로 이중 안전.
- News_show 음성이 아직 생성 전(아주 이른 시각)이면 스크립트가 안내 멘트를 대신 재생함 — 별도 처리 불필요.

## 테스트 방법

1. 수동 확인: `maybe_trigger_briefing`를 시간창·마커 우회하도록 임시 호출하거나, 아래로 재생 경로만 검증
   ```bash
   /Users/sangbaekim/Project/Lab1/News_show/worker/play_briefing.sh
   ```
2. 마커 로직: 마커 파일을 지웠다/두었다 하며 1회성 동작 확인.
3. 실제: 아침 시간대에 카메라 앞에 서서 인사가 나간 뒤 ~60초 후 브리핑이 나오는지 확인. `vision/greeter.log`에 트리거 로그가 남도록 `log.info(...)` 추가.

## 산출물

- `vision/greeter.py` 수정(설정 상수 + `maybe_trigger_briefing` + 호출 1줄 + 로깅).
- 동작/설정을 `vision/README.md` 또는 `DEV_NOTES.md`에 간단히 기록.
- 기존 인사 기능 회귀 없음 확인.
