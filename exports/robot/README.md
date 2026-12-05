# Mornye 像素小人素材

18×18 像素，透明底，全部手绘像素（来自 Mornye Desk 的 `MornyeDesk/Core/Character.swift`）。

- `svg/`：矢量，每格一个方块，`shape-rendering="crispEdges"`，放多大都不糊。网页、设计稿优先用这个。
- `png/1x-18px/`：原始尺寸。游戏引擎里用这个，缩放时选“最近邻 / Point / nearest”，否则会糊。
- `png/16x-288px/`：放大 16 倍，直接当图标、头像用。
- `sheet.png`：所有样子的总览；`sheet-order.txt` 是总览图里从左到右、从上到下的顺序对应的文件名。
- `palette.json`：14 种颜色的十六进制值。

## 分类

| 文件夹 | 内容 |
|---|---|
| `poses/` | 19 个动作，`-1`、`-2` 是两帧动画（每 0.8 秒换一次，第二帧身体下沉 1 格像在呼吸）；`stand-blink` 是眨眼；`sleep` 只有一帧 |
| `expressions/` | 站着时的 5 种表情：normal、happy、sleepy、worried、shy |
| `festivals/` | 8 个节日装扮（配 happy 表情） |
| `accessories/` | 成长配饰：围巾、围巾+徽章、斗篷；专注头巾 |
| `scenes/` | 带背景的完整画面：左上角天色/天气、脚下季节（其余默认春天、白天） |

除 `scenes/` 外都只有小人本身，没有天色和地面，方便自己配背景。

## 重新导出

小人改了样子后，在 Mornye Desk 项目根目录运行：

```bash
Scripts/export-sprites.sh
```

注意：颜色写在 `Scripts/export-sprites/main.swift` 里，和 `App/RobotView.swift` 的调色板是两份，改颜色要两边一起改。
