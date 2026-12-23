//
//  SampleHandler.swift
//  ChessCaptureBroadcast
//
//  录屏广播扩展：系统在「控制中心 → 长按录屏 → 选五子棋辅助」后把整屏画面喂进来，
//  这里每秒扫一帧找出盘面，再通过本机 UDP 回环把盘面发给主 App。
//  扩展里没有界面、内存上限约 50MB，所以只做轻量处理。
//

import CoreMedia
import CoreVideo
import Foundation
import Network
import ReplayKit

final class SampleHandler: RPBroadcastSampleHandler {

    private var connection: NWConnection?
    private var lastScanAt = Date.distantPast
    private var lastPayload: String?
    private var isPaused = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let port = NWEndpoint.Port(rawValue: AutoLink.port) ?? NWEndpoint.Port(rawValue: 8899)!
        let connection = NWConnection(host: "127.0.0.1", port: port, using: .udp)
        connection.start(queue: DispatchQueue.global(qos: .utility))
        self.connection = connection
        send(AutoLink.helloStart)
        lastScanAt = .distantPast
        lastPayload = nil
        isPaused = false
    }

    override func broadcastPaused() {
        isPaused = true
    }

    override func broadcastResumed() {
        isPaused = false
        lastScanAt = .distantPast
    }

    override func broadcastFinished() {
        connection?.cancel()
        connection = nil
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, !isPaused else { return }

        let now = Date()
        guard now.timeIntervalSince(lastScanAt) >= 1.0 else { return }
        lastScanAt = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        guard let grid = GridScanner.scan(pixelBuffer: pixelBuffer) else {
            send(AutoLink.helloMiss)
            return
        }

        let payload = AutoLink.encode(grid: grid)
        guard payload != lastPayload else { return }
        lastPayload = payload
        send(payload)
    }

    private func send(_ text: String) {
        guard let data = text.data(using: .utf8), let connection = connection else { return }
        connection.send(content: data, completion: .contentProcessed { _ in })
    }
}
