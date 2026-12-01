#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source ./sb.sh

w=$(mktemp -d)
trap 'rm -rf -- "$w"' EXIT
C=$w/config.json
export PYTHONUTF8=1 NO_COLOR=1
cat > "$C" <<'JSON'
{
  "inbounds": [
    {"type":"mixed","tag":"edge.[x]\\A"},
    {"type":"mixed","tag":"edge.[x]\\A-backup"},
    {"type":"http"}
  ],
  "outbounds": [
    {"type":"direct","tag":"edge.[x]\\A"},
    {"type":"direct","tag":"edge.[x]\\A-backup"}
  ]
}
JSON

cat > "$w/messages" <<'LOG'
INFO[0000] sing-box started
INFO[0000] [123 0ms] inbound/mixed[edge.[x]\A]: opening
INFO [1234 0ms] inbound/mixed[edge.[x]\A-backup]: similar tag
DEBUG [123 0ms] router: route via direct
DEBUG [55 0ms] router: mentions inbound/mixed[edge.[x]\A]: text only
+0800 2026-12-01 10:00:00 INFO [123 1ms] outbound/direct[edge.[x]\A]: dialing
ERROR [1234 1ms] connection: unrelated request
ERROR [123 2ms] connection: failed
INFO [54 0ms] inbound/http[edge.[x]\A]: wrong protocol
INFO outbound/direct[edge.[x]\A]: outbound without ID
ERROR [123 0ms] connection: different service invocation
ERROR [123 0ms] connection: different PID
ERROR [123 0ms] connection: different boot
WARN inbound/mixed[edge.[x]\A]: inbound without ID
INFO [70 0ms] inbound/mixed[edge.[x]\A-backup]: before selected outbound
DEBUG [70 0ms] router: match route
INFO [70 1ms] outbound/direct[edge.[x]\A]: another request
INFO [80 0ms] outbound/direct[edge.[x]\A-backup]: similar outbound tag
INFO [77 1ms] inbound/mixed[EDGE.[x]\A]: different case
ERROR connection: body contains [123 2ms] inbound/mixed[edge.[x]\A]: text only
LOG
python3 -c '
import json
import sys

for index, line in enumerate(sys.stdin):
    message = line.rstrip("\n")
    if index == 5:
        message = message.replace("INFO", "\033[36mINFO\033[0m", 1)
        message = message.replace("123", "\033[38;5;57m123\033[0m", 1)
        message = list(message.encode("utf-8"))
    print(json.dumps(dict(
        MESSAGE=message,
        _BOOT_ID="boot-2" if index == 12 else "boot-1",
        _SYSTEMD_INVOCATION_ID="invocation-2" if index == 10 else "invocation-1",
        _PID="11" if index == 11 else "10",
    )))
' < "$w/messages" > "$w/journal"
sed "6{s/INFO/$(printf '\033[36m')INFO$(printf '\033[0m')/;s/123/$(printf '\033[38;5;57m')123$(printf '\033[0m')/;}" \
 "$w/messages" > "$w/colored"

journalctl(){
 case "$*" in
  '-u sing-box -n 30 -f --no-pager -o cat') cat "$w/colored";;
  '-u sing-box -n 30 -f --no-pager --all -o json --output-fields=MESSAGE,_SYSTEMD_INVOCATION_ID,_PID') cat "$w/journal";;
  *) printf 'Unexpected journalctl arguments: %s\n' "$*" >&2; return 1;;
 esac
}

dispatch logs > "$w/total"
diff -u "$w/colored" "$w/total"
dispatch 07 > "$w/legacy"
diff -u "$w/total" "$w/legacy"

logs_live 'inbound/mixed[edge.[x]\A]' > "$w/inbound"
sed -n '2p;4p;6p;8p;14p' "$w/colored" > "$w/expected"
diff -u "$w/expected" "$w/inbound"
logs_live 'outbound/direct[edge.[x]\A]' > "$w/outbound"
sed -n '2p;4p;6p;8p;10p;15p;16p;17p' "$w/colored" > "$w/expected"
diff -u "$w/expected" "$w/outbound"

# Check the normal menu entry point and both maintenance dispatches without writing system files.
edit(){ [[ $* == '--arg l warn .log.level=$l' ]] && echo 'log level applied'; }
limit_logs(){ echo 'original capacity action'; }
main_choice 16 > "$w/menu" 2> "$w/choices" \
 <<< $'01\n02\n01\n00\n03\n01\n00\n04\nwarn\n\n05\n\n00'
grep -Fqx '总日志 · 按 Ctrl+C 返回' "$w/menu"
grep -Fqx '入站日志 · edge.[x]\A (mixed) · 按 Ctrl+C 返回' "$w/menu"
grep -Fqx '出站日志 · edge.[x]\A (direct) · 按 Ctrl+C 返回' "$w/menu"
grep -Fqx 'log level applied' "$w/menu"
grep -Fqx 'original capacity action' "$w/menu"
grep -Fq $'edge.[x]\\A\tmixed' "$w/choices"
grep -Fq $'edge.[x]\\A\tdirect' "$w/choices"

C=$w/empty.json
printf '{}\n' > "$C"
main_choice 16 > "$w/empty-menu" 2> "$w/empty-choices" <<< $'03\n\n00'
grep -Fq '没有可选的出站节点' "$w/empty-choices"
echo '[PASS] total and node logs, exact matches, correlation, colors and maintenance'

if [[ $(uname -s) == Linux ]]; then
 # A real terminal sends Ctrl+C to the foreground process group.
 cat > "$w/journalctl" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$$" > "$FOLLOW_PID"
case $* in
 *'-o cat') echo follow-ready;;
 *'-o json'*) echo '{"MESSAGE":"INFO outbound/direct[direct]: follow-ready"}';;
 *) exit 1;;
esac
exec sleep 30
FAKE
 chmod +x "$w/journalctl"
 printf '%s\n' '{"outbounds":[{"type":"direct","tag":"direct"}]}' > "$w/pty-config"
 PATH="$w:$PATH" FOLLOW_PID="$w/pid" TEST_CONFIG="$w/pty-config" python3 - <<'PY'
import os
import pty
import select
import signal
import time
from pathlib import Path

pid, terminal = pty.fork()
if pid == 0:
    os.execlp(
        "bash", "bash", "-c",
        'source ./sb.sh; C=$TEST_CONFIG; main_choice 16; echo menu-finished',
    )

received = b""

def expect(text):
    global received
    marker = text.encode()
    deadline = time.monotonic() + 8
    while marker not in received:
        remaining = max(0, deadline - time.monotonic())
        if not select.select([terminal], [], [], remaining)[0]:
            raise AssertionError(f"Timed out waiting for {text!r}: {received!r}")
        received += os.read(terminal, 65536)
    received = received.split(marker, 1)[1]

def interrupt_follower(return_prompt):
    expect("follow-ready")
    follower = int(Path(os.environ["FOLLOW_PID"]).read_text())
    os.write(terminal, b"\x03")
    expect(return_prompt)
    assert not Path(f"/proc/{follower}").exists(), "journal follower survived Ctrl+C"

try:
    expect("请选择操作：")
    os.write(terminal, b"01\n")
    interrupt_follower("请选择操作：")
    os.write(terminal, b"03\n")
    expect("请选择节点（编号或名称）")
    os.write(terminal, b"01\n")
    interrupt_follower("请选择节点（编号或名称）")
    os.write(terminal, b"00\n")
    expect("请选择操作：")
    os.write(terminal, b"00\n")
    expect("menu-finished")
finally:
    os.close(terminal)
    if os.waitpid(pid, os.WNOHANG)[0] == 0:
        os.kill(pid, signal.SIGTERM)
        os.waitpid(pid, 0)

print("[PASS] Ctrl+C returns to the parent menu and stops the journal follower")
PY
fi
