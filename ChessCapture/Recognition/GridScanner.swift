//
//  GridScanner.swift
//  ChessCapture
//
//  从一帧屏幕画面里找出五子棋盘面：定位 15×15 网格 → 采样每个交叉点 → 判黑白。
//  纯手写像素处理，不用 CoreImage / Vision，扩展（内存 50MB 上限）里也能跑。
//
//  思路：
//  1. 缩到长边约 420 像素；
//  2. 逐列/逐行求「左右邻居亮度差」的累加，棋盘的格线会在这些累加值上出现等距峰；
//  3. 暴力搜索「15 条等距峰」的最佳间距和起点，得到 15 条纵线 + 15 条横线；
//  4. 在每个交点取一个半径约 1/3 格距的方块，算平均色；
//  5. 以所有交点平均色的中位数当「空棋盘底色」，比底色暗很多 = 黑子，
//     明显偏离底色、且不暖（木色偏红）= 白子。
//
//  阈值都在下面几个常量里，按你实际用的那个 App 的截图再调即可。
//

import CoreVideo
import Foundation

enum GridScanner {

    // MARK: 可调参数

    /// 处理用的长边像素，越大越准、越慢
    private static let workingSide = 420
    /// 判定线条「够不够明显」，板子不在画面里时会因为这个被拒
    private static let lineStrengthThreshold: Float = 12
    /// 棋盘宽度占画面短边的比例范围，用来限定格距搜索区间
    private static let boardMinRatio = 0.45
    private static let boardMaxRatio = 0.98
    /// 黑子：亮度低于底色的倍数
    private static let blackRatio: Float = 0.62
    /// 白子：色偏（R-B）低于底色的倍数，且亮度不能太暗
    private static let whiteWarmthRatio: Float = 0.45

    // MARK: 主入口

    static func scan(pixelBuffer: CVPixelBuffer) -> [[String?]]? {
        guard let pixels = downsample(pixelBuffer) else { return nil }

        guard let columns = findLines(pixels: pixels, vertical: true),
              let rows = findLines(pixels: pixels, vertical: false) else { return nil }

        let columnSpacing = averageSpacing(columns)
        let rowSpacing = averageSpacing(rows)
        guard columnSpacing >= 4, rowSpacing >= 4 else { return nil }

        return classify(
            pixels: pixels,
            columns: columns,
            rows: rows,
            radiusX: max(1, Int(columnSpacing * 0.30)),
            radiusY: max(1, Int(rowSpacing * 0.30))
        )
    }

    // MARK: - 像素

    private struct Pixels {
        let width: Int
        let height: Int
        let luminance: [Float]
        let red: [Float]
        let green: [Float]
        let blue: [Float]

        var minDim: Int { min(width, height) }
    }

    private static func downsample(_ pixelBuffer: CVPixelBuffer) -> Pixels? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }

        let sourceWidth = CVPixelBufferGetWidth(pixelBuffer)
        let sourceHeight = CVPixelBufferGetHeight(pixelBuffer)
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let step = max(1, max(sourceWidth, sourceHeight) / workingSide)

        let width = sourceWidth / step
        let height = sourceHeight / step
        guard width > 60, height > 60 else { return nil }

        var luminance = [Float](repeating: 0, count: width * height)
        var red = [Float](repeating: 0, count: width * height)
        var green = [Float](repeating: 0, count: width * height)
        var blue = [Float](repeating: 0, count: width * height)

        let bytes = base.assumingMemoryBound(to: UInt8.self)

        for y in 0..<height {
            let sourceRow = (y * step) * stride
            for x in 0..<width {
                let offset = sourceRow + (x * step) * 4
                let b = Float(bytes[offset])
                let g = Float(bytes[offset + 1])
                let r = Float(bytes[offset + 2])
                let index = y * width + x
                red[index] = r
                green[index] = g
                blue[index] = b
                luminance[index] = 0.299 * r + 0.587 * g + 0.114 * b
            }
        }

        return Pixels(width: width, height: height, luminance: luminance, red: red, green: green, blue: blue)
    }

    // MARK: - 找 15 条线

    private static func findLines(pixels: Pixels, vertical: Bool) -> [Int]? {
        let count = GomokuBoard.size
        let scores = edgeScores(pixels: pixels, vertical: vertical)
        let limit = vertical ? pixels.width : pixels.height

        let minSpacing = max(3, Int(Double(pixels.minDim) * boardMinRatio / Double(count - 1)))
        let maxSpacing = max(4, Int(Double(pixels.minDim) * boardMaxRatio / Double(count - 1)))
        guard maxSpacing > minSpacing else { return nil }

        var bestScore: Float = 0
        var bestOffset = 0
        var bestSpacing = 0

        for spacing in minSpacing...maxSpacing {
            let span = spacing * (count - 1)
            guard span < limit else { continue }
            let lastOffset = limit - 1 - span
            guard lastOffset >= 0 else { continue }

            for offset in 0...lastOffset {
                var total: Float = 0
                var index = offset
                for _ in 0..<count {
                    total += scores[index]
                    index += spacing
                }
                if total > bestScore {
                    bestScore = total
                    bestOffset = offset
                    bestSpacing = spacing
                }
            }
        }

        guard bestSpacing > 0 else { return nil }
        guard bestScore / Float(count) >= lineStrengthThreshold else { return nil }

        var positions: [Int] = []
        for k in 0..<count {
            positions.append(bestOffset + k * bestSpacing)
        }
        return positions
    }

    private static func edgeScores(pixels: Pixels, vertical: Bool) -> [Float] {
        if vertical {
            var scores = [Float](repeating: 0, count: pixels.width)
            guard pixels.width > 2 else { return scores }
            for x in 1..<(pixels.width - 1) {
                var total: Float = 0
                for y in 0..<pixels.height {
                    let index = y * pixels.width + x
                    total += abs(pixels.luminance[index + 1] - pixels.luminance[index - 1])
                }
                scores[x] = total
            }
            return scores
        } else {
            var scores = [Float](repeating: 0, count: pixels.height)
            guard pixels.height > 2 else { return scores }
            for y in 1..<(pixels.height - 1) {
                var total: Float = 0
                let upper = (y - 1) * pixels.width
                let lower = (y + 1) * pixels.width
                for x in 0..<pixels.width {
                    total += abs(pixels.luminance[lower + x] - pixels.luminance[upper + x])
                }
                scores[y] = total
            }
            return scores
        }
    }

    private static func averageSpacing(_ positions: [Int]) -> Double {
        guard let first = positions.first, let last = positions.last, positions.count > 1 else { return 0 }
        return Double(last - first) / Double(positions.count - 1)
    }

    // MARK: - 交点判色

    private static func classify(
        pixels: Pixels,
        columns: [Int],
        rows: [Int],
        radiusX: Int,
        radiusY: Int
    ) -> [[String?]]? {

        let count = GomokuBoard.size
        var patchLuminance = [Float](repeating: 0, count: count * count)
        var patchWarmth = [Float](repeating: 0, count: count * count)

        for (rowIndex, y) in rows.enumerated() {
            for (columnIndex, x) in columns.enumerated() {
                var sumR: Float = 0
                var sumG: Float = 0
                var sumB: Float = 0
                var samples: Float = 0

                let y0 = max(0, y - radiusY)
                let y1 = min(pixels.height - 1, y + radiusY)
                let x0 = max(0, x - radiusX)
                let x1 = min(pixels.width - 1, x + radiusX)

                for yy in y0...y1 {
                    let rowStart = yy * pixels.width
                    for xx in x0...x1 {
                        let index = rowStart + xx
                        sumR += pixels.red[index]
                        sumG += pixels.green[index]
                        sumB += pixels.blue[index]
                        samples += 1
                    }
                }
                guard samples > 0 else { return nil }

                let r = sumR / samples
                let g = sumG / samples
                let b = sumB / samples
                let index = rowIndex * count + columnIndex
                patchLuminance[index] = 0.299 * r + 0.587 * g + 0.114 * b
                patchWarmth[index] = r - b
            }
        }

        let baseLuminance = median(patchLuminance)
        let baseWarmth = median(patchWarmth)
        guard baseLuminance > 20 else { return nil }

        var grid = GomokuBoard.empty()
        var stones = 0

        for r in 0..<count {
            for c in 0..<count {
                let index = r * count + c
                let luminance = patchLuminance[index]
                let warmth = patchWarmth[index]

                if luminance < baseLuminance * blackRatio {
                    grid[r][c] = GomokuBoard.black
                    stones += 1
                } else if warmth < baseWarmth * whiteWarmthRatio, luminance > baseLuminance * 0.92 {
                    grid[r][c] = GomokuBoard.white
                    stones += 1
                }
            }
        }

        // 一颗子都没有（可能没认到棋盘，也可能确实空盘）就不上报
        guard stones >= 1, stones <= 150 else { return nil }
        return grid
    }

    private static func median(_ values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}
