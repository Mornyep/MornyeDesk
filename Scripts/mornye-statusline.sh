#!/bin/sh
# Mornye Desk — Claude Code statusLine 记录器
#
# 1. 把 stdin 里的额度与会话信息记进 ~/Library/Application Support/MornyeDesk/usage.json
#    （本周、5 小时、花费上限，有哪个记哪个；字段缺失时保留上一次的值和它的观测时间）。
# 2. 如果目录里有 statusline-chain 文件（内容是你原来的 statusLine 命令），
#    把同一份 stdin 原样交给它，输出和退出码保持原样；否则自己输出一行简短状态。
# 不联网，只写本机文件。测试时可用 MORNYE_DESK_DIR 和 MORNYE_NOW 覆盖。

DIR="${MORNYE_DESK_DIR:-$HOME/Library/Application Support/MornyeDesk}"
FILE="$DIR/usage.json"
LOCK="$DIR/.usage.lock"
CHAIN="$DIR/statusline-chain"
JQ=/usr/bin/jq
LOCKF=/usr/bin/lockf

record() {
    now="${MORNYE_NOW:-$(date +%s)}"
    prev=$("$JQ" -c 'if type == "object" then . else {} end' "$FILE" 2>/dev/null)
    [ -n "$prev" ] || prev='{}'
    tmp="$FILE.tmp.$$"
    "$JQ" -c --argjson prev "$prev" --argjson now "$now" '
        def num: if type == "number" then . else null end;
        . as $in
        | def win($k):
            (try $in.rate_limits[$k] catch null) as $w
            | if ($w | type) == "object" and (($w.used_percentage | type) == "number") then
                  {used_percentage: $w.used_percentage, resets_at: ($w.resets_at | num), observed_at: $now}
              else
                  (($prev[$k]) | if type == "object" then . else null end)
              end;
          (($prev.sessions // {}) | if type == "object" then . else {} end
            | with_entries(select(((.value.observed_at // 0) | tonumber? // 0) > ($now - 7200)))) as $meters
        | {
            version: 1,
            updated_at: $now,
            five_hour: win("five_hour"),
            seven_day: win("seven_day"),
            spend_limit: win("spend_limit"),
            sessions: (
                if ($in.session_id | type) == "string" then
                    ($meters[$in.session_id] // {}) as $old
                    | $meters + {($in.session_id): {
                        cwd: ((try $in.workspace.current_dir catch null) // $in.cwd // $old.cwd // null),
                        model: ((try $in.model.display_name catch null) // $old.model // null),
                        context_used_percentage: (((try $in.context_window.used_percentage catch null) | num)
                                                  // $old.context_used_percentage // null),
                        observed_at: $now
                    }}
                else $meters end)
          }
    ' > "$tmp" 2>/dev/null && [ -s "$tmp" ] && mv -f "$tmp" "$FILE"
    rm -f "$tmp"
}

if [ "$1" = "--locked" ]; then
    record >/dev/null 2>&1
    exit 0
fi

input=$(cat)

if [ -x "$JQ" ] && [ -n "$input" ] && mkdir -p "$DIR" 2>/dev/null; then
    if [ -x "$LOCKF" ]; then
        printf '%s' "$input" | "$LOCKF" -k -s -t 1 "$LOCK" /bin/sh "$0" --locked >/dev/null 2>&1
    else
        printf '%s' "$input" | record >/dev/null 2>&1
    fi
fi

if [ -s "$CHAIN" ]; then
    printf '%s' "$input" | /bin/sh -c "$(cat "$CHAIN")"
    exit $?
fi

# 没有原来的 statusLine：自己输出一行，避免状态栏空白。
line=$(printf '%s' "$input" | "$JQ" -r '
    [ ((try .model.display_name catch null) // "Claude"),
      ((try .context_window.used_percentage catch null) | if type == "number" then "上下文 \(. | floor)%" else empty end),
      ((try .rate_limits.five_hour.used_percentage catch null) | if type == "number" then "5 小时 \(. | floor)%" else empty end),
      ((try .rate_limits.seven_day.used_percentage catch null) | if type == "number" then "本周 \(. | floor)%" else empty end),
      ((try .rate_limits.spend_limit.used_percentage catch null) | if type == "number" then "花费 \(. | floor)%" else empty end)
    ] | join(" · ")' 2>/dev/null)
[ -n "$line" ] || line="Claude"
printf '%s\n' "$line"
exit 0
