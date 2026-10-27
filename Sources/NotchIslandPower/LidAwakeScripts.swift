import Foundation
import NotchIslandCore

/// 관리자 권한 문자열의 유일한 가변 입력은 clamp 한 Int 분 값이다.
/// 경로·프로그램·예약 본문은 이 파일의 고정 상수이며 외부 출력/설정을 코드로 보간하지 않는다.
enum LidAwakeScripts {
    static let pidFile = "/var/run/com.mighty.notch-island.lid-awake.pid"
    static let lockDirectory = "/var/run/com.mighty.notch-island.lid-awake.lock"
    static let marker = "notch-island-lid-awake-timer"

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptQuote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    static func authorized(_ shell: String) -> String {
        "do shell script " + appleScriptQuote(shell) + " with administrator privileges"
    }

    // 예약 본문은 한 줄로 만들어 ps 의 줄바꿈 표시가 동일성 판정을 바꾸지 않게 한다.
    private static func compact(_ source: String) -> String {
        source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
    }

    private static let environment = compact("""
        PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; umask 077;
        pidfile=\(shellQuote(pidFile)); lockdir=\(shellQuote(lockDirectory));
        acquire_lock() {
            attempt=0;
            while ! /bin/mkdir "$lockdir" 2>/dev/null; do
                attempt=$((attempt + 1)); [ "$attempt" -lt 50 ] || return 1; /bin/sleep 0.1;
            done;
        };
        valid_pidfile() {
            [ ! -L "$pidfile" ] && [ -f "$pidfile" ] &&
            [ "$(/usr/bin/stat -f '%u' "$pidfile")" = 0 ];
        };
        """)

    static let timerScript = compact("""
        \(environment)
        case "$1" in ''|*[!0-9]*) exit 1;; esac;
        [ "$1" -ge 5 ] && [ "$1" -le 480 ] || exit 1;
        seconds=$(($1 * 60)); sleeper=;
        stop_sleeper() {
            if [ -n "$sleeper" ] &&
               [ "$(/bin/ps -p "$sleeper" -o ppid= | /usr/bin/tr -d '[:space:]')" = "$$" ] &&
               [ "$(/bin/ps -ww -p "$sleeper" -o command=)" = "/bin/sleep $seconds" ]; then
                /bin/kill -TERM "$sleeper" 2>/dev/null || :;
            fi;
        };
        trap 'stop_sleeper; exit 0' TERM INT;
        /bin/sleep "$seconds" & sleeper=$!;
        wait "$sleeper" || exit 1; sleeper=;
        if ! acquire_lock; then /usr/bin/pmset -a disablesleep 0; exit 1; fi;
        trap '/bin/rmdir "$lockdir" 2>/dev/null' EXIT;
        valid_pidfile || exit 1;
        [ "$(/bin/cat "$pidfile")" = "$$" ] || exit 0;
        /usr/bin/pmset -a disablesleep 0 || exit 1;
        /bin/rm -f "$pidfile";
        """)

    private static let prelude = compact("""
        \(environment)
        [ "$(/usr/bin/id -u)" = 0 ] || exit 1;
        acquire_lock || exit 1;
        trap '/bin/rmdir "$lockdir" 2>/dev/null' EXIT;
        if [ -L "$pidfile" ]; then exit 1; fi;
        if [ -e "$pidfile" ]; then valid_pidfile || exit 1; fi;
        timer_script=\(shellQuote(timerScript));
        timer_matches() {
            owner=$(/bin/ps -p "$1" -o uid= | /usr/bin/tr -d '[:space:]');
            [ "$owner" = 0 ] || return 1;
            command=$(/bin/ps -ww -p "$1" -o command=) || return 1;
            expected="/bin/sh -c $timer_script \(marker) ";
            case "$command" in "$expected"*) duration=${command#"$expected"};; *) return 1;; esac;
            case "$duration" in ''|*[!0-9]*) return 1;; esac;
            [ "$duration" -ge 5 ] && [ "$duration" -le 480 ];
        };
        cancel_timer() {
            [ -e "$pidfile" ] || return 0;
            valid_pidfile || return 1;
            pid=$(/bin/cat "$pidfile") || return 1;
            case "$pid" in ''|*[!0-9]*) return 1;; esac;
            [ "$pid" -gt 1 ] || return 1;
            if /bin/kill -0 "$pid" 2>/dev/null; then
                timer_matches "$pid" || return 1;
                /bin/kill -TERM "$pid" || return 1;
            fi;
            /bin/rm -f "$pidfile";
        };
        """)

    static func enable(minutes: Int) -> String {
        let minutes = LidAwakePolicy.clamp(minutes: minutes)
        // TN2065: 백그라운드 프로세스가 stdout/stderr 를 물고 있으면 do shell script 가 기다린다.
        // nohup 은 관리자 권한 do shell script 안에서 "can't detach from console" 로 실패한다(2026-10-27 실측).
        // 그래서 trap '' HUP(SIGHUP 무시, 자식 상속) + & + 세 표준 스트림 /dev/null 연결로 인증 호출과 앱 수명에서 분리한다.
        // https://developer.apple.com/library/archive/technotes/tn2065/_index.html
        return prelude + " " + compact("""
            /usr/bin/pmset -a disablesleep 0 || exit 1;
            cancel_timer || exit 1;
            trap '' HUP; /bin/sh -c "$timer_script" \(marker) \(minutes) </dev/null >/dev/null 2>&1 &
            timer_pid=$!;
            printf '%s\\n' "$timer_pid" > "$pidfile" || exit 1;
            ready=0; attempt=0;
            while [ "$attempt" -lt 20 ]; do
                if timer_matches "$timer_pid"; then ready=1; break; fi;
                attempt=$((attempt + 1)); /bin/sleep 0.1;
            done;
            [ "$ready" = 1 ] || exit 1;
            /usr/bin/pmset -a disablesleep 1 || {
                /usr/bin/pmset -a disablesleep 0; cancel_timer; exit 1;
            };
            """)
    }

    /// 설정을 먼저 끈다. 이 쓰기가 실패하면 cancel_timer 에 도달하지 않아 예약이 남는다.
    static let disable = prelude + " /usr/bin/pmset -a disablesleep 0 || exit 1; cancel_timer || exit 1;"
}
