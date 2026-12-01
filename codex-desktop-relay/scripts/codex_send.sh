#!/bin/zsh
# 给 Codex 桌面端发消息（Mac）：用 codex:// 深链接把消息预填进输入框，再模拟回车发出。
# 用法：
#   codex_send.sh send [-t 会话ID] "消息"   # 不带 -t 开新会话（落在桌面端当前选中的项目）；打印会话 ID
#   codex_send.sh wait 会话ID [超时秒]       # 等这一轮跑完，打印 Codex 最后一条回复（默认不超时）
#   codex_send.sh last                       # 打印最近更新的会话 ID 和标题
# 注意：发送时会把 Codex 窗口切到前台并按一次回车，这一两秒里别在键盘上打字。
set -u
DB=$(ls -t ~/.codex/state_*.sqlite 2>/dev/null | head -1)
[[ -f $DB ]] || { echo "找不到 ~/.codex/state_*.sqlite，Codex 桌面端装了吗？" >&2; exit 1; }
# 桌面端可能是独立的 Codex.app，也可能集成在 ChatGPT.app 里；可用 CODEX_APP 覆盖
APP=${CODEX_APP:-}
if [[ -z $APP ]]; then
  if pgrep -qf '/Codex.app/Contents/MacOS/'; then APP=Codex; else APP=ChatGPT; fi
fi

check_id() { [[ $1 =~ '^[0-9a-fA-F-]{36}$' ]] || { echo "会话 ID 格式不对：$1" >&2; exit 1; }; }
rollout_of() { sqlite3 $DB "select rollout_path from threads where id='$1'"; }
now_ms() { python3 -c 'import time;print(int(time.time()*1000))'; }
# 读会话记录，打印：已开始的轮数<TAB>RUNNING|DONE<TAB>最后一轮的回复
status_of() {
  python3 - "$1" <<'PY'
import json,sys
started=0; last=None
try:
    f=open(sys.argv[1],encoding='utf-8')
except OSError:
    print('0\tRUNNING\t'); sys.exit()
for line in f:
    try: p=json.loads(line).get('payload') or {}
    except Exception: continue
    t=p.get('type') if isinstance(p,dict) else None
    if t=='task_started': started+=1; last=None
    elif t in('task_complete','turn_aborted'): last=p
if last is None: print(f'{started}\tRUNNING\t')
else:
    msg=(last.get('last_agent_message') or f"(本轮结束：{last.get('type')})").replace('\n','\\n')
    print(f'{started}\tDONE\t{msg}')
PY
}

cmd=${1:-}; shift || true
case $cmd in
send)
  tid=""
  if [[ ${1:-} == -t ]]; then tid=${2:?缺会话ID}; check_id $tid; shift 2; fi
  msg=${1:?缺消息}
  if [[ -n $tid ]]; then f=$(rollout_of $tid); [[ -n $f ]] || { echo "找不到会话 $tid" >&2; exit 1; }; n0=$(status_of $f | cut -f1); fi
  enc=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$msg")
  before_ms=$(now_ms)
  open "codex://threads/${tid:-new}?prompt=$enc"
  /bin/sleep 2
  osascript -e "tell application \"$APP\" to activate" -e 'delay 0.5' \
            -e 'tell application "System Events" to key code 36' >/dev/null || { echo "模拟回车失败（检查辅助功能权限）" >&2; exit 1; }
  # 确认发出去了：新会话出现，或指定会话开始了新的一轮
  for i in {1..30}; do
    if [[ -z $tid ]]; then
      got=$(sqlite3 $DB "select id from threads where created_at_ms>=$before_ms order by created_at_ms desc limit 1")
      [[ -n $got ]] && { echo $got; exit 0; }
    else
      (( $(status_of $f | cut -f1) > n0 )) && { echo $tid; exit 0; }
    fi
    /bin/sleep 1
  done
  echo "30 秒内没看到消息发出，去 Codex 窗口看一眼（可能停在输入框里没发）" >&2; exit 1 ;;
wait)
  tid=${1:?缺会话ID}; check_id $tid; limit=${2:-0}; t0=$SECONDS
  f=$(rollout_of $tid); [[ -n $f ]] || { echo "找不到会话 $tid" >&2; exit 1; }
  while :; do
    st=$(status_of $f)
    if [[ $(cut -f2 <<<$st) == DONE ]]; then print -r -- "$(cut -f3- <<<$st)" | sed 's/\\n/\n/g'; exit 0; fi
    (( limit > 0 && SECONDS - t0 > limit )) && { echo "超时，还在跑" >&2; exit 2; }
    /bin/sleep 10
  done ;;
last)
  sqlite3 -separator '  ' $DB "select id, substr(replace(title,char(10),' '),1,60) from threads order by updated_at_ms desc limit 1" ;;
*) sed -n 2,7p $0; exit 1 ;;
esac
