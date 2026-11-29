import UIKit

/// 预热常驻 Taptic Engine 触感引擎：直接同步触发，消除 SwiftUI sensoryFeedback 的提交延迟。
@MainActor
final class HapticEngine {
    static let shared = HapticEngine()

    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let selection = UISelectionFeedbackGenerator()
    private let notification = UINotificationFeedbackGenerator()

    private init() {
        prepareAll()
    }

    func prepareAll() {
        rigid.prepare()
        light.prepare()
        medium.prepare()
        selection.prepare()
        notification.prepare()
    }

    func playCellSelect() {
        selection.selectionChanged()
        selection.prepare()
    }

    func playLock(locked: Bool) {
        if locked {
            rigid.impactOccurred(intensity: 0.72)
            rigid.prepare()
        } else {
            light.impactOccurred(intensity: 0.45)
            light.prepare()
        }
    }

    func playOvertake() {
        light.impactOccurred(intensity: 0.58)
        light.prepare()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.rigid.impactOccurred(intensity: 0.88)
            self?.rigid.prepare()
        }
    }

    func play(_ feedback: MoveFeedback, combo: Int, unitCompleted: Bool) {
        switch feedback {
        case .placed:
            if unitCompleted {
                // 完成一行/列/宫或9个同数字：清脆双振反馈
                medium.impactOccurred(intensity: 0.82)
                medium.prepare()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.065) { [weak self] in
                    self?.rigid.impactOccurred(intensity: 0.52)
                    self?.rigid.prepare()
                }
            } else if combo > 0 {
                // 锁定连击：极干脆的机械短促点击，随连击微微递增力度
                let intensity = min(0.92, 0.52 + Double(min(combo, 7)) * 0.055)
                rigid.impactOccurred(intensity: intensity)
                rigid.prepare()
            } else {
                // 普通填数：利落的纸笔落点感
                rigid.impactOccurred(intensity: 0.48)
                rigid.prepare()
            }
        case .note:
            selection.selectionChanged()
            selection.prepare()
        case .erased:
            light.impactOccurred(intensity: 0.42)
            light.prepare()
        case .wrong:
            notification.notificationOccurred(.error)
            notification.prepare()
        case .solved:
            light.impactOccurred(intensity: 0.6)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                self?.medium.impactOccurred(intensity: 0.8)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                self?.notification.notificationOccurred(.success)
                self?.prepareAll()
            }
        case .none:
            break
        }
    }
}
