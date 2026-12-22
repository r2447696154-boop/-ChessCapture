//
//  GomokuBoard.swift
//  ChessCapture
//
//  五子棋棋盘的固定规格与棋子标识。
//  全项目只有这一份定义，识别、分析、界面都用它，不做任何协议抽象。
//

import Foundation

/// 五子棋棋盘常量
enum GomokuBoard {

    /// 棋盘是 15×15 个交叉点
    static let size = 15

    /// 棋子标识：黑
    static let black = "黑"
    /// 棋子标识：白
    static let white = "白"

    /// 生成一个空棋盘：15 行 × 15 列，`nil` 表示该点没有子
    static func empty() -> [[String?]] {
        Array(repeating: Array(repeating: nil, count: size), count: size)
    }

    /// 统计盘面上的棋子数量
    static func stoneCount(in grid: [[String?]]) -> Int {
        grid.reduce(0) { partial, row in partial + row.compactMap { $0 }.count }
    }
}
