# Mornye Desk

常驻桌面最上层的像素小人，显示 Claude Code 的会话状态和额度。动作跟着 Claude 的状态和你在用哪类 app 变，节日会换装扮。纯苹果原生（Swift 6、SwiftUI + AppKit），没有第三方依赖。

*A tiny pixel companion that floats on your macOS desktop and shows what your Claude Code sessions are doing and how much quota is left. Native Swift, no dependencies. The UI and docs are in Chinese.*

![小人的各种样子](preview.png)

这是个人项目，原本只给自己用，按现状公开；和 Anthropic 没有关系，也不是官方工具。

## 需要什么

- macOS 27 或更新，Xcode 27.2 或更新（Swift 6）。
- Claude Code（会话状态和额度来自它的 statusLine 和 hooks）。
- 系统自带的 `/usr/bin/jq` 和 `/usr/bin/lockf`。

## 安装

1. 构建：

   ```bash
   xcodebuild -project MornyeDesk.xcodeproj -scheme MornyeDesk -configuration Release -derivedDataPath build build
   ```

2. 把 `build/Build/Products/Release/MornyeDesk.app` 拖进“应用程序”并打开。
3. 先看会往 `~/.claude/settings.json` 里加什么，再安装（会先备份）：

   ```bash
   sh Scripts/install-hooks.sh --dry-run
   ```

   ```bash
   sh Scripts/install-hooks.sh
   ```

默认用本机临时签名，不需要开发者账号。临时签名下每次重新构建，辅助功能和钥匙串的授权都要重新给；想避免就照 `Config/Signing.xcconfig` 里的说明建一个 `Config/Local.xcconfig`，填自己的证书。

## 结构

- `MornyeDesk/Core/`：纯 Swift 逻辑（解析、汇总、手势判定、几何、陪伴规则、动作与节日、像素小人数据）。以后做菜单栏或小组件直接复用。
- `MornyeDesk/App/`：AppKit 浮窗 + SwiftUI 视图。陪伴话语在 `CompanionLines.swift`，像素画在 `Core/Character.swift`，都可以直接改。
- `preview.png`：动作、表情、天色、季节、天气、节日各层的对照图，用 `MornyeDesk --render-sheet 路径` 重新生成。
- `preview-strip.png`：详情条的样子，用 `MornyeDesk --render-strip 路径` 按当前数据重新生成。

小人的样子是分层叠出来的：18 个动作 × 4 种表情 × 4 段天色 × 4 个季节 = 1056 种（单元测试逐一画出来去重后数的）；再叠天气和节日是 25344 种。天气来自 Open-Meteo，默认城市东京，可在菜单里换或关掉。
- `MornyeDeskTests/`：单元测试（Swift Testing）。
- `Scripts/`：两个数据脚本、脚本测试、安装与卸载；`export-sprites.sh` 把小人导出成 PNG / SVG。
- `exports/robot/`：导出好的小人素材（70 种样子），可以直接拿去用。
- `Config/`：签名设置。
- `docs/observer-design.md`：本地 AI 那部分的设计草案。

## 功能一览

- 小人：动作跟着 Claude 的状态和你最前面的 app 变，表情、天色、季节、天气、节日叠在一起，上千种样子。
- 轻点小人：打开或收起小长条，小人同时挥手（减弱动态效果打开时只换开心的脸）。
- 长按或右键：设置菜单（大小、透明度、实时额度、天气、菜单栏、通知、陪伴话语、安静时段、开机自启、退出）。
- 拖动：松手吸附到最近的屏幕边，按显示器记位置。
- 把一个文件夹拖到小人身上：用官方 `claude://code/new?folder=` 链接在 Claude 桌面 app 里开一个 Code 会话，Claude 会先让你确认文件夹。
- 小长条：额度圆环（实时额度时是“本周”和 Fable 之类的模型额度）；数据够时多一行本周走势和“照这个速度，重置前约用到 X%”；有会话等你确认时多一行。
- 菜单栏：显示用得最多的那个额度还剩多少，点它从菜单栏下方展开同一个小长条。
- 系统通知：有会话等你确认满 3 分钟时通知一次；通知里没有批准或拒绝按钮，点它只会打开小长条。安静时段打开时，23:00–8:00 不通知。
- 陪伴话语：额度提醒会说清是本周还是某个模型，模型快用完时顺带提一句可以用 `/model` 换模型。

## 学习与生活（长按或右键 › 学习 / 提醒）

- 番茄钟：开始专注 25 分钟 → 休息 5 分钟。专注时小人绑头巾，小长条显示倒计时，只说要紧的话；切去游戏或视频 2 分钟会提醒一次；结束时发通知。
- 设置文件 `~/Library/Application Support/MornyeDesk/config.txt`（菜单“编辑倒计时、生日、睡觉时间…”会打开它，里面有写法说明）：
  - `倒计时 2027-06-14 名称`：提前 30、7、3、1 天和当天各提醒一次；早安那句也会带上最近的一个。
  - `生日 8-21`：当天戴蛋糕帽。
  - `睡觉 23:30`：到点说一句今天的小结。
  - `收件箱 /路径/文件.md`：“记一笔”写到哪里，默认是“文稿”文件夹里的“Mornye 收件箱.md”。
- 单词卡 `cards.txt`：一行一张“正面 | 背面”，约 45 分钟冒一张，先出正面、5 秒后揭晓。
- 记一笔：弹一个小输入框，回车追加到收件箱文件末尾（只追加，不改已有内容；所在文件夹不存在时不写）。
- 学习时长：按最前面的 app 类别记“看书、网页、笔记、画图”的时间，离开电脑 2 分钟以上不算。浏览器也算在内，所以这是“看书网页笔记时长”，不等于一定在学习。满 30 分钟算一天，连续天数和专注次数会让小人升级，换上围巾、徽章和小斗篷。
- 周日 20 点以后说一次这周的小结。
- 早安那句会带上天气、带不带伞（今天降水概率 ≥50%）、最近的倒计时、本周额度。
- 日历：读系统日历里接下来 12 小时的事（只读），小长条显示 3 小时内的下一件事，开始前 10 分钟提醒。
- 久坐提醒（连续 50 分钟，默认开）、护眼提醒（每 20 分钟，默认关）、电量低于 20% 且没插电时提醒一次。
- Claude 做完一轮干了 5 分钟以上的活时发通知；额度照这周速度会在重置前用完时提醒一次。
- 最近项目：菜单里列出最近用过的项目文件夹，可以在 Finder 打开或开新的 Code 会话。
- 全局快捷键 ⌃⌥⌘M 开关小长条（默认关，在“系统”里打开）。
- 连点小人三下：它会害羞。

## 数据从哪来

只用 Claude Code 的两个官方机制，脚本只写 `~/Library/Application Support/MornyeDesk/` 里的 `usage.json` 和 `sessions.json`：

- statusLine（`mornye-statusline.sh`）：额度窗口（本周、5 小时、花费上限，套餐有哪个记哪个）、模型、上下文用量。
- hooks（`mornye-hook.sh`）：SessionStart、UserPromptSubmit、PreToolUse、PostToolUse、PermissionRequest、Notification、Stop、SessionEnd。全部不输出、以 0 退出，不做任何批准或拒绝。

App 不读 `~/.claude` 里的对话记录，不替你批准或拒绝任何事。

## 联网、权限和隐私

下面每一项都能在小人的菜单里关掉；标了“默认关”的不打开就不会发生。

- 天气（默认开）：每 30 分钟向 Open-Meteo（api.open-meteo.com）请求一次所选城市中心的天气，请求里只有城市坐标。默认城市东京，在菜单的“天气”里换城市或选“关”。
- 实时额度（默认关）：打开后从钥匙串读 Claude Code 的登录令牌（系统会弹窗问你），向 `api.anthropic.com/api/oauth/usage` 发只读请求，拿本周总量和各模型的额度。**这不是官方公开的接口**，可能随时失效，用订阅令牌这样调用是否符合 Anthropic 的条款也没有确认过，请自己判断后再开。令牌不打印、不落盘、不发往别处。凭证过期后会在后台跑一次 `claude -p`（Haiku，上限 0.05 美元）让 Claude Code 自己续期。不开的话，额度只用状态栏脚本的数据。
- 日历（默认开，系统会先问你）：只读接下来 12 小时的日程。
- 通知：等你确认满 3 分钟、番茄钟结束、Claude 干完一轮长活时发。
- 本地 AI（默认关，需要辅助功能权限）：
  - 陪伴观察：每 2 分钟看一眼最前面的 app 名和窗口标题，由 Apple 本机模型决定要不要说一句；密码类 app、无痕窗口跳过，聊天 app 只记名字。记录只在内存里留 60 分钟。
  - “帮我看看”：点了才会去问本机的 LM Studio（127.0.0.1:1234）。
  - 书写样本：在你写完一段话时读输入框里的文字，脱敏后（邮箱、电话、网址、数字串按规则删，人名地名由本机模型换成占位符）按天存到 `~/Library/Application Support/MornyeDesk/style/`。原文不写盘，什么都不上传。
- `Scripts/poki-bridge.mjs` 和 `install-poki-bridge.sh` 是接作者自己另一个未公开的 iPhone app 用的，一般用不到，不装就没有任何影响。

## 常用命令

```bash
sh Scripts/test-scripts.sh
```

```bash
xcodebuild -project MornyeDesk.xcodeproj -scheme MornyeDesk -derivedDataPath build test
```

```bash
sh Scripts/install-hooks.sh --dry-run
```

## 卸载并还原 settings.json

1. 长按或右键机器人，关掉“开机自启”，再选“退出”。
2. 先看会改什么：`sh Scripts/uninstall.sh --dry-run`
3. 执行：`sh Scripts/uninstall.sh`

另外两处要手动清（脚本不替你改钥匙串和系统设置）：

- 钥匙串访问：搜索 `Claude Code-credentials` → 双击 → 访问控制 → 选中 MornyeDesk → 点 − → 存储更改。
- 系统设置 › 通知：找到 Mornye Desk，关掉“允许通知”。
- 系统设置 › 隐私与安全性 › 日历：关掉 Mornye Desk。

卸载脚本只从 `~/.claude/settings.json` 里拿掉 Mornye Desk 加的 hooks 和 statusLine（原来有 statusLine 的话会还原），改之前再备份一次；app 和数据目录移进废纸篓。安装时的备份是 `~/.claude/settings.json.mornye-backup-日期-时间`，想整份回到安装前就用它覆盖。

## 小人素材

`exports/robot/` 里是导出好的 SVG 和 PNG，说明见那里的 README。小人是这个项目自己画的像素画。

## 许可

代码和像素素材都按 [MIT](LICENSE) 许可。Claude 和 Claude Code 是 Anthropic 的商标，本项目只是读取它们公开提供的数据。
