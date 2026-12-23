//
//  PipOverlay.swift
//  ChessCapture
//
//  iOS 上唯一能浮在别的 App 上面的做法是画中画（PiP）。
//  这里把「小棋盘 + 建议」渲染成图片，塞进 AVSampleBufferDisplayLayer 当视频帧，
//  交给 AVPictureInPictureController 显示，于是它能在你玩别的 App 时一直浮着。
//
//  限制（系统决定的，改不了）：
//  - PiP 窗口尺寸固定 16:9，位置可拖但大小不能调；
//  - 窗口里不能点输入，所以对手落子还是得回 App 点一下。
//

import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import SwiftUI
import UIKit

// MARK: - 承载 PiP 的图层视图

final class PipLayerView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
}

struct PipLayerHost: UIViewRepresentable {
    func makeUIView(context: Context) -> PipLayerView {
        let view = PipLayerView()
        view.backgroundColor = .clear
        PipOverlay.shared.attach(layer: view.displayLayer)
        return view
    }

    func updateUIView(_ uiView: PipLayerView, context: Context) {}
}

// MARK: - 悬浮窗控制器

final class PipOverlay: NSObject, ObservableObject {

    static let shared = PipOverlay()

    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?

    /// 一行自检信息，直接显示在界面上，方便排查为什么起不来
    var diagnosticLine: String {
        let supported = AVPictureInPictureController.isPictureInPictureSupported() ? "支持" : "不支持"
        let layerState: String
        switch layer?.status {
        case .some(.unknown): layerState = "未知"
        case .some(.rendering): layerState = "出帧中"
        case .some(.failed): layerState = "失败"
        default: layerState = "未就绪"
        }
        let ready = layer?.isReadyForDisplay == true ? "已就绪" : "未就绪"
        let canStart = controller?.canStartPictureInPicture == true ? "可起窗" : "不可起窗"
        return "画中画\(supported) · 图层\(layerState)/\(ready) · \(canStart) · 起窗\(isRunning ? "成功" : "未成功")"
    }

    private var layer: AVSampleBufferDisplayLayer?
    private var controller: AVPictureInPictureController?
    private var latestContent: OverlayPanel?

    private override init() { super.init() }

    // MARK: 挂载图层

    @MainActor
    func attach(layer: AVSampleBufferDisplayLayer) {
        guard self.layer !== layer else { return }
        self.layer = layer
        layer.contentsScale = UIScreen.main.scale
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: layer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        self.controller = controller
    }

    var isSupported: Bool {
        AVPictureInPictureController.isPictureInPictureSupported() && controller != nil
    }

    // MARK: 开启 / 关闭

    func start() {
        guard let controller = controller else {
            lastError = "还没拿到播放图层，稍后再试"
            return
        }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            lastError = "这台设备不支持画中画"
            return
        }
        activateAudioSession()
        if controller.isPictureInPictureActive {
            isRunning = true
            return
        }
        lastError = nil
        if controller.canStartPictureInPicture {
            controller.startPictureInPicture()
            verifyStarted(after: 1.2, attempt: 0)
        } else {
            waitForReady(attempt: 0)
        }
    }

    /// 图层刚出帧时 canStart 还是 false，这里给它几次机会
    private func waitForReady(attempt: Int) {
        if attempt >= 8 {
            DispatchQueue.main.async { [weak self] in
                self?.lastError = "系统不允许起画中画（图层或设备限制）"
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self = self, let controller = self.controller else { return }
            if controller.isPictureInPictureActive {
                self.isRunning = true
                return
            }
            if controller.canStartPictureInPicture {
                controller.startPictureInPicture()
                self.verifyStarted(after: 1.2, attempt: 0)
            } else {
                self.waitForReady(attempt: attempt + 1)
            }
        }
    }

    /// 起了之后确认一下是不是真的起来了
    private func verifyStarted(after seconds: Double, attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self = self, let controller = self.controller else { return }
            if controller.isPictureInPictureActive {
                self.isRunning = true
                self.lastError = nil
                return
            }
            if attempt >= 2 {
                self.lastError = "调用起窗后系统没反应（canStart=\(controller.canStartPictureInPicture)）"
                return
            }
            if controller.canStartPictureInPicture {
                controller.startPictureInPicture()
                self.verifyStarted(after: 1.2, attempt: attempt + 1)
            } else {
                self.waitForReady(attempt: 0)
            }
        }
    }

    func stop() {
        controller?.stopPictureInPicture()
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }

    // MARK: 更新内容

    @MainActor
    func refresh(grid: [[String?]], advice: GomokuAdvice?) {
        let panel = OverlayPanel(grid: grid, advice: advice)
        latestContent = panel
        render(panel)
    }

    @MainActor
    private func render(_ panel: OverlayPanel) {
        let renderer = ImageRenderer(content: panel)
        renderer.scale = 1
        guard let image = renderer.uiImage, let cgImage = image.cgImage else {
            lastError = "悬浮窗画面渲染失败"
            return
        }
        guard let buffer = makeSampleBuffer(from: cgImage) else {
            lastError = "悬浮窗视频帧生成失败"
            return
        }
        layer?.enqueue(buffer)
        if layer?.status == .failed {
            layer?.flush()
            layer?.enqueue(buffer)
        }
    }

    private func makeSampleBuffer(from cgImage: CGImage) -> CMSampleBuffer? {
        let width = cgImage.width
        let height = cgImage.height
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attributes as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))

        var formatDescription: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescriptionOut: &formatDescription
        )
        guard let format = formatDescription else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 10),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        return sampleBuffer
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension PipOverlay: AVPictureInPictureControllerDelegate {

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async { self.isRunning = true }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async { self.isRunning = false }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        DispatchQueue.main.async {
            self.isRunning = false
            self.lastError = error.localizedDescription
        }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}

// MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

extension PipOverlay: AVPictureInPictureSampleBufferPlaybackDelegate {

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {}

    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {}

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }
}

// MARK: - 悬浮窗里显示的画面（16:9）

struct OverlayPanel: View {

    let grid: [[String?]]
    let advice: GomokuAdvice?

    private let size = GomokuBoard.size
    private let accent = Color(red: 0.70, green: 0.55, blue: 0.98)

    var body: some View {
        HStack(spacing: 18) {
            miniBoard
                .frame(width: 300, height: 300)

            VStack(alignment: .leading, spacing: 10) {
                Text("五子棋辅助")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(accent)

                Text(advice?.best?.coordinateText ?? "还没分析")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(.white)

                Text(advice?.summary ?? "回到 App 摆好盘面，点一次「分析下一手」")
                    .font(.system(size: 17))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(width: 960, height: 540)
        .background(Color(red: 0.09, green: 0.07, blue: 0.16))
    }

    private var miniBoard: some View {
        GeometryReader { geo in
            let sideLength = min(geo.size.width, geo.size.height)
            let padding: CGFloat = 10
            let step = (sideLength - padding * 2) / CGFloat(size - 1)

            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(red: 0.93, green: 0.83, blue: 0.65))

                Canvas { context, _ in
                    var lines = Path()
                    for i in 0..<size {
                        let offset = padding + CGFloat(i) * step
                        lines.move(to: CGPoint(x: padding, y: offset))
                        lines.addLine(to: CGPoint(x: padding + CGFloat(size - 1) * step, y: offset))
                        lines.move(to: CGPoint(x: offset, y: padding))
                        lines.addLine(to: CGPoint(x: offset, y: padding + CGFloat(size - 1) * step))
                    }
                    context.stroke(lines, with: .color(Color.black.opacity(0.32)), lineWidth: 0.6)

                    for r in 0..<size {
                        for c in 0..<size {
                            guard let stone = grid[r][c] else { continue }
                            let center = CGPoint(
                                x: padding + CGFloat(c) * step,
                                y: padding + CGFloat(r) * step
                            )
                            let radius = step * 0.42
                            let rect = CGRect(
                                x: center.x - radius,
                                y: center.y - radius,
                                width: radius * 2,
                                height: radius * 2
                            )
                            context.fill(
                                Path(ellipseIn: rect),
                                with: .color(stone == GomokuBoard.black ? Color.black : Color.white)
                            )
                            context.stroke(
                                Path(ellipseIn: rect),
                                with: .color(Color.black.opacity(0.35)),
                                lineWidth: 0.7
                            )
                        }
                    }

                    if let best = advice?.best {
                        let center = CGPoint(
                            x: padding + CGFloat(best.column) * step,
                            y: padding + CGFloat(best.row) * step
                        )
                        let radius = step * 0.5
                        let ring = CGRect(
                            x: center.x - radius,
                            y: center.y - radius,
                            width: radius * 2,
                            height: radius * 2
                        )
                        context.stroke(Path(ellipseIn: ring), with: .color(Color(red: 0.95, green: 0.25, blue: 0.35)), lineWidth: 2.5)
                    }
                }
                .frame(width: sideLength, height: sideLength)
            }
            .frame(width: sideLength, height: sideLength)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
