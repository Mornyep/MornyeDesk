#!/bin/sh
# 脚本测试：用模拟 stdin 跑两个脚本，检查写出的 JSON、输出和退出码。
# 用法：sh Scripts/test-scripts.sh   （只写临时目录，不碰真实数据）

HERE=$(cd "$(dirname "$0")" && pwd)
HOOK="$HERE/mornye-hook.sh"
SL="$HERE/mornye-statusline.sh"
T=$(mktemp -d)
export MORNYE_DESK_DIR="$T/data"
pass=0; fail=0

check() { # name, actual, expected
    if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); printf 'FAIL %s\n  got:      %s\n  expected: %s\n' "$1" "$2" "$3"; fi
}
q() { /usr/bin/jq -r "$1" "$MORNYE_DESK_DIR/$2" 2>/dev/null; }
hook() { # now, json  → 输出 "stdout长度:退出码"
    out=$(printf '%s' "$2" | MORNYE_NOW="$1" sh "$HOOK" 2>&1); code=$?
    printf '%s:%s' "${#out}" "$code"
}

# ---------- hook ----------
r=$(hook 1000 '{"session_id":"a","hook_event_name":"SessionStart","cwd":"/p/alpha","source":"startup"}')
check "hook 静默且退出 0" "$r" "0:0"
check "SessionStart → idle" "$(q '.sessions.a.state' sessions.json)" "idle"
check "started_at 记录" "$(q '.sessions.a.started_at' sessions.json)" "1000"

hook 1010 '{"session_id":"a","hook_event_name":"UserPromptSubmit","cwd":"/p/alpha","prompt":"secret prompt"}' >/dev/null
check "UserPromptSubmit → working" "$(q '.sessions.a.state' sessions.json)" "working"
check "不保存提示词" "$(grep -c 'secret prompt' "$MORNYE_DESK_DIR/sessions.json")" "0"

hook 1020 '{"session_id":"a","hook_event_name":"PreToolUse","cwd":"/p/alpha","tool_name":"Edit","tool_input":{"file_path":"/p/alpha/src/main.swift"}}' >/dev/null
check "PreToolUse 工具名" "$(q '.sessions.a.tool' sessions.json)" "Edit"
check "PreToolUse 文件名" "$(q '.sessions.a.detail' sessions.json)" "main.swift"

hook 1030 '{"session_id":"a","hook_event_name":"PreToolUse","cwd":"/p/alpha","tool_name":"Bash","tool_input":{"command":"xcodebuild -scheme MornyeDesk -destination platform=macOS test | tail -40"}}' >/dev/null
check "命令截到 40 字符" "$(q '.sessions.a.detail | length' sessions.json)" "40"

hook 1040 '{"session_id":"a","hook_event_name":"PermissionRequest","cwd":"/p/alpha","tool_name":"Bash"}' >/dev/null
check "PermissionRequest → waiting" "$(q '.sessions.a.state' sessions.json)" "waiting"
check "等待时保留工具名" "$(q '.sessions.a.tool' sessions.json)" "Bash"

hook 1050 '{"session_id":"a","hook_event_name":"PostToolUse","cwd":"/p/alpha","tool_name":"Bash"}' >/dev/null
check "PostToolUse → working" "$(q '.sessions.a.state' sessions.json)" "working"

hook 1060 '{"session_id":"a","hook_event_name":"Notification","notification_type":"permission_prompt","message":"x"}' >/dev/null
check "Notification permission_prompt → waiting" "$(q '.sessions.a.state' sessions.json)" "waiting"
check "缺 cwd 时保留旧 cwd" "$(q '.sessions.a.cwd' sessions.json)" "/p/alpha"

hook 1070 '{"session_id":"a","hook_event_name":"Notification","notification_type":"auth_success"}' >/dev/null
check "无关通知不改状态" "$(q '.sessions.a.state' sessions.json)" "waiting"
check "无关通知不改时间" "$(q '.sessions.a.updated_at' sessions.json)" "1060"

hook 1080 '{"session_id":"a","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{}}' >/dev/null
check "AskUserQuestion → waiting" "$(q '.sessions.a.state' sessions.json)" "waiting"

hook 1100 '{"session_id":"a","hook_event_name":"Stop"}' >/dev/null
check "Stop → done" "$(q '.sessions.a.state' sessions.json)" "done"
check "Stop 记录本轮时长" "$(q '.sessions.a.last_work_seconds' sessions.json)" "90"
check "started_at 不变" "$(q '.sessions.a.started_at' sessions.json)" "1000"

hook 1200 '{"session_id":"b","hook_event_name":"UserPromptSubmit","cwd":"/p/beta"}' >/dev/null
check "第二个会话" "$(q '.sessions | length' sessions.json)" "2"

hook 1300 '{"session_id":"a","hook_event_name":"SessionEnd","reason":"other"}' >/dev/null
check "SessionEnd 删除会话" "$(q '.sessions | keys | join(",")' sessions.json)" "b"

hook 9000 '{"session_id":"c","hook_event_name":"SessionStart","cwd":"/p/gamma"}' >/dev/null
check "超过 2 小时的被清掉" "$(q '.sessions | keys | join(",")' sessions.json)" "c"

r=$(hook 9010 'this is not json')
check "坏输入：静默退出 0" "$r" "0:0"
check "坏输入：文件不变" "$(q '.sessions | keys | join(",")' sessions.json)" "c"

r=$(hook 9020 '{"hook_event_name":"Stop"}')
check "缺 session_id：静默退出 0" "$r" "0:0"
check "缺 session_id：不新增会话" "$(q '.sessions | length' sessions.json)" "1"

r=$(hook 9030 '')
check "空输入：静默退出 0" "$r" "0:0"

printf 'garbage' > "$MORNYE_DESK_DIR/sessions.json"
hook 9040 '{"session_id":"d","hook_event_name":"UserPromptSubmit","cwd":"/p/delta"}' >/dev/null
check "文件损坏后能恢复" "$(q '.sessions.d.state' sessions.json)" "working"

# 并发：20 个会话同时写，不能丢
i=0
while [ $i -lt 20 ]; do
    printf '{"session_id":"par%s","hook_event_name":"UserPromptSubmit","cwd":"/p/par%s"}' "$i" "$i" | MORNYE_NOW=9050 sh "$HOOK" &
    i=$((i+1))
done
wait
check "并发写不丢会话" "$(q '[.sessions | keys[] | select(startswith("par"))] | length' sessions.json)" "20"
check "没有残留临时文件" "$(ls "$MORNYE_DESK_DIR" | grep -c 'tmp')" "0"

# ---------- statusline ----------
sl() { printf '%s' "$2" | MORNYE_NOW="$1" sh "$SL"; }

FULL='{"session_id":"a","cwd":"/p/alpha","workspace":{"current_dir":"/p/alpha"},"model":{"id":"claude-opus-5-5","display_name":"Opus"},"context_window":{"used_percentage":8},"rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1738425600},"seven_day":{"used_percentage":41.2,"resets_at":1738857600}}}'
out=$(sl 2000 "$FULL"); code=$?
check "statusline 退出 0" "$code" "0"
check "statusline 默认输出" "$out" "Opus · 上下文 8% · 5 小时 23% · 本周 41%"
check "5 小时百分比" "$(q '.five_hour.used_percentage' usage.json)" "23.5"
check "5 小时重置时间" "$(q '.five_hour.resets_at' usage.json)" "1738425600"
check "本周百分比" "$(q '.seven_day.used_percentage' usage.json)" "41.2"
check "观测时间" "$(q '.five_hour.observed_at' usage.json)" "2000"
check "会话模型" "$(q '.sessions.a.model' usage.json)" "Opus"
check "会话上下文" "$(q '.sessions.a.context_used_percentage' usage.json)" "8"

out=$(sl 2100 '{"session_id":"a","cwd":"/p/alpha","model":{"display_name":"Opus"},"context_window":{"used_percentage":null}}')
check "缺 rate_limits：输出仍有内容" "$out" "Opus"
check "缺 rate_limits：保留旧值" "$(q '.five_hour.used_percentage' usage.json)" "23.5"
check "缺 rate_limits：保留旧观测时间" "$(q '.five_hour.observed_at' usage.json)" "2000"
check "缺 rate_limits：updated_at 前进" "$(q '.updated_at' usage.json)" "2100"
check "上下文为 null：保留旧值" "$(q '.sessions.a.context_used_percentage' usage.json)" "8"

sl 2200 '{"session_id":"a","rate_limits":{"five_hour":{"used_percentage":30,"resets_at":1738425600}}}' >/dev/null
check "只有 5 小时：更新 5 小时" "$(q '.five_hour.used_percentage' usage.json)" "30"
check "只有 5 小时：本周保留旧值" "$(q '.seven_day.used_percentage' usage.json)" "41.2"
check "只有 5 小时：本周观测时间不变" "$(q '.seven_day.observed_at' usage.json)" "2000"

sl 2300 '{"session_id":"a","rate_limits":"oops","model":"oops","context_window":7}' >/dev/null
check "类型错乱：不崩，保留旧值" "$(q '.five_hour.used_percentage' usage.json)" "30"

sl 2350 '{"session_id":"a","rate_limits":{"seven_day":{"used_percentage":44,"resets_at":1738857600},"spend_limit":{"used_percentage":62.8,"resets_at":1740787200}}}' >/dev/null
check "没有 5 小时窗口的套餐：本周照常更新" "$(q '.seven_day.used_percentage' usage.json)" "44"
check "花费上限窗口" "$(q '.spend_limit.used_percentage' usage.json)" "62.8"

out=$(sl 2400 'not json'); code=$?
check "坏输入：退出 0" "$code" "0"
check "坏输入：仍有输出" "$out" "Claude"
check "坏输入：文件不变" "$(q '.updated_at' usage.json)" "2350"

sl 20000 '{"session_id":"z","cwd":"/p/z"}' >/dev/null
check "旧会话读数过期清理" "$(q '.sessions | keys | join(",")' usage.json)" "z"

# 链式：原命令拿到同一份 stdin，输出和退出码原样
printf '%s' "/usr/bin/jq -r '\"orig:\" + .session_id'; exit 3" > "$MORNYE_DESK_DIR/statusline-chain"
out=$(sl 20100 "$FULL"); code=$?
check "链式：输出来自原命令" "$out" "orig:a"
check "链式：退出码原样" "$code" "3"
check "链式：仍然记录数据" "$(q '.five_hour.observed_at' usage.json)" "20100"

rm -rf "$T"
printf '\n脚本测试：通过 %s，失败 %s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
