#!/bin/sh
# Mornye Desk — 把两个脚本装到本机，并把 statusLine 和 hooks 合并进 ~/.claude/settings.json。
#
#   sh Scripts/install-hooks.sh --dry-run   只显示会改什么，不写任何文件
#   sh Scripts/install-hooks.sh             先备份 settings.json，再合并
#
# 只新增，不覆盖已有设置；重复运行不会重复添加。
# 如果已经有别的 statusLine，会把原命令记到 statusline-chain，新脚本记录数据后原样转交。

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
DIR="$HOME/Library/Application Support/MornyeDesk"
BIN="$DIR/bin"
SETTINGS="${MORNYE_SETTINGS:-$HOME/.claude/settings.json}"
JQ=/usr/bin/jq
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1

[ -x "$JQ" ] || { echo "找不到 /usr/bin/jq，已停止。"; exit 1; }

HOOK_CMD="'$BIN/mornye-hook.sh'"
SL_CMD="'$BIN/mornye-statusline.sh'"

if [ -f "$SETTINGS" ]; then
    "$JQ" -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1 || { echo "$SETTINGS 不是合法的 JSON 对象，已停止，什么都没改。"; exit 1; }
    current=$(cat "$SETTINGS")
else
    current='{}'
fi

# 已有的、不是我们自己的 statusLine 命令
orig_sl=$(printf '%s' "$current" | "$JQ" -r '.statusLine.command // empty')
case "$orig_sl" in *mornye-statusline.sh*) orig_sl="" ;; esac

merged=$(printf '%s' "$current" | "$JQ" --arg hook "$HOOK_CMD" --arg sl "$SL_CMD" '
    def entry($async): {hooks: [({type: "command", command: $hook, timeout: 5} + (if $async then {async: true} else {} end))]};
    def has_ours: any(.[]?; any(.hooks[]?; (.command // "") | contains("mornye-hook.sh")));
    def add($event; $async):
        .hooks[$event] = ((.hooks[$event] // []) as $list
            | if ($list | has_ours) then $list else $list + [entry($async)] end);
    .hooks = (.hooks // {})
    | add("SessionStart"; true)
    | add("UserPromptSubmit"; true)
    | add("PreToolUse"; true)
    | add("PostToolUse"; true)
    | add("PermissionRequest"; true)
    | add("Notification"; true)
    | add("Stop"; true)
    | add("SessionEnd"; false)
    | .statusLine = ((.statusLine // {}) + {type: "command", command: $sl})
') || { echo "合并失败，什么都没改。"; exit 1; }

tmp_before=$(mktemp); tmp_after=$(mktemp)
printf '%s' "$current" | "$JQ" -S . > "$tmp_before"
printf '%s' "$merged" | "$JQ" -S . > "$tmp_after"

echo "== 将对 $SETTINGS 做的改动（- 原来 / + 之后）=="
diff -u "$tmp_before" "$tmp_after" | sed '1,2d' || true
rm -f "$tmp_before" "$tmp_after"
if [ -n "$orig_sl" ]; then
    echo
    echo "== 你原来的 statusLine 命令会被保留并链式调用 =="
    echo "$orig_sl"
fi

if [ "$DRY" -eq 1 ]; then
    echo
    echo "（--dry-run：没有写任何文件）"
    exit 0
fi

mkdir -p "$BIN" "$(dirname "$SETTINGS")"
cp "$HERE/mornye-hook.sh" "$HERE/mornye-statusline.sh" "$BIN/" && chmod 755 "$BIN"/*.sh
if [ -n "$orig_sl" ]; then printf '%s' "$orig_sl" > "$DIR/statusline-chain"; fi

if [ -f "$SETTINGS" ]; then
    backup="$SETTINGS.mornye-backup-$(date +%Y%m%d-%H%M%S)"
    cp -p "$SETTINGS" "$backup" || { echo "备份失败，已停止。"; exit 1; }
    cmp -s "$SETTINGS" "$backup" || { echo "备份校验不一致，已停止。"; exit 1; }
    echo
    echo "已备份：$backup"
fi

tmp="$SETTINGS.mornye-tmp.$$"
printf '%s\n' "$merged" | "$JQ" . > "$tmp" && "$JQ" -e 'type == "object"' "$tmp" >/dev/null && mv -f "$tmp" "$SETTINGS" \
    || { rm -f "$tmp"; echo "写入失败，settings.json 保持原样。"; exit 1; }
echo "已写入：$SETTINGS"
echo "脚本位置：$BIN"
echo "新开的 Claude Code 会话会开始上报状态。"
