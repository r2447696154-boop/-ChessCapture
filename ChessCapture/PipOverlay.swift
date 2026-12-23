//
//  PipOverlay.swift
//  ChessCapture
//
//  悬浮窗用的是 iOS 的画中画：把「小棋盘 + 建议」做成一个真正的界面塞进画中画窗口，
//  于是它能一直浮在别的 App 上面，而且内容会实时跟着变（不用再一帧帧塞图片）。
//
//  限制（系统决定的，改不了）：窗口比例固定 16:9，位置能拖、大小不能调。
//

import AVFoundation
import AVKit
import SwiftUI
import UIKit

// MARK: - 悬浮窗要显示的数据

final class PanelStore: ObservableObject {
    @Published var grid: [[String?]] = GomokuBoard.empty()
    @Published var advice: GomokuAdvice?
}

struct LivePanel: View {
    @ObservedObject var store: PanelStore

    var body: some View {
        OverlayPanel(grid: store.grid, advice: store.advice)
    }
}

// MARK: - 把 960×540 的面板缩放进任意尺寸的框

final class PanelBoxView: UIView {

    private let host: UIHostingController<AnyView>

    init(store: PanelStore) {
        host = UIHostingController(rootView: AnyView(LivePanel(store: store)))
        super.init(frame: .zero)
        backgroundColor = .clear
        clipsToBounds = true
        host.view.backgroundColor = .clear
        host.view.frame = CGRect(x: 0, y: 0, width: 960, height: 540)
        addSubview(host.view)
    }

    required init?(coder: NSCoder) { fatalError("不支持 storyboard") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let scale = min(bounds.width / 960, bounds.height / 540)
        host.view.transform = CGAffineTransform(scaleX: scale, y: scale)
        host.view.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}

/// 界面里的「悬浮窗预览」卡：显示的就是画中画里的那块画面，同时作为画中画的源视图
struct PipPreviewHost: UIViewRepresentable {
    func makeUIView(context: Context) -> PanelBoxView {
        let view = PanelBoxView(store: PipOverlay.shared.store)
        PipOverlay.shared.attachSourceView(view)
        return view
    }

    func updateUIView(_ uiView: PanelBoxView, context: Context) {}
}

// MARK: - 悬浮窗控制器

final class PipOverlay: NSObject, ObservableObject {

    static let shared = PipOverlay()

    let store = PanelStore()

    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?

    /// 一行自检信息，直接显示在界面上，方便排查为什么起不来
    var diagnosticLine: String {
        let supported = AVPictureInPictureController.isPictureInPictureSupported() ? "支持" : "不支持"
        let source = controller == nil ? "源未就绪" : "源就绪"
        let active = controller?.isPictureInPictureActive == true ? "已激活" : "未激活"
        return "画中画\(supported) · \(source) · \(active)"
    }

    private weak var sourceView: UIView?
    private var controller: AVPictureInPictureController?
    private var contentVC: AVPictureInPictureVideoCallViewController?

    private override init() { super.init() }

    // MARK: 挂载源视图

    @MainActor
    func attachSourceView(_ view: UIView) {
        guard sourceView !== view else { return }
        sourceView = view
        buildController()
    }

    @MainActor
    private func buildController() {
        guard let sourceView = sourceView else { return }
        let vc = AVPictureInPictureVideoCallViewController()
        vc.preferredContentSize = CGSize(width: 640, height: 360)
        let box = PanelBoxView(store: store)
        box.frame = CGRect(x: 0, y: 0, width: 640, height: 360)
        box.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        vc.view.addSubview(box)
        contentVC = vc

        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: sourceView,
            contentViewController: vc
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
            lastError = "还没挂上画中画源视图，稍后再试"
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
        attemptStart(attempt: 0)
    }

    /// 反复尝试起窗，直到系统真的把它激活
    private func attemptStart(attempt: Int) {
        guard let controller = controller else { return }
        if controller.isPictureInPictureActive {
            isRunning = true
            return
        }
        if attempt >= 12 {
            lastError = "系统一直没让画中画起窗（可能被系统或设备限制）"
            return
        }
        controller.startPictureInPicture()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, let controller = self.controller else { return }
            if controller.isPictureInPictureActive {
                self.isRunning = true
                self.lastError = nil
            } else {
                self.attemptStart(attempt: attempt + 1)
            }
        }
    }

    func stop() {
        controller?.stopPictureInPicture()
        DispatchQueue.main.async { self.isRunning = false }
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }

    // MARK: 更新内容

    @MainActor
    func refresh(grid: [[String?]], advice: GomokuAdvice?) {
        store.grid = grid
        store.advice = advice
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension PipOverlay: AVPictureInPictureControllerDelegate {

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async {
            self.isRunning = true
            self.lastError = nil
        }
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
            self.lastError = "起窗失败：" + error.localizedDescription
        }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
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
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let threats = advice?.threats, !threats.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(threats.prefix(3))) { threat in
                            threatRow(threat)
                        }
                    }
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(width: 960, height: 540)
        .background(Color(red: 0.09, green: 0.07, blue: 0.16))
    }

    private func threatRow(_ threat: GomokuAdvice.Threat) -> some View {
        let color = threat.mine
            ? Color(red: 0.35, green: 0.85, blue: 0.55)
            : Color(red: 0.98, green: 0.55, blue: 0.30)
        return HStack(alignment: .top, spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(threat.mine ? "我方" : "对手") \(threat.count) 连 · \(threat.label)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
                Text(threat.hint)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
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

                    if let threats = advice?.threats {
                        for threat in threats.prefix(3) {
                            let color = threat.mine
                                ? Color(red: 0.35, green: 0.85, blue: 0.55)
                                : Color(red: 0.98, green: 0.55, blue: 0.30)
                            for point in threat.keyPoints {
                                let center = CGPoint(
                                    x: padding + CGFloat(point.column) * step,
                                    y: padding + CGFloat(point.row) * step
                                )
                                let radius = step * 0.55
                                let rect = CGRect(
                                    x: center.x - radius,
                                    y: center.y - radius,
                                    width: radius * 2,
                                    height: radius * 2
                                )
                                context.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: 1.6)
                            }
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
