//
//  ChessCaptureApp.swift
//  ChessCapture
//
//  应用入口。只做一件事：把采集界面挂上去。
//  真正的工作在 ScreenCaptureManager（采集流程）、GomokuBoardRecognizer（盘面识别）
//  与 GomokuAnalyzer（下一手分析）里。
//

import SwiftUI

@main
struct ChessCaptureApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
