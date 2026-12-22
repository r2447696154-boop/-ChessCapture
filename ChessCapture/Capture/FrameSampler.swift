//
//  FrameSampler.swift
//  ChessCapture
//
//  采集线程与识别之间的桥：抽帧 + 跨线程安全 + 预览图渲染。
//  没有回调协议，就是一个闭包 onFrame。
//

import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import UIKit

/// 简单节流器：控制「最快多久放行一次」
final class FrameThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private let interval: CFAbsoluteTime
    private var lastTime: CFAbsoluteTime = 0

    /// - Parameter interval: 最小间隔（秒）
    init(interval: CFAbsoluteTime) {
        self.interval = interval
    }

    /// 到了允许放行的时间点返回 true
    func shouldPass() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastTime >= interval {
            lastTime = now
            return true
        }
        return false
    }

    /// 重置计时（重新开始采集时调用）
    func reset() {
        lock.lock()
        lastTime = 0
        lock.unlock()
    }
}

/// 跨线程自增计数器
final class FrameCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    func reset() {
        lock.lock()
        value = 0
        lock.unlock()
    }
}

/// 抽帧器：采集回调里每帧都来，真正做识别的只有 0.3 秒一次
final class FrameSampler: @unchecked Sendable {

    /// 抽出来的帧交给谁（在识别队列上调用）
    var onFrame: ((CVPixelBuffer) -> Void)?

    /// 送识别的最小间隔
    private let throttle = FrameThrottle(interval: 0.3)
    /// 识别专用串行队列：保证识别不会被并发调用
    private let recognizeQueue = DispatchQueue(label: "com.oniyy.chesscapture.recognize",
                                              qos: .userInitiated)

    /// 重新开始采集时重置节流
    func restart() {
        throttle.reset()
    }

    /// 采集线程回调入口
    func consume(pixelBuffer: CVPixelBuffer) {
        guard throttle.shouldPass(), let handler = onFrame else { return }
        recognizeQueue.async {
            handler(pixelBuffer)
        }
    }
}

/// 预览图渲染（CIContext 创建成本高，全局复用一个）
enum FramePreviewRenderer {

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// 像素缓冲 → 可显示的图片
    static func makeImage(from pixelBuffer: CVPixelBuffer) -> UIImage? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
