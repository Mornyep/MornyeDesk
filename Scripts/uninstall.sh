#!/bin/sh
# Mornye Desk — 卸载并还原 ~/.claude/settings.json。
#
#   sh Scripts/uninstall.sh --dry-run   只显示会做什么
#   sh Scripts/uninstall.sh             执行
#
# 做法：只从 settings.json 里拿掉 Mornye Desk 加的 hooks 和 statusLine
# （你原来的 statusLine 会还原），不动你后来改过的其他设置；改之前再备份一次。
# 想整份回到安装前，也可以手动用安装时的备份覆盖：
#   ~/.claude/settings.json.mornye-backup-日期-时间
#
# 运行前请先在机器人菜单里关掉“开机自启”，再选“退出”。

set -u
DIR="$HOME/Library/Application Support/MornyeDesk"
SETTINGS="${MORNYE_SETTINGS:-$HOME/.claude/settings.json}"
APP="/Applications/MornyeDesk.app"
JQ=/usr/bin/jq
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1

if [ -f "$SETTINGS" ] && "$JQ" -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1; then
    chain=""
    [ -s "$DIR/statusline-chain" ] && chain=$(cat "$DIR/statusline-chain")
    cleaned=$("$JQ" --arg chain "$chain" '
        (if (.hooks | type) == "object" then
            .hooks |= (with_entries(
                .value |= (if type == "array" then
                    map(if (.hooks | type) == "array"
                        then .hooks |= map(select(((.command // "") | contains("mornye-hook.sh")) | not))
                        else . end)
                    | map(select((.hooks | type) != "array" or (.hooks | length) > 0))
                  else . end))
              | with_entries(select((.value | type) != "array" or (.value | length) > 0)))
            | (if (.hooks | length) == 0 then del(.hooks) else . end)
         else . end)
        | (if ((.statusLine.command // "") | contains("mornye-statusline.sh")) then
              (if $chain != "" then .statusLine.command = $chain else del(.statusLine) end)
           else . end)
    ' "$SETTINGS") || { echo "处理 settings.json 失败，什么都没改。"; exit 1; }

    a=$(mktemp); b=$(mktemp)
    "$JQ" -S . "$SETTINGS" > "$a"; printf '%s' "$cleaned" | "$JQ" -S . > "$b"
    echo "== 将对 $SETTINGS 做的改动 =="
    diff -u "$a" "$b" | sed '1,2d' || true
    cmp -s "$a" "$b" && echo "（没有 Mornye Desk 的条目，不需要改）"
    changed=1; cmp -s "$a" "$b" && changed=0
    rm -f "$a" "$b"

    if [ "$DRY" -eq 0 ] && [ "$changed" -eq 1 ]; then
        backup="$SETTINGS.mornye-uninstall-backup-$(date +%Y%m%d-%H%M%S)"
        cp -p "$SETTINGS" "$backup" || { echo "备份失败，已停止。"; exit 1; }
        tmp="$SETTINGS.mornye-tmp.$$"
        printf '%s\n' "$cleaned" | "$JQ" . > "$tmp" && mv -f "$tmp" "$SETTINGS" || { rm -f "$tmp"; echo "写入失败。"; exit 1; }
        echo "已还原 settings.json（改之前的备份：$backup）"
    fi
fi

echo
echo "== 其余要清掉的东西 =="
echo "  $APP → 废纸篓"
echo "  $DIR → 废纸篓"
echo "  偏好设置 dev.mornye.MornyeDesk"
if [ "$DRY" -eq 1 ]; then
    echo
    echo "（--dry-run：没有改任何东西）"
    exit 0
fi

/usr/bin/pkill -x MornyeDesk 2>/dev/null
stamp=$(date +%Y%m%d-%H%M%S)
[ -d "$APP" ] && mv "$APP" "$HOME/.Trash/MornyeDesk-$stamp.app" && echo "已移入废纸篓：MornyeDesk.app"
[ -d "$DIR" ] && mv "$DIR" "$HOME/.Trash/MornyeDesk-data-$stamp" && echo "已移入废纸篓：数据目录"
/usr/bin/defaults delete dev.mornye.MornyeDesk 2>/dev/null && echo "已删除偏好设置"
echo "完成。安装时的 settings.json 备份仍留在 ~/.claude/ 里，确认没问题后可以自己删。"
echo
echo "== 还有几处要你手动清（脚本不替你改钥匙串和系统设置）=="
echo "  1. 钥匙串访问：搜索 Claude Code-credentials → 双击 → 访问控制 → 选中 MornyeDesk → 点 − → 存储更改"
echo "  2. 系统设置 › 通知：找到 Mornye Desk，关掉“允许通知”"
echo "  3. 系统设置 › 隐私与安全性 › 日历：关掉 Mornye Desk"
