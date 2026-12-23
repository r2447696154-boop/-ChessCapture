//
//  AutoLink.swift
//  ChessCapture
//
//  广播扩展（抓屏）与主 App（悬浮窗）之间的通道。
//  走本机回环 UDP，不用 App Group，所以不需要额外的签名能力，
//  用「全能签」重签也能跑。
//

import Foundation

enum AutoLink {

    /// 扩展往这里发，主 App 在这里收
    static let port: UInt16 = 8899

    /// 盘面报文前缀，防止收到乱七八糟的数据被当成盘面
    static let prefix = "G1:"

    /// 扩展的心跳报文：start=广播已起来；miss=收到画面但没认出棋盘
    static let helloStart = "H1:start"
    static let helloMiss = "H1:miss"

    /// 盘面 → 字符串：15×15，逐行拼接，0 空 / 1 黑 / 2 白
    static func encode(grid: [[String?]]) -> String {
        var text = prefix
        for row in grid {
            for cell in row {
                switch cell {
                case GomokuBoard.black: text.append("1")
                case GomokuBoard.white: text.append("2")
                default: text.append("0")
                }
            }
        }
        return text
    }

    /// 字符串 → 盘面
    static func decode(_ text: String) -> [[String?]]? {
        guard text.hasPrefix(prefix) else { return nil }
        let payload = text.dropFirst(prefix.count)
        let length = GomokuBoard.size * GomokuBoard.size
        guard payload.count == length else { return nil }

        var grid = GomokuBoard.empty()
        var index = payload.startIndex
        for r in 0..<GomokuBoard.size {
            for c in 0..<GomokuBoard.size {
                switch payload[index] {
                case "1": grid[r][c] = GomokuBoard.black
                case "2": grid[r][c] = GomokuBoard.white
                default: grid[r][c] = nil
                }
                index = payload.index(after: index)
            }
        }
        return grid
    }

    static func stoneCount(in grid: [[String?]]) -> Int {
        GomokuBoard.stoneCount(in: grid)
    }
}
