# 五子棋辅助 ChessCapture

自用 + 朋友对局时用的小工具：抓棋盘 App 的画面 → 解析落子 → 给出下一手建议。

没有协议层、没有接口定义，三个类一条直线：

```
ScreenCaptureKit 采集
      ↓
ScreenCaptureManager（流程控制 + 异常处理）
      ↓ 抽帧 0.3s
GomokuBoardRecognizer（一帧画面 → 15×15 矩阵）
      ↓
GomokuAnalyzer（矩阵 → 推荐落点 + 理由）
      ↓
SwiftUI 界面
```

## 环境要求

| 项目 | 要求 |
| --- | --- |
| Xcode | 27 或更高 |
| 真机系统 | iOS / iPadOS 27 或更高（ScreenCaptureKit 在 iOS 上最低就是 27） |
| 语言 | Swift 5，无任何第三方依赖 |
| 模拟器 | 不支持，采集必须在真机 |

## 项目结构

```
ChessCapture/
├── ChessCapture.xcodeproj/                # 双击直接打开
├── ChessCapture/
│   ├── ChessCaptureApp.swift              # 入口
│   ├── ContentView.swift                  # 界面：预览 / 开始 / 状态 / 建议 / 日志
│   ├── Capture/
│   │   ├── ScreenCaptureManager.swift     # 采集流程、帧回调、异常处理
│   │   └── FrameSampler.swift             # 抽帧、跨线程、预览图渲染
│   ├── Recognition/
│   │   ├── GomokuBoard.swift              # 15×15、黑/白标识、空盘
│   │   ├── GomokuBoardRecognizer.swift    # ★ 画面 → 盘面（当前占位，算法写这里）
│   │   └── GomokuAnalyzer.swift           # ★ 盘面 → 下一手建议（已完成）
│   ├── Assets.xcassets/
│   ├── Info.plist                         # UIBackgroundModes = screen-capture
│   └── ChessCapture.entitlements          # 签名入口（空字典，最稳）
├── ExportOptions.plist
├── build-ipa.sh                           # macOS 上一键出 ipa
├── .github/workflows/build-unsigned-ipa.yml
└── README.md
```

## 跑起来的步骤

1. 双击 `ChessCapture.xcodeproj`。
2. Signing & Capabilities：选你的 Team，Bundle Identifier 改成唯一值（默认 `com.oniyy.chesscapture`）。
3. 连真机运行。
4. 点「开始采集」→ 系统选择器里选棋盘 App 的窗口 → 确认。
5. 预览出现画面，「已收 N 帧」开始涨；识别出盘面后「下一手建议」显示坐标和理由。

## 五子棋分析（GomokuAnalyzer.swift，已完成）

1. 对每个空点，分别假设「我下」和「对手下」，沿横/竖/两斜统计连子数与两端空位；
2. 查表得分：五连 100 万 > 活四 10 万 > 冲四 1.2 万 > 活三 9 千 > 眠三 900 > 活二 600；
3. 综合分 = 进攻分 + 防守分 × 0.9：自己能成杀优先，必须堵紧随其后；
4. 只看已有棋子周围 2 格内的点，空盘直接推天元；
5. 输出前 5 候选，第一名附一句人话解释，例如「必须堵：对手下这里就成五了」。

想加强就在这一个文件里加：双三/双四组合加权、VCF 连续冲四搜索。

## 盘面识别（GomokuBoardRecognizer.swift，当前是占位）

现在返回空盘，所以界面只会推天元。真实算法按文件里的 5 步注释实现：

1. `CIImage(cvPixelBuffer:)` 转图 + 透视校正；
2. `VNDetectRectanglesRequest` 找棋盘四角；
3. 四边各 14 等分求交，得到 225 个交叉点；
4. 每个点取 9×9 像素平均色：接近底色=空、暗=黑、亮=白；
5. 组装 15×15 矩阵返回。

## 权限与配置

- **iOS 没有“屏幕录制”entitlement**：能采什么由 `SCContentSharingPicker` 里用户的选择决定，所以 entitlements 是空字典（重签名兼容性也最好）。
- `Info.plist` 的 `UIBackgroundModes = screen-capture`：让采集在 App 不在前台时继续存活。
- 别把采集源选成本 App：会形成自拍递归画面。

## 出 ipa

ipa 必须由 macOS + Xcode 编译，Linux/Windows 上做不出来。

**有 Mac：**

```bash
chmod +x build-ipa.sh
./build-ipa.sh unsigned   # 未签名 ipa，给全能签重签名用
./build-ipa.sh signed     # 开发者证书签名导出（先填 ExportOptions.plist 的 teamID）
```

**只有 Windows：** 推到 GitHub，Actions 里点 Build unsigned IPA，跑完在 Artifacts 下载 `ChessCapture-unsigned.ipa`。

## 全能签重签名

导入 ipa → 选证书和描述文件 → Bundle ID 冲突就改成 `com.xxx.chesscapture` → 签名 → 安装 → 设置里信任描述文件。

## 已处理的异常

| 场景 | 表现 |
| --- | --- |
| 用户取消选择采集源 | 回「空闲」，日志记录，不报错 |
| 选择器启动失败 | 「出错」+ 系统原因，可重试 |
| 用户点系统胶囊停止 | 「已中断」，可重新开始 |
| 锁屏 / 被其他采集 App 抢占 | 走 `didStopWithError`，「已中断」+ 原因 |
| 空白帧 / 空闲帧 | `SCFrameStatus != .complete` 直接丢弃 |
| 重复点开始 | 进行中按钮禁用 |
