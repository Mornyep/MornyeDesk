#!/bin/sh
# Mornye Desk — Claude Code hook 记录器
#
# 只做一件事：把会话状态写进 ~/Library/Application Support/MornyeDesk/sessions.json。
# 约束：不输出任何内容、永远以 0 退出、不做任何批准/拒绝/修改；不联网。
# 测试时可用 MORNYE_DESK_DIR 和 MORNYE_NOW 覆盖目录与当前时间。

exec >/dev/null 2>&1
trap 'exit 0' HUP INT TERM

DIR="${MORNYE_DESK_DIR:-$HOME/Library/Application Support/MornyeDesk}"
FILE="$DIR/sessions.json"
LOCK="$DIR/.sessions.lock"
JQ=/usr/bin/jq
LOCKF=/usr/bin/lockf

update() {
    now="${MORNYE_NOW:-$(date +%s)}"
    prev=$("$JQ" -c 'if type == "object" then . else {} end' "$FILE" 2>/dev/null)
    [ -n "$prev" ] || prev='{}'
    tmp="$FILE.tmp.$$"
    "$JQ" -c --argjson prev "$prev" --argjson now "$now" '
        def clip: if type == "string" then (gsub("[\\n\\r\\t]+"; " ") | .[0:40]) else null end;
        def basename: if type == "string" then (split("/") | map(select(. != "")) | last // null) else null end;
        def detail:
            (.tool_input // {}) as $i
            | if ($i | type) != "object" then null
              else (($i.file_path // $i.notebook_path) | basename)
                // ($i.command | clip)
                // ($i.pattern | clip)
                // ($i.url | clip)
                // ($i.query | clip)
                // ($i.description | clip)
              end;
        def keep: with_entries(select(((.value.updated_at // 0) | tonumber? // 0) > ($now - 7200)));

        . as $in
        | ($in.session_id) as $id
        | ($in.hook_event_name) as $ev
        | (($prev.sessions // {}) | if type == "object" then . else {} end | keep) as $all
        | if ($id | type) != "string" or ($ev | type) != "string" then
              {version: 1, updated_at: ($prev.updated_at // $now), sessions: $all}
          else
              ($all[$id] // null) as $old
              | ({
                    session_id: $id,
                    source: "claude-code",
                    cwd: ($in.cwd // $old.cwd // null),
                    started_at: ($old.started_at // $now),
                    state: ($old.state // "idle"),
                    tool: ($old.tool // null),
                    detail: ($old.detail // null),
                    working_since: ($old.working_since // null),
                    updated_at: $now
                }) as $base
              | (if $ev == "SessionEnd" then null
                 elif $ev == "SessionStart" then
                     $base + {state: "idle", tool: null, detail: null, working_since: null}
                 elif $ev == "UserPromptSubmit" then
                     $base + {state: "working", tool: null, detail: null, working_since: $now}
                 elif $ev == "PreToolUse" then
                     (if ($in.tool_name == "AskUserQuestion" or $in.tool_name == "ExitPlanMode")
                      then $base + {state: "waiting", tool: null, detail: null}
                      else $base + {state: "working", tool: ($in.tool_name // null), detail: ($in | detail)}
                      end)
                     | .working_since = (.working_since // $now)
                 elif $ev == "PostToolUse" then
                     $base + {state: "working", tool: null, detail: null}
                     | .working_since = (.working_since // $now)
                 elif $ev == "PermissionRequest" then
                     $base + {state: "waiting"}
                 elif $ev == "Notification" then
                     (if ($in.notification_type == "permission_prompt"
                          or $in.notification_type == "elicitation_dialog"
                          or $in.notification_type == "elicitation_url_dialog"
                          or $in.notification_type == "agent_needs_input")
                      then $base + {state: "waiting"}
                      else $old end)
                 elif $ev == "Stop" then
                     $base + {state: "done", tool: null, detail: null, working_since: null,
                              last_work_seconds: (if $old.working_since then ($now - $old.working_since) else null end)}
                 else $old end) as $new
              | {version: 1, updated_at: $now,
                 sessions: (if $new == null then ($all | del(.[$id])) else ($all + {($id): $new}) end)}
          end
    ' > "$tmp" && [ -s "$tmp" ] && mv -f "$tmp" "$FILE"
    rm -f "$tmp"
}

if [ "$1" = "--locked" ]; then
    update
    exit 0
fi

[ -x "$JQ" ] || exit 0
mkdir -p "$DIR" || exit 0
input=$(cat)
[ -n "$input" ] || exit 0

if [ -x "$LOCKF" ]; then
    printf '%s' "$input" | "$LOCKF" -k -s -t 2 "$LOCK" /bin/sh "$0" --locked
else
    printf '%s' "$input" | update
fi
exit 0
