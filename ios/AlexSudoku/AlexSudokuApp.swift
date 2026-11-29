import SwiftUI

@main
struct AlexSudokuApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var game = Game(enableCloud: true)

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            // 模拟器截图用：-duelDemo play|paused|win -duelLevel easy|medium|hard 直接打开对战界面。
            if let demo = UserDefaults.standard.string(forKey: "duelDemo").flatMap(DuelDemo.init) {
                DuelScreen(level: UserDefaults.standard.string(forKey: "duelLevel").flatMap(Level.init) ?? .hard, demo: demo)
            } else if let ghostDemo = UserDefaults.standard.string(forKey: "ghostDemo").flatMap(GhostDemoMode.init) {
                let level = UserDefaults.standard.string(forKey: "ghostLevel").flatMap(Level.init) ?? .medium
                let rawDays = UserDefaults.standard.integer(forKey: "ghostDaysAgo")
                let daysAgo = rawDays > 0 ? rawDays : 27
                let forceDuo = UserDefaults.standard.bool(forKey: "ghostDuo")
                GhostDuelScreen(
                    match: GhostStore.demoMatch(level: level, daysAgo: daysAgo),
                    game: game,
                    foldable: forceDuo,
                    forceDuoLayout: forceDuo,
                    demoMode: ghostDemo
                )
            } else { LaunchRoot(game: game) }
            #else
            LaunchRoot(game: game)
            #endif
        }
    }
}

/// 对战时锁住屏幕方向，免得一转手机两边就调换了
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var defaultMask: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }
    static var lock: UIInterfaceOrientationMask = defaultMask
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.lock }
}

@MainActor enum OrientationLock {
    static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }
    static var current: UIInterfaceOrientation { scene?.interfaceOrientation ?? .portrait }

    static func hold(_ on: Bool) {
        let o = current
        let held: UIInterfaceOrientationMask = switch o {
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        case .portraitUpsideDown: .portraitUpsideDown
        default: .portrait
        }
        AppDelegate.lock = on ? held : AppDelegate.defaultMask
        guard let scene else { return }
        for window in scene.windows {
            var vc = window.rootViewController
            while let v = vc { v.setNeedsUpdateOfSupportedInterfaceOrientations(); vc = v.presentedViewController }
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: AppDelegate.lock)) { _ in }
    }

    /// 界面相对机身转了多少度（顺时针为正）
    static func angle(_ o: UIInterfaceOrientation) -> Double {
        switch o {
        case .landscapeRight: 90
        case .landscapeLeft: -90
        case .portraitUpsideDown: 180
        default: 0
        }
    }
}

private struct LaunchRoot: View {
    let game: Game
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if DEBUG
    @State private var launching = UserDefaults.standard.string(forKey: "shotMode") == nil
    #else
    @State private var launching = true
    #endif

    var body: some View {
        ZStack {
            GameScreen(game: game, launching: launching)
                .allowsHitTesting(!launching)
                .accessibilityHidden(launching)
            if launching {
                LaunchAnimation {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        launching = false
                    }
                }
                .transition(.opacity)
            }
        }
        #if DEBUG
        // 模拟器截图用：-gameDemoLevel hard 启动后直接开一局该难度。
        .task {
            guard UserDefaults.standard.string(forKey: "shotMode") == nil,
                  let level = UserDefaults.standard.string(forKey: "gameDemoLevel").flatMap(Level.init) else { return }
            try? await Task.sleep(for: .seconds(2))
            await game.newGame(level)
        }
        #endif
    }
}
