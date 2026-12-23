//
//  AutoReceiver.swift
//  ChessCapture
//
//  主 App 侧：在本机 UDP 8899 上等广播扩展发来的盘面。
//  收到就把盘面交给分析器，再刷新画中画悬浮窗 —— 你不用切回 App 看。
//

import Foundation
import Network

final class AutoReceiver: ObservableObject {

    static let shared = AutoReceiver()

    /// 每次收到新盘面就 +1，界面靠它触发刷新
    @Published private(set) var revision = 0
    @Published private(set) var lastGrid: [[String?]]?
    @Published private(set) var lastPacketAt: Date?
    @Published private(set) var isRunning = false
    @Published private(set) var status = "自动识别未开启"

    private var listener: NWListener?
    private var pollTimer: Timer?

    private init() {}

    // MARK: 开启 / 关闭

    func start() {
        guard listener == nil else { return }
        guard let port = NWEndpoint.Port(rawValue: AutoLink.port) else {
            status = "端口异常"
            return
        }

        do {
            let listener = try NWListener(using: .udp, on: port)
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.setStatus("已开启，等待录屏广播…")
                case .failed(let error):
                    self?.setStatus("监听失败：\(error.localizedDescription)")
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: DispatchQueue.global(qos: .userInitiated))
                self?.receive(connection: connection)
            }
            listener.start(queue: DispatchQueue.global(qos: .userInitiated))
            self.listener = listener
            self.isRunning = true
            setStatus("已开启，等待录屏广播…")

            DispatchQueue.main.async { [weak self] in
                self?.pollTimer?.invalidate()
                self?.pollTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                    self?.refreshStatus()
                }
            }
        } catch {
            status = "监听失败：\(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        pollTimer?.invalidate()
        pollTimer = nil
        DispatchQueue.main.async { [weak self] in
            self?.isRunning = false
            self?.status = "自动识别未开启"
        }
    }

    // MARK: 收包

    private func receive(connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            if let data = data, !data.isEmpty {
                self?.handle(data: data)
            }
            if let error = error {
                _ = error
                connection.cancel()
                return
            }
            if !isComplete {
                self?.receive(connection: connection)
            }
        }
    }

    private func handle(data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return }

        if text == AutoLink.helloStart {
            DispatchQueue.main.async { [weak self] in
                self?.status = "录屏广播已连上，等识别结果…"
            }
            return
        }
        if text == AutoLink.helloMiss {
            DispatchQueue.main.async { [weak self] in
                self?.status = "收到画面了，但这一帧没认出棋盘"
            }
            return
        }

        guard let grid = AutoLink.decode(text) else { return }
        let stones = GomokuBoard.stoneCount(in: grid)
        guard stones >= 1 else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.lastGrid = grid
            self.lastPacketAt = Date()
            self.revision += 1
            self.status = "收到盘面 · \(GomokuBoard.stoneCount(in: grid)) 子"
        }
    }

    // MARK: 状态

    private func refreshStatus() {
        guard isRunning else { return }
        guard let lastPacketAt = lastPacketAt else {
            status = "已开启，但还没收到画面（控制中心里要先开始录屏）"
            return
        }
        let gap = Date().timeIntervalSince(lastPacketAt)
        if gap > 6 {
            status = "已开启，最近一次画面在 \(Int(gap)) 秒前（识别可能没找到棋盘）"
        }
    }

    private func setStatus(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.status = text
        }
    }
}
