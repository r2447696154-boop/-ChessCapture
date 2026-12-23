//
//  ContentView.swift
//  ChessCapture
//
//  手动摆盘 + 本地 AI 建议。
//  对局时把对面的落子点一下，点「分析下一手」就给出建议（落点 + 理由）。
//  纯本地计算，不联网。
//

import SwiftUI
import UIKit

struct ContentView: View {

    @State private var grid: [[String?]] = GomokuBoard.empty()
    @State private var moves: [(row: Int, column: Int, side: String)] = []
    @State private var aiSide: String = GomokuBoard.white
    @State private var sideToPlace: String = GomokuBoard.black
    @State private var advice: GomokuAdvice?

    @ObservedObject private var overlay = PipOverlay.shared
    @ObservedObject private var auto = AutoReceiver.shared

    private let size = GomokuBoard.size

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                statusBar
                overlayPreview
                board
                controlBar
                advicePanel
            }
            .padding(14)
        }
        .background(Color(UIColor.systemGroupedBackground))
        .onChange(of: auto.revision) { _, _ in
            applyAutoGrid()
        }
        .onAppear {
            overlay.refresh(grid: grid, advice: advice)
        }
    }

    // MARK: - 悬浮窗预览（这块画面就是画中画里显示的内容）

    private var overlayPreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("悬浮窗预览")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(overlay.isRunning ? "已在屏幕上浮着" : "未起窗")
                    .font(.footnote)
                    .foregroundStyle(overlay.isRunning ? AnyShapeStyle(Color(red: 0.2, green: 0.75, blue: 0.45)) : AnyShapeStyle(.secondary))
            }

            PipPreviewHost()
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .background(Color(red: 0.09, green: 0.07, blue: 0.16))
                .clipShape(RoundedRectangle(cornerRadius: 12))

            Text(overlay.diagnosticLine)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 顶部状态

    private var statusBar: some View {
        VStack(spacing: 4) {
            Text("五子棋辅助")
                .font(.title2.weight(.semibold))
            Text("盘面 \(GomokuBoard.stoneCount(in: grid)) 子 · 下一手落 \(sideToPlace)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 棋盘

    private var board: some View {
        GeometryReader { geo in
            let sideLength = min(geo.size.width, geo.size.height)
            let padding: CGFloat = 16
            let step = (sideLength - padding * 2) / CGFloat(size - 1)

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14)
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
                    context.stroke(lines, with: .color(Color.black.opacity(0.32)), lineWidth: 0.7)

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
                                lineWidth: 0.8
                            )
                        }
                    }

                    if let best = advice?.best {
                        let center = CGPoint(
                            x: padding + CGFloat(best.column) * step,
                            y: padding + CGFloat(best.row) * step
                        )
                        let radius = step * 0.5
                        let rect = CGRect(
                            x: center.x - radius,
                            y: center.y - radius,
                            width: radius * 2,
                            height: radius * 2
                        )
                        context.stroke(
                            Path(ellipseIn: rect),
                            with: .color(Color.red),
                            lineWidth: 2
                        )
                    }
                }
                .frame(width: sideLength, height: sideLength)

                Color.clear
                    .frame(width: sideLength, height: sideLength)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { value in
                                place(at: value.location, padding: padding, step: step)
                            }
                    )
            }
            .frame(width: sideLength, height: sideLength)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    // MARK: - 操作区

    private var controlBar: some View {
        VStack(spacing: 10) {
            Picker("我执", selection: $aiSide) {
                Text("我执黑").tag(GomokuBoard.black)
                Text("我执白").tag(GomokuBoard.white)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 10) {
                Button {
                    analyze()
                } label: {
                    Label("分析下一手", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button("撤销") { undo() }
                    .buttonStyle(.bordered)

                Button("清空") { reset() }
                    .buttonStyle(.bordered)
            }

            HStack(spacing: 10) {
                Button {
                    if overlay.isRunning {
                        overlay.stop()
                    } else {
                        overlay.refresh(grid: grid, advice: advice)
                        overlay.start()
                    }
                } label: {
                    Label(overlay.isRunning ? "关闭悬浮窗" : "开启悬浮窗", systemImage: "pip")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Text(overlay.isRunning ? "悬浮窗已开启，可以切出去玩了" : "浮在其他 App 上方看建议")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                Toggle("自动识别（录屏广播）", isOn: autoBinding)
                    .toggleStyle(.switch)
                Spacer(minLength: 0)
            }

            Text(auto.status)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let error = overlay.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Color(red: 0.85, green: 0.2, blue: 0.25))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - 建议面板

    private var advicePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(advice?.summary ?? "点棋盘摆上黑子白子，再点「分析下一手」。")
                .font(.callout)
                .foregroundStyle(advice == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.primary))
                .frame(maxWidth: .infinity, alignment: .leading)

            if let threats = advice?.threats, !threats.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("三连 / 四连")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(Array(threats.prefix(4))) { threat in
                        let color = threat.mine
                            ? Color(red: 0.15, green: 0.6, blue: 0.35)
                            : Color(red: 0.85, green: 0.35, blue: 0.15)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(threat.mine ? "我方" : "对手") \(threat.count) 连 · \(threat.label)")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(color)
                            Text(threat.hint)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            if let candidates = advice?.candidates {
                ForEach(Array(candidates.prefix(5))) { candidate in
                    HStack(spacing: 6) {
                        Text(candidate.coordinateText)
                            .font(.footnote.weight(.medium))
                        Text(candidate.reason)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(UIColor.secondarySystemGroupedBackground))
        )
    }

    // MARK: - 交互

    private func place(at point: CGPoint, padding: CGFloat, step: CGFloat) {
        guard step > 0 else { return }
        let column = Int(((point.x - padding) / step).rounded())
        let row = Int(((point.y - padding) / step).rounded())
        guard row >= 0, row < size, column >= 0, column < size else { return }

        if grid[row][column] != nil {
            grid[row][column] = nil
            moves.removeAll { $0.row == row && $0.column == column }
        } else {
            grid[row][column] = sideToPlace
            moves.append((row: row, column: column, side: sideToPlace))
            sideToPlace = (sideToPlace == GomokuBoard.black) ? GomokuBoard.white : GomokuBoard.black
        }
        advice = nil
        overlay.refresh(grid: grid, advice: nil)
    }

    private var autoBinding: Binding<Bool> {
        Binding(
            get: { auto.isRunning },
            set: { isOn in
                if isOn {
                    auto.start()
                } else {
                    auto.stop()
                }
            }
        )
    }

    private func applyAutoGrid() {
        guard let received = auto.lastGrid else { return }
        grid = received
        moves.removeAll()
        let result = GomokuAnalyzer.analyze(grid: received, aiSide: aiSide)
        advice = result
        overlay.refresh(grid: received, advice: result)
        if !overlay.isRunning {
            overlay.start()
        }
    }

    private func analyze() {
        let result = GomokuAnalyzer.analyze(grid: grid, aiSide: aiSide)
        advice = result
        overlay.refresh(grid: grid, advice: result)
    }

    private func undo() {
        guard let last = moves.popLast() else { return }
        grid[last.row][last.column] = nil
        sideToPlace = last.side
        advice = nil
        overlay.refresh(grid: grid, advice: nil)
    }

    private func reset() {
        grid = GomokuBoard.empty()
        moves.removeAll()
        sideToPlace = GomokuBoard.black
        advice = nil
        overlay.refresh(grid: grid, advice: nil)
    }
}

#Preview {
    ContentView()
}
