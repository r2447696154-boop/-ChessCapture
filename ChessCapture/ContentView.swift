//
//  ContentView.swift
//  ChessCapture
//
//  极简界面：预览 → 开始/停止 → 状态 → AI 建议 → 日志。
//  不引入任何第三方 UI 库。
//

import SwiftUI

struct ContentView: View {

    /// 采集与分析的主控制器
    @StateObject private var capture = ScreenCaptureManager()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    introSection
                    previewSection
                    controlSection
                    statusSection
                    adviceSection
                    logSection
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("五子棋辅助")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - 说明

    private var introSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("抓棋盘，给下一手")
                .font(.subheadline.weight(.semibold))
            Text("点开始采集 → 选棋盘 App 的窗口 → 自动解析 15×15 落子并给出建议。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardBackground()
    }

    // MARK: - 预览

    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("画面预览")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("已收 \(capture.receivedFrameCount) 帧")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.black.opacity(0.06))

                if let image = capture.previewImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "rectangle.dashed")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("还没有画面\n点「开始采集」并选择棋盘窗口")
                            .font(.caption)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(minHeight: 220)
        }
        .cardBackground()
    }

    // MARK: - 按钮

    private var controlSection: some View {
        HStack(spacing: 12) {
            Button {
                capture.startCapture()
            } label: {
                Label("开始采集", systemImage: "record.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(capture.state.isRunning)

            Button {
                capture.stopCapture()
            } label: {
                Label("停止", systemImage: "stop.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(!capture.state.isRunning)
        }
    }

    // MARK: - 状态

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(capture.state.tint)
                    .frame(width: 8, height: 8)
                Text(capture.state.title)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text("盘面 \(capture.stoneCount) 子")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let detail = capture.state.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .cardBackground()
    }

    // MARK: - AI 建议

    private var adviceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("下一手建议")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if let advice = capture.advice, let best = advice.best {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(best.coordinateText)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.tint)
                    Spacer()
                    Text("评分 \(best.score)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }

                Text(best.reason)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)

                if advice.candidates.count > 1 {
                    Divider()
                    Text("其他候选")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ForEach(Array(advice.candidates.dropFirst())) { candidate in
                        HStack(spacing: 8) {
                            Text(candidate.coordinateText)
                                .font(.caption.monospaced())
                            Text(candidate.reason)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                }
            } else {
                Text("还没有盘面。识别到落子后，这里会显示推荐落点和理由。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    // MARK: - 日志

    private var logSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("事件日志")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("清空") { capture.clearTimeline() }
                    .font(.caption)
            }

            if capture.timeline.isEmpty {
                Text("暂无日志")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(capture.timeline.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .cardBackground()
    }
}

// MARK: - 卡片样式

/// 统一卡片外观，避免每个区块重复写背景与圆角
private extension View {
    func cardBackground() -> some View {
        self
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
    }
}

#Preview {
    ContentView()
}
