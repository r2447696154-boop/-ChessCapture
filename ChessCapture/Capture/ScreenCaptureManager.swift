//
//  ScreenCaptureManager.swift
//  ChessCapture
//
//  采集与主流程，一个类管到底（没有接口层，没有协议）：
//
//    开始采集 → SCContentSharingPicker 选采集源 → SCStream 起流
//    → 每帧回调 → 预览图（12fps）
//                └→ FrameSampler 抽帧（0.3s 一次）→ GomokuBoardRecognizer 识别盘面
//                                                        → GomokuAnalyzer 算下一手
//                                                        → 回主线程刷新界面
//
//  所有异常都落到 state 上，界面据此提示，不会出现「显示采集中但其实已经停了」。
//

import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import SwiftUI
import UIKit

// MARK: - 采集状态

/// 采集流程状态
enum CaptureState: Equatable {
    case idle
    case pickingSource
    case starting
    case capturing
    /// 被系统中断（用户点了采集胶囊的停止、锁屏、被其他 App 抢占）
    case interrupted(String)
    /// 出错（选择器起不来、SCStream 报错）
    case failed(String)

    /// 状态文字
    var title: String {
        switch self {
        case .idle: return "空闲"
        case .pickingSource: return "等待选择采集源…"
        case .starting: return "正在启动采集…"
        case .capturing: return "采集中"
        case .interrupted: return "已中断"
        case .failed: return "出错"
        }
    }

    /// 是否进行中（用来禁用重复点击）
    var isRunning: Bool {
        switch self {
        case .pickingSource, .starting, .capturing: return true
        case .idle, .interrupted, .failed: return false
        }
    }

    /// 附加说明（中断 / 错误原因）
    var detail: String? {
        switch self {
        case .interrupted(let reason), .failed(let reason): return reason
        default: return nil
        }
    }

    /// 状态点颜色
    var tint: Color {
        switch self {
        case .idle: return .secondary
        case .pickingSource, .starting: return .orange
        case .capturing: return .green
        case .interrupted: return .orange
        case .failed: return .red
        }
    }
}

// MARK: - 采集管理器

/// 屏幕采集 + 五子棋分析的主控制器
@MainActor
final class ScreenCaptureManager: NSObject, ObservableObject {

    // MARK: 对外状态

    @Published private(set) var state: CaptureState = .idle
    /// 预览图（约 12fps）
    @Published private(set) var previewImage: UIImage?
    /// 累计收到的帧数
    @Published private(set) var receivedFrameCount = 0
    /// 最近识别出的盘面（15×15）
    @Published private(set) var grid: [[String?]] = GomokuBoard.empty()
    /// 盘面棋子数量
    @Published private(set) var stoneCount = 0
    /// 最近一次分析出的落点建议
    @Published private(set) var advice: GomokuAdvice?
    /// 事件日志
    @Published private(set) var timeline: [String] = []

    // MARK: 内部对象

    /// 抽帧器
    private let sampler = FrameSampler()
    /// 盘面识别器
    private let recognizer = GomokuBoardRecognizer()
    /// 正在运行的采集流
    private var stream: SCStream?
    /// 采样串行队列
    private let sampleQueue = DispatchQueue(label: "com.oniyy.chesscapture.samples", qos: .userInitiated)
    /// 预览图节流
    private let previewThrottle = FrameThrottle(interval: 1.0 / 12.0)
    /// 收帧计数
    private let frameCounter = FrameCounter()

    // MARK: 初始化

    override init() {
        super.init()

        // 抽帧后要做的事：识别 → 分析 → 回主线程刷新
        sampler.onFrame = { [weak self] pixelBuffer in
            guard let self else { return }

            // 后台队列：识别盘面
            let recognized = self.recognizer.recognize(pixelBuffer: pixelBuffer)
            // 后台队列：算下一手
            let suggestion = GomokuAnalyzer.analyze(grid: recognized, aiSide: GomokuBoard.white)

            Task { @MainActor in
                self.apply(grid: recognized, advice: suggestion)
            }
        }

        appendLog("应用就绪，等待开始采集")
    }

    // MARK: - 公开操作

    /// 开始采集：拉系统选择器让用户挑采集源
    func startCapture() {
        guard !state.isRunning else { return }

        teardownStream()
        previewImage = nil
        grid = GomokuBoard.empty()
        stoneCount = 0
        advice = nil
        receivedFrameCount = 0
        frameCounter.reset()
        previewThrottle.reset()
        sampler.restart()

        state = .pickingSource
        appendLog("拉起系统采集源选择器…")

        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.add(self)

        // 只要画面，麦克风和摄像头浮层都关掉
        var configuration = SCContentSharingPickerConfiguration()
        configuration.showsMicrophoneControl = false
        configuration.showsCameraControl = false
        picker.defaultConfiguration = configuration
        picker.maximumStreamCount = 1
        picker.isActive = true

        // 系统级选择器：可以选到棋盘 App 的窗口或整块屏幕
        picker.present()
    }

    /// 停止采集
    func stopCapture() {
        let currentStream = stream
        stream = nil
        SCContentSharingPicker.shared.isActive = false
        SCContentSharingPicker.shared.remove(self)

        guard let currentStream else {
            state = .idle
            appendLog("当前没有正在运行的采集")
            return
        }

        appendLog("正在停止采集…")
        let output = self as SCStreamOutput
        Task {
            do {
                try await currentStream.stopCapture()
            } catch {
                // 停流出错通常是流已经自己结束了，这里只记录
                appendLog("停止采集时收到系统提示：\(error.localizedDescription)")
            }
            try? currentStream.removeStreamOutput(output, type: .screen)
            state = .idle
            appendLog("已停止采集，共收到 \(receivedFrameCount) 帧")
        }
    }

    /// 清空日志
    func clearTimeline() {
        timeline.removeAll()
    }

    // MARK: - 结果处理

    /// 把识别结果和分析结论显示到界面上（主线程）
    private func apply(grid newGrid: [[String?]], advice newAdvice: GomokuAdvice) {
        grid = newGrid
        stoneCount = GomokuBoard.stoneCount(in: newGrid)
        advice = newAdvice
    }

    // MARK: - 建立采集流

    /// 用户选好采集源后建流
    private func beginStream(with filter: SCContentFilter) {
        state = .starting
        appendLog("已选择采集源，开始建立采集流…")

        // 10fps 够用、省电；BGRA 像素格式方便 CoreImage / Vision 处理
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = max(2, Int(filter.contentRect.width * scale))
        configuration.height = max(2, Int(filter.contentRect.height * scale))
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 10)
        configuration.queueDepth = 6
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        configuration.capturesAudio = false

        let newStream = SCStream(filter: filter, configuration: configuration, delegate: self)

        do {
            try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        } catch {
            state = .failed("添加画面输出失败：\(error.localizedDescription)")
            appendLog("添加画面输出失败：\(error.localizedDescription)")
            return
        }

        stream = newStream

        Task {
            do {
                try await newStream.startCapture()
                state = .capturing
                appendLog("采集已开始（\(configuration.width)×\(configuration.height)，上限 10fps）")
            } catch {
                stream = nil
                SCContentSharingPicker.shared.isActive = false
                state = .failed("启动采集失败：\(error.localizedDescription)")
                appendLog("启动采集失败：\(error.localizedDescription)")
            }
        }
    }

    /// 拆掉当前流（不改变 state）
    private func teardownStream() {
        guard let currentStream = stream else { return }
        stream = nil
        let output = self as SCStreamOutput
        Task {
            try? await currentStream.stopCapture()
            try? currentStream.removeStreamOutput(output, type: .screen)
        }
    }

    // MARK: - 日志

    /// 追加一条带时间的日志，最多留 20 条
    func appendLog(_ text: String) {
        let line = "[\(ScreenCaptureManager.logFormatter.string(from: Date()))] \(text)"
        timeline.append(line)
        if timeline.count > 20 {
            timeline.removeFirst(timeline.count - 20)
        }
    }

    private static let logFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}

// MARK: - SCContentSharingPickerObserver
//
// 回调在系统线程，统一 nonisolated + 切主线程

extension ScreenCaptureManager: SCContentSharingPickerObserver {

    /// 用户选好了采集源
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker,
                                          didUpdateWith filter: SCContentFilter,
                                          for stream: SCStream?) {
        Task { @MainActor in
            // 系统若给了已有流，先停掉，避免两条流同时跑
            if let existing = stream {
                try? await existing.stopCapture()
            }
            self.beginStream(with: filter)
        }
    }

    /// 用户点了取消：正常操作，不当错误
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker,
                                          didCancelFor stream: SCStream?) {
        Task { @MainActor in
            picker.isActive = false
            picker.remove(self)
            self.state = .idle
            self.appendLog("已取消采集源选择，未开始采集")
        }
    }

    /// 选择器启动失败
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in
            SCContentSharingPicker.shared.isActive = false
            SCContentSharingPicker.shared.remove(self)
            self.state = .failed("采集选择器启动失败：\(error.localizedDescription)")
            self.appendLog("采集选择器启动失败：\(error.localizedDescription)")
        }
    }
}

// MARK: - SCStreamOutput
//
// 画面帧回调，跑在 sampleQueue（后台串行队列）

extension ScreenCaptureManager: SCStreamOutput {

    nonisolated func stream(_ stream: SCStream,
                            didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                            of outputType: SCStreamOutputType) {
        guard outputType == .screen,
              sampleBuffer.isValid,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        // 只处理完整帧：屏幕静止 / 被遮挡时会有空白帧，交给识别只会得到垃圾结果
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let rawStatus = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: rawStatus),
           status != .complete {
            return
        }

        // ① 抽帧 → 识别 → 分析（sampler 内部限流 0.3 秒一次）
        sampler.consume(pixelBuffer: pixelBuffer)

        // ② 预览图，节流到约 12fps
        guard previewThrottle.shouldPass() else { return }
        let count = frameCounter.increment()
        let image = FramePreviewRenderer.makeImage(from: pixelBuffer)

        Task { @MainActor in
            self.receivedFrameCount = count
            if let image {
                self.previewImage = image
            }
        }
    }
}

// MARK: - SCStreamDelegate
//
// 采集中断：系统胶囊停止、锁屏、被抢占

extension ScreenCaptureManager: SCStreamDelegate {

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            self.handleStreamStopped(error: error)
        }
    }

    private func handleStreamStopped(error: Error) {
        stream = nil
        SCContentSharingPicker.shared.isActive = false

        let nsError = error as NSError
        // -3801 = 用户主动停止（SCStreamError.userStopped），属于正常结束
        if nsError.code == -3801 {
            state = .interrupted("采集已被停止（系统胶囊或用户操作），点「开始采集」可重新开始")
            appendLog("采集被用户停止")
        } else {
            state = .interrupted("采集中断：\(nsError.localizedDescription)")
            appendLog("采集中断：\(nsError.localizedDescription)")
        }
    }
}
