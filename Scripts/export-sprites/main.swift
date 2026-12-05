// 把像素小人导出成 PNG 和 SVG，交给别的项目用。
// 直接复用 MornyeDesk/Core 里的像素数据，不另抄一份，所以小人改了重新跑一遍就行。
// 用法：Scripts/export-sprites.sh [输出目录]

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 和 App/RobotView.swift 里 SpriteCanvas.palette 一致（sRGB）。改了那边要同步这里。
let palette: [Character: (Double, Double, Double)] = [
    "O": (0.855, 0.467, 0.345),
    "L": (0.93, 0.60, 0.48),
    "D": (0.784, 0.412, 0.298),
    "K": (0.07, 0.07, 0.08),
    "W": (0.97, 0.97, 0.96),
    "G": (0.76, 0.76, 0.79),
    "g": (0.27, 0.27, 0.30),
    "P": (0.60, 0.55, 0.86),
    "Y": (0.98, 0.82, 0.45),
    "R": (0.88, 0.27, 0.27),
    "B": (0.45, 0.70, 0.98),
    "N": (0.30, 0.70, 0.42),
    "p": (0.98, 0.70, 0.80),
    "A": (0.96, 0.56, 0.26),
]

let grid = Sprite.grid

/// 按叠放顺序展开成 18×18 的格子，后画的盖住先画的；nil 是透明。
func rasterize(_ patches: [SpritePatch]) -> [[Character?]] {
    var cells = Array(repeating: Array<Character?>(repeating: nil, count: grid), count: grid)
    for patch in patches {
        for (r, row) in patch.rows.enumerated() {
            for (c, ch) in row.enumerated() where palette[ch] != nil {
                let x = patch.x + c, y = patch.y + r
                guard x >= 0, x < grid, y >= 0, y < grid else { continue }
                cells[y][x] = ch
            }
        }
    }
    return cells
}

func hex(_ ch: Character) -> String {
    let (r, g, b) = palette[ch]!
    return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
}

/// SVG：每格一个 1×1 方块，相邻同色合并成横条，crispEdges 保证放大不糊。
func svg(_ cells: [[Character?]]) -> String {
    var rects: [String] = []
    for y in 0..<grid {
        var x = 0
        while x < grid {
            guard let ch = cells[y][x] else { x += 1; continue }
            var end = x + 1
            while end < grid, cells[y][end] == ch { end += 1 }
            rects.append("<rect x=\"\(x)\" y=\"\(y)\" width=\"\(end - x)\" height=\"1\" fill=\"\(hex(ch))\"/>")
            x = end
        }
    }
    return """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(grid) \(grid)" width="\(grid * 16)" height="\(grid * 16)" shape-rendering="crispEdges">
    \(rects.joined(separator: "\n"))
    </svg>

    """
}

/// PNG：每格 scale×scale 像素，最近邻，透明底。
func png(_ cells: [[Character?]], scale: Int, to url: URL) throws {
    let side = grid * scale
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw NSError(domain: "export", code: 1)
    }
    ctx.interpolationQuality = .none
    ctx.setShouldAntialias(false)
    for y in 0..<grid {
        for x in 0..<grid {
            guard let ch = cells[y][x], let (r, g, b) = palette[ch] else { continue }
            ctx.setFillColor(CGColor(colorSpace: space, components: [r, g, b, 1])!)
            // CoreGraphics 原点在左下，翻一下行号。
            ctx.fill(CGRect(x: x * scale, y: (grid - 1 - y) * scale, width: scale, height: scale))
        }
    }
    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "export", code: 2)
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw NSError(domain: "export", code: 3) }
}

// MARK: - 要导出哪些样子

/// 只要小人本身：去掉左上角的天色/天气和脚下的季节，方便别的项目自己配背景。
func character(_ look: Look, frame: Int = 0, blinking: Bool = false) -> [SpritePatch] {
    let breath = look.pose != .sleep && frame % 2 == 1 ? 1 : 0
    let upper = Sprite.upperBody
        + Sprite.face(pose: look.pose, expression: look.expression, blinking: blinking)
        + (look.accessory.map(Sprite.accessory) ?? [])
        + (look.headband ? Sprite.headband : [])
        + Sprite.props(for: look.pose, frame: frame)
        + (look.festival.map(Sprite.outfit(for:)) ?? [])
    return Sprite.legs + upper.map { $0.shifted(dy: breath) }
}

func base(_ pose: Pose = .stand, _ expression: Expression = .normal) -> Look {
    Look(pose: pose, expression: expression, time: .day, season: .spring, weather: nil, festival: nil)
}

struct Item {
    var folder: String
    var name: String
    var patches: [SpritePatch]
}

var items: [Item] = []
for pose in Pose.allCases {
    items.append(Item(folder: "poses", name: "\(pose.rawValue)-1", patches: character(base(pose), frame: 0)))
    if pose != .sleep {
        items.append(Item(folder: "poses", name: "\(pose.rawValue)-2", patches: character(base(pose), frame: 1)))
    }
}
items.append(Item(folder: "poses", name: "stand-blink", patches: character(base(), blinking: true)))
for expression in Expression.allCases {
    items.append(Item(folder: "expressions", name: expression.rawValue, patches: character(base(.stand, expression))))
}
for festival in Festival.allCases {
    var look = base(.stand, .happy)
    look.festival = festival
    items.append(Item(folder: "festivals", name: festival.rawValue, patches: character(look)))
}
for accessory in Accessory.allCases {
    var look = base()
    look.accessory = accessory
    items.append(Item(folder: "accessories", name: accessory.rawValue, patches: character(look)))
}
do {
    var look = base()
    look.headband = true
    items.append(Item(folder: "accessories", name: "headband", patches: character(look)))
}
// 带背景的完整场景：天色、天气、季节各一张（都用站着的样子），和 App 里看到的一样。
func scene(time: TimeOfDay = .day, season: Season = .spring, weather: Weather? = nil) -> [SpritePatch] {
    Sprite.ground(for: season) + Sprite.sky(time: time, weather: weather) + character(base())
}
for time in TimeOfDay.allCases {
    items.append(Item(folder: "scenes", name: "time-\(time.rawValue)", patches: scene(time: time)))
}
for weather in Weather.allCases {
    items.append(Item(folder: "scenes", name: "weather-\(weather.rawValue)", patches: scene(weather: weather)))
}
for season in Season.allCases {
    items.append(Item(folder: "scenes", name: "season-\(season.rawValue)", patches: scene(season: season)))
}

// MARK: - 写文件

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "exports/robot", isDirectory: true)
let fm = FileManager.default
try? fm.removeItem(at: out)
let scales = [1, 16]
for item in items {
    let cells = rasterize(item.patches)
    let svgDir = out.appendingPathComponent("svg/\(item.folder)", isDirectory: true)
    try fm.createDirectory(at: svgDir, withIntermediateDirectories: true)
    try svg(cells).write(to: svgDir.appendingPathComponent("\(item.name).svg"), atomically: true, encoding: .utf8)
    for scale in scales {
        let dir = out.appendingPathComponent("png/\(scale == 1 ? "1x-18px" : "16x-288px")/\(item.folder)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try png(cells, scale: scale, to: dir.appendingPathComponent("\(item.name).png"))
    }
}

// 总览图：所有样子排在一张浅灰底的图上（8 倍，每格之间留 1 格空），方便一眼挑。
do {
    let scale = 8, columns = 10, cell = grid + 2
    let rows = (items.count + columns - 1) / columns
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let width = columns * cell * scale, height = rows * cell * scale
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setShouldAntialias(false)
    ctx.setFillColor(CGColor(colorSpace: space, components: [0.92, 0.92, 0.93, 1])!)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for (index, item) in items.enumerated() {
        let cells = rasterize(item.patches)
        let ox = (index % columns) * cell + 1, oy = (index / columns) * cell + 1
        for y in 0..<grid {
            for x in 0..<grid {
                guard let ch = cells[y][x], let (r, g, b) = palette[ch] else { continue }
                ctx.setFillColor(CGColor(colorSpace: space, components: [r, g, b, 1])!)
                let gy = oy + y
                ctx.fill(CGRect(x: (ox + x) * scale, y: height - (gy + 1) * scale, width: scale, height: scale))
            }
        }
    }
    let dest = CGImageDestinationCreateWithURL(out.appendingPathComponent("sheet.png") as CFURL,
                                               UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    // 总览图里的顺序，对照文件名用。
    let order = items.enumerated().map { "\($0.offset + 1)\t\($0.element.folder)/\($0.element.name)" }
    try (order.joined(separator: "\n") + "\n").write(to: out.appendingPathComponent("sheet-order.txt"), atomically: true, encoding: .utf8)
}

// 调色板，给别的项目对色用。
let paletteJSON = palette.keys.sorted().map { "  \"\($0)\": \"\(hex($0))\"" }.joined(separator: ",\n")
try "{\n\(paletteJSON)\n}\n".write(to: out.appendingPathComponent("palette.json"), atomically: true, encoding: .utf8)

print("导出 \(items.count) 种样子 → \(out.path)")
