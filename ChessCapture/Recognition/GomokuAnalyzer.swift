//
//  GomokuAnalyzer.swift
//  ChessCapture
//
//  五子棋局面分析：给出一手棋的建议（落点 + 原因 + 候选）。
//  纯本地计算，不联网、不需要模型，几百毫秒内出结果，适合自己跟朋友下棋时对照用。
//
//  算法思路（启发式，够用且可读）：
//  1. 对每个「空点」分别算两种分数：
//     - 我方下在这里能得到多少分（进攻价值）
//     - 对手下在这里能得到多少分（防守价值，也就是我必须堵的价值）
//  2. 评分方式：假设棋子落在这个点，沿 4 个方向（横、竖、两条斜线）统计
//     「连续同色子数 + 两端是否被堵」，查表得到棋型分（五连 > 活四 > 冲四 > 活三 …）。
//  3. 综合分 = 进攻分 + 防守分 × 0.9（略偏进攻，堵点优先级略低于自己成杀）。
//  4. 只考虑已有棋子周围 2 格内的空点，空盘直接推荐天元。
//

import Foundation

/// 一手棋的建议
struct GomokuAdvice {

    /// 候选落点
    struct Candidate: Identifiable {
        let id = UUID()
        /// 行（从 0 开始，0 是棋盘最上面）
        let row: Int
        /// 列（从 0 开始，0 是棋盘最左边）
        let column: Int
        /// 综合分，越大越优先
        let score: Int
        /// 为什么推荐这里
        let reason: String

        /// 显示用的坐标：列在前、行在后，符合棋友习惯
        var coordinateText: String { "第 \(column + 1) 列 第 \(row + 1) 行" }
    }

    /// 盘上已经出现的「3 连 / 4 连」威胁（双方都算，按紧急程度排序）
    struct Threat: Identifiable {
        let id = UUID()
        /// true = 我方连子（该趁机做杀）；false = 对手连子（该堵）
        let mine: Bool
        /// 连子数：3 或 4
        let count: Int
        /// 两端还有几端是空的
        let openEnds: Int
        /// 连子位置的人话描述，例如「第 5–7 列 · 第 9 行」
        let label: String
        /// 该下手 / 该堵的点
        let keyPoints: [(row: Int, column: Int)]
        /// 一句话怎么办
        let hint: String
    }

    /// 最推荐的一手
    let best: Candidate?
    /// 前几名候选（最多 5 个）
    let candidates: [Candidate]
    /// 一句话总结，直接显示在界面上
    let summary: String
    /// 盘上的 3 连 / 4 连清单
    let threats: [Threat]
}

/// 五子棋分析器（全部静态方法，无状态，随便调）
enum GomokuAnalyzer {

    /// 棋子标识统一取 GomokuBoard 里的常量，避免两份定义
    static let blackStone = GomokuBoard.black
    static let whiteStone = GomokuBoard.white

    /// 四个方向：横、竖、右下斜、右上斜
    private static let directions = [(0, 1), (1, 0), (1, 1), (1, -1)]

    /// 棋型分值表
    private enum Score {
        static let five = 1_000_000        // 五连，直接赢
        static let openFour = 100_000      // 活四，对手挡不住
        static let four = 12_000           // 冲四（一端被堵）
        static let openThree = 9_000       // 活三
        static let three = 900             // 眠三
        static let openTwo = 600           // 活二
        static let two = 80                // 眠二
        static let openOne = 30            // 单子（两侧有空）
        static let one = 8                 // 单子（一侧被堵）
    }

    /// 主入口
    /// - Parameters:
    ///   - grid: 盘面，行×列，`"黑"` / `"白"` 为棋子，`nil` 为空点
    ///   - aiSide: 我执哪一方（默认白棋）
    static func analyze(grid: [[String?]], aiSide: String = whiteStone) -> GomokuAdvice {
        let rows = grid.count
        guard rows > 0 else {
            return GomokuAdvice(best: nil, candidates: [], summary: "还没有盘面数据", threats: [])
        }
        let cols = grid[0].count
        let opponent = (aiSide == blackStone) ? whiteStone : blackStone
        let foundThreats = threats(in: grid, aiSide: aiSide)

        // 空盘：直接推荐天元
        if !hasAnyStone(grid) {
            let centerRow = rows / 2
            let centerCol = cols / 2
            let candidate = GomokuAdvice.Candidate(
                row: centerRow, column: centerCol, score: 0,
                reason: "空盘开局，天元最稳"
            )
            return GomokuAdvice(
                best: candidate,
                candidates: [candidate],
                summary: "盘面为空，先下天元（\(candidate.coordinateText)）",
                threats: []
            )
        }

        // 逐个空点评分
        var scored: [GomokuAdvice.Candidate] = []
        for r in 0..<rows {
            for c in 0..<cols {
                guard grid[r][c] == nil else { continue }
                // 只算已有棋子附近的点，离得太远没有意义
                guard hasNeighborStone(grid, row: r, column: c, distance: 2) else { continue }

                let attack = evaluatePoint(grid, row: r, column: c, side: aiSide)
                let defend = evaluatePoint(grid, row: r, column: c, side: opponent)
                let total = attack + Int(Double(defend) * 0.9)
                guard total > 0 else { continue }

                scored.append(
                    GomokuAdvice.Candidate(
                        row: r, column: c, score: total,
                        reason: explain(attack: attack, defend: defend)
                    )
                )
            }
        }

        guard let best = scored.max(by: { $0.score < $1.score }) else {
            return GomokuAdvice(best: nil, candidates: [], summary: "没有可下的空点（可能已满盘）", threats: foundThreats)
        }

        let top = Array(scored.sorted { $0.score > $1.score }.prefix(5))
        let summary = "建议下在 \(best.coordinateText)：\(best.reason)"

        return GomokuAdvice(best: best, candidates: top, summary: summary, threats: foundThreats)
    }

    // MARK: - 评分

    /// 假设 `side` 落在 (row, column)，四个方向的棋型分之和
    private static func evaluatePoint(_ grid: [[String?]], row: Int, column: Int, side: String) -> Int {
        var total = 0
        for (dr, dc) in directions {
            total += lineScore(grid, row: row, column: column, dr: dr, dc: dc, side: side)
        }
        return total
    }

    /// 单个方向上的棋型分：先数连子数与两端空位，再查表
    private static func lineScore(_ grid: [[String?]], row: Int, column: Int,
                                  dr: Int, dc: Int, side: String) -> Int {
        var count = 1          // 包含假设落下的这一颗
        var openEnds = 0       // 两端还有几端是空的

        // 正向
        var r = row + dr
        var c = column + dc
        while inBounds(grid, r, c), grid[r][c] == side {
            count += 1
            r += dr
            c += dc
        }
        if inBounds(grid, r, c), grid[r][c] == nil { openEnds += 1 }

        // 反向
        r = row - dr
        c = column - dc
        while inBounds(grid, r, c), grid[r][c] == side {
            count += 1
            r -= dr
            c -= dc
        }
        if inBounds(grid, r, c), grid[r][c] == nil { openEnds += 1 }

        switch (count, openEnds) {
        case (5..., _):     return Score.five
        case (4, 2):        return Score.openFour
        case (4, 1):        return Score.four
        case (3, 2):        return Score.openThree
        case (3, 1):        return Score.three
        case (2, 2):        return Score.openTwo
        case (2, 1):        return Score.two
        case (1, 2):        return Score.openOne
        case (1, 1):        return Score.one
        default:            return 0
        }
    }

    /// 把攻防分数翻译成人话
    private static func explain(attack: Int, defend: Int) -> String {
        if attack >= Score.five { return "下这里直接成五，胜负立分" }
        if defend >= Score.five { return "必须堵：对手下这里就成五了" }
        if attack >= Score.openFour { return "下这里成活四，对手挡不住" }
        if defend >= Score.openFour { return "必须堵：对手下这里成活四" }
        if attack >= Score.four { return "冲四，逼对手来挡" }
        if defend >= Score.four { return "要堵：对手这里能冲四" }
        if attack >= Score.openThree { return "做成活三，下一手可以叫杀" }
        if defend >= Score.openThree { return "建议堵：对手这里能成活三" }
        if attack >= Score.three { return "延伸自己的棋形" }
        if defend >= Score.three { return "顺手限制对手的棋形" }
        return "扩展空间，保持连接"
    }

    // MARK: - 3 连 / 4 连威胁扫描

    /// 扫全盘，找出所有长度 3 或 4 的同色连子段（两端至少有一端是空的），按紧急程度排序
    static func threats(in grid: [[String?]], aiSide: String) -> [GomokuAdvice.Threat] {
        guard !grid.isEmpty, let cols = grid.first?.count else { return [] }
        var result: [GomokuAdvice.Threat] = []

        for (dr, dc) in directions {
            for r in 0..<grid.count {
                for c in 0..<cols {
                    guard let side = grid[r][c] else { continue }
                    // 从连子段的第一个子开始统计，避免同一段被重复记录
                    if inBounds(grid, r - dr, c - dc), grid[r - dr][c - dc] == side { continue }

                    var count = 1
                    var nr = r + dr
                    var nc = c + dc
                    while inBounds(grid, nr, nc), grid[nr][nc] == side {
                        count += 1
                        nr += dr
                        nc += dc
                    }
                    guard count == 3 || count == 4 else { continue }

                    // 两端空位就是该下手 / 该堵的点
                    var ends: [(row: Int, column: Int)] = []
                    if inBounds(grid, r - dr, c - dc), grid[r - dr][c - dc] == nil {
                        ends.append((r - dr, c - dc))
                    }
                    if inBounds(grid, nr, nc), grid[nr][nc] == nil {
                        ends.append((nr, nc))
                    }
                    guard !ends.isEmpty else { continue }
                    // 两端都被堵死的三连基本没威胁，不提示
                    if count == 3 && ends.count == 1 { continue }

                    let endRow = r + dr * (count - 1)
                    let endCol = c + dc * (count - 1)
                    let mine = (side == aiSide)
                    let label = spanText(r1: r, c1: c, r2: endRow, c2: endCol)
                    let hint = hintText(count: count, ends: ends, mine: mine)
                    result.append(
                        GomokuAdvice.Threat(
                            mine: mine, count: count, openEnds: ends.count,
                            label: label, keyPoints: ends, hint: hint
                        )
                    )
                }
            }
        }

        // 排序：我能成五 > 对手冲四 > 我的活三 > 对手活三
        return result.sorted { lhs, rhs in
            rank(lhs) > rank(rhs)
        }
    }

    private static func rank(_ threat: GomokuAdvice.Threat) -> Int {
        if threat.mine { return threat.count == 4 ? 100 : 60 }
        return threat.count == 4 ? 90 : 50
    }

    /// 连子段的人话描述
    private static func spanText(r1: Int, c1: Int, r2: Int, c2: Int) -> String {
        let minR = min(r1, r2) + 1
        let maxR = max(r1, r2) + 1
        let minC = min(c1, c2) + 1
        let maxC = max(c1, c2) + 1
        if r1 == r2 { return "第 \(minC)–\(maxC) 列 · 第 \(r1 + 1) 行" }
        if c1 == c2 { return "第 \(minR)–\(maxR) 行 · 第 \(c1 + 1) 列" }
        return "(\(minC),\(minR)) → (\(maxC),\(maxR))"
    }

    private static func hintText(count: Int, ends: [(row: Int, column: Int)], mine: Bool) -> String {
        func point(_ p: (row: Int, column: Int)) -> String { "(\(p.column + 1),\(p.row + 1))" }
        if mine {
            if count == 4 {
                if ends.count == 2 { return "我方活四，随便下一端就成五：\(point(ends[0])) 或 \(point(ends[1]))" }
                return "我方冲四，下 \(point(ends[0])) 直接成五"
            }
            if ends.count == 2 { return "我方活三，下 \(point(ends[0])) 或 \(point(ends[1])) 立刻变活四" }
            return "我方眠三，下 \(point(ends[0])) 变冲四"
        } else {
            if count == 4 {
                if ends.count == 2 { return "对手活四，已经挡不住了，只能先堵 \(point(ends[0]))" }
                return "对手冲四，必须堵 \(point(ends[0]))，不然下一手就成五"
            }
            if ends.count == 2 { return "对手活三，先堵 \(point(ends[0])) 或 \(point(ends[1]))" }
            return "对手眠三，顺手堵 \(point(ends[0]))"
        }
    }

    // MARK: - 小工具

    /// 坐标是否在盘内
    private static func inBounds(_ grid: [[String?]], _ row: Int, _ col: Int) -> Bool {
        row >= 0 && row < grid.count && col >= 0 && col < (grid.first?.count ?? 0)
    }

    /// 盘上是否已经有棋子
    private static func hasAnyStone(_ grid: [[String?]]) -> Bool {
        grid.contains { row in row.contains { $0 != nil } }
    }

    /// 该点周围 `distance` 格内是否有棋子（用来过滤无关空点）
    private static func hasNeighborStone(_ grid: [[String?]], row: Int, column: Int, distance: Int) -> Bool {
        for dr in -distance...distance {
            for dc in -distance...distance {
                if dr == 0 && dc == 0 { continue }
                let r = row + dr
                let c = column + dc
                if inBounds(grid, r, c), grid[r][c] != nil { return true }
            }
        }
        return false
    }
}
