//
//  GomokuBoardRecognizer.swift
//  ChessCapture
//
//  五子棋盘面识别：一帧画面 → 15×15 的落子矩阵。
//  没有协议、没有接口层，就是一个类一个方法；真实图像处理直接写在 recognize 里。
//

import CoreVideo
import Foundation

/// 把屏幕画面解析成五子棋盘面
final class GomokuBoardRecognizer {

    /// 最近一次识别出的盘面（行×列，`nil` 为空点）
    private(set) var lastGrid: [[String?]] = GomokuBoard.empty()

    /// 识别一帧画面。
    /// 调用线程：识别专用后台队列（不是主线程），可以放心做图像处理。
    /// 返回：15×15 的矩阵，元素为 `GomokuBoard.black` / `GomokuBoard.white` / `nil`。
    func recognize(pixelBuffer: CVPixelBuffer) -> [[String?]] {
        // ---------------------------------------------------------------
        // 这里是唯一需要写图像算法的地方，按下面顺序实现，每一步都能单独跑通：
        //
        // 1. 转图 + 校正
        //    let ci = CIImage(cvPixelBuffer: pixelBuffer)
        //    用透视变换把倾斜的棋盘拉成正视图（四角坐标可以先手动标定一次）。
        //
        // 2. 找棋盘外框
        //    Vision 的 VNDetectRectanglesRequest 最容易，能直接给出四边形四角。
        //
        // 3. 算 225 个交叉点
        //    外框两条横边各 14 等分、两条竖边各 14 等分，
        //    横竖对应点连线求交，就得到每个交叉点坐标。
        //
        // 4. 判每个交叉点
        //    取交叉点周围 9×9 像素的平均色：
        //      接近木纹底色 → 空（nil）
        //      明显偏暗       → 黑子（GomokuBoard.black）
        //      明显偏亮       → 白子（GomokuBoard.white）
        //    阈值建议用棋盘底色亮度减去固定偏移，比写死数值稳。
        //
        // 5. 组装 grid 返回
        //    var grid = GomokuBoard.empty()
        //    grid[row][col] = 判定结果
        // ---------------------------------------------------------------

        _ = pixelBuffer

        // 占位：返回空盘，保证「采集 → 分析 → 界面」这条链路先跑通
        lastGrid = GomokuBoard.empty()
        return lastGrid
    }
}
