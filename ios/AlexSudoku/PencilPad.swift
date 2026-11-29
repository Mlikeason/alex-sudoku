import SwiftUI
import Vision
import CoreML

struct PencilPad: UIViewRepresentable {
    let clues: [Int]
    let write: (Int, Int) -> Void
    var notes = false
    var inkColor: UIColor = .systemBlue
    var onHover: ((Int?) -> Void)? = nil
    var onToggleNotes: (() -> Void)? = nil

    func makeUIView(context: Context) -> InkView { InkView() }
    func updateUIView(_ view: InkView, context: Context) {
        if view.clues != clues {
            view.invalidatePendingRecognition()
            view.clues = clues
        }
        view.write = write
        view.notes = notes
        view.inkColor = inkColor
        view.onHover = onHover
        view.onToggleNotes = onToggleNotes
        view.backgroundColor = .clear
        view.isOpaque = false
    }
    static func dismantleUIView(_ view: InkView, coordinator: ()) {
        view.invalidatePendingRecognition()
        view.onHover?(nil)
        view.reset()
    }
}

// Listen on the common ancestor so finger taps still reach the SwiftUI cells.
class PencilSurface: UIView, UIPencilInteractionDelegate {
    private lazy var input = PencilInput(surface: self)
    private lazy var hoverGesture: UIHoverGestureRecognizer = {
        let g = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        return g
    }()
    private lazy var pencilInteraction: UIPencilInteraction = {
        let interaction = UIPencilInteraction()
        interaction.delegate = self
        return interaction
    }()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        input.view?.removeGestureRecognizer(input)
        hoverGesture.view?.removeGestureRecognizer(hoverGesture)
        pencilInteraction.view?.removeInteraction(pencilInteraction)
        window?.addGestureRecognizer(input)
        window?.addGestureRecognizer(hoverGesture)
        window?.addInteraction(pencilInteraction)
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            let p = gesture.location(in: self)
            hovered(at: bounds.contains(p) ? p : nil)
        default:
            hovered(at: nil)
        }
    }
    func began(_ touches: Set<UITouch>, event: UIEvent) {}
    func moved(_ touches: Set<UITouch>, event: UIEvent) {}
    func ended(_ touches: Set<UITouch>, event: UIEvent) {}
    func cancelled() {}
    func hovered(at point: CGPoint?) {}
    func pencilSwitchTool() {}

    // Apple Pencil 2nd Gen double-tap (iPad)
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        pencilSwitchTool()
    }
    // Apple Pencil Pro squeeze (iPadOS 17.5+)
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { pencilSwitchTool() }
    }
}

private final class PencilInput: UIGestureRecognizer, UIGestureRecognizerDelegate {
    weak var surface: PencilSurface?
    init(surface: PencilSurface) {
        self.surface = surface
        super.init(target: nil, action: nil)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        requiresExclusiveTouchType = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }
    // 笔一移动，格子的点击和抽屉的拖动手势会把这段触摸抢走并取消，笔迹就画不出来。
    // 让笔的手势永远不被别的手势挡掉，手指的点击照常交给 SwiftUI。
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func shouldRequireFailure(of otherGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let surface, let touch = touches.first,
              surface.bounds.contains(touch.location(in: surface)) else { state = .failed; return }
        state = .began
        surface.began(touches, event: event)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .changed
        surface?.moved(touches, event: event)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        surface?.ended(touches, event: event)
        state = .ended
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        #if DEBUG
        print("[pencil] cancelled")
        #endif
        surface?.cancelled()
        state = .cancelled
    }
}

final class InkView: PencilSurface {
    var clues = [Int]()
    var write: ((Int, Int) -> Void)?
    var onHover: ((Int?) -> Void)?
    var onToggleNotes: (() -> Void)?
    /// 笔记开着：松笔后笔迹缩成小字，飞到这个数字在格子里的位置
    var notes = false
    var inkColor: UIColor = .systemBlue {
        didSet { if !strokes.isEmpty { setNeedsDisplay() } }
    }
    private var lastHoverCell: Int?
    private var strokes = [[CGPoint]]()
    private var cell: Int?
    private var pending: Timer?
    /// 来回划了三下以上：笔迹先变灰，提示这是在涂抹
    private var scribbling = false
    /// 仅在切换盘面 / 视图销毁 / 触摸取消时递增，用来丢弃已过期的后台识别结果
    private var boardGeneration: UInt64 = 0
    private static let recognitionQueue = DispatchQueue(label: "com.mlikeason.AlexSudoku.pencil", qos: .userInitiated)

    override init(frame: CGRect) {
        super.init(frame: frame)
        // 提前在后台把识别模型加载好，第一笔就不用等
        Self.recognitionQueue.async { _ = InkView.model }
    }
    required init?(coder: NSCoder) { fatalError() }

    func invalidatePendingRecognition() {
        boardGeneration &+= 1
    }

    override func hovered(at point: CGPoint?) {
        let next: Int?
        if let p = point, bounds.width > 0, bounds.height > 0 {
            let i = min(8, max(0, Int(p.y * 9 / bounds.height))) * 9 + min(8, max(0, Int(p.x * 9 / bounds.width)))
            next = (clues.indices.contains(i) && clues[i] == 0) ? i : nil
        } else {
            next = nil
        }
        if next != lastHoverCell {
            lastHoverCell = next
            onHover?(next)
        }
    }

    override func pencilSwitchTool() {
        onToggleNotes?()
    }

    override func began(_ touches: Set<UITouch>, event: UIEvent) {
        guard let touch = touches.first, touch.type == .pencil,
              bounds.width > 0, bounds.height > 0 else { return }
        let p = touch.location(in: self)
        #if DEBUG
        print("[pencil] began", p, bounds.size)
        #endif
        let i = min(8, max(0, Int(p.y * 9 / bounds.height))) * 9 + min(8, max(0, Int(p.x * 9 / bounds.width)))
        if cell != i { finish() }
        guard clues.indices.contains(i), clues[i] == 0 else { return }
        pending?.invalidate()
        cell = i
        strokes.append([p])
    }
    override func moved(_ touches: Set<UITouch>, event: UIEvent) {
        guard let touch = touches.first, !strokes.isEmpty else { return }
        strokes[strokes.count - 1] += (event.coalescedTouches(for: touch) ?? [touch]).map { $0.location(in: self) }
        scribbling = Self.isScribble(strokes, path.bounds)
        setNeedsDisplay()
    }
    override func ended(_ touches: Set<UITouch>, event: UIEvent) {
        moved(touches, event: event)
        #if DEBUG
        print("[pencil] ended points", strokes.last?.count ?? 0)
        #endif
        let delay: TimeInterval = notes ? 0.16 : 0.22
        pending = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
    }
    override func cancelled() {
        invalidatePendingRecognition()
        reset()
    }
    func reset() {
        pending?.invalidate()
        pending = nil
        cell = nil
        scribbling = false
        strokes.removeAll()
        setNeedsDisplay()
    }
    private var path: UIBezierPath {
        let path = UIBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        for points in strokes {
            guard let first = points.first else { continue }
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
        }
        return path
    }
    override func draw(_ rect: CGRect) {
        let line = path
        (scribbling ? UIColor.systemGray : inkColor).setStroke()
        line.lineWidth = 2
        line.stroke()
    }
    private func finish() {
        defer { reset() }
        guard let cell else { return }
        let line = path
        let box = line.bounds
        // 横向来回折返次数（只用于调试日志）
        let back = Self.reversals(strokes, box.width) { $0.x }
        if Self.isScribble(strokes, box) { erase(cell, line); return }
        guard box.height > 3 else { return }
        // 系统文字识别对单个手写数字基本不返回结果，改用苹果官方的 MNIST 手写数字模型（MIT 许可）。
        // 按 MNIST 的习惯画成 28×28 黑底白字，数字放在中间 20×20 的框里。
        let side: CGFloat = 28
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { renderer in
            UIColor.black.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let ctx = renderer.cgContext
            ctx.translateBy(x: side / 2, y: side / 2)
            let scale = 20 / max(1, max(box.width, box.height))
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -box.midX, y: -box.midY)
            UIColor.white.setStroke()
            line.lineWidth = 2.6 / scale
            line.stroke()
        }
        guard let cg = image.cgImage else { return }
        let capturedNotes = notes
        let capturedColor = inkColor
        let generation = boardGeneration
        Self.recognitionQueue.async { [weak self] in
            guard let model = Self.model else { return }
            let request = VNCoreMLRequest(model: model)
            request.imageCropAndScaleOption = .scaleFit
            guard (try? VNImageRequestHandler(cgImage: cg).perform([request])) != nil else { return }
            let ranked = (request.results as? [VNClassificationObservation] ?? [])
                .compactMap { o in Int(o.identifier).map { ($0, o.confidence) } }
                .filter { (1...9).contains($0.0) }
                .sorted { $0.1 > $1.1 }
            #if DEBUG
            print("[pencil] cell", cell, "back", back, "ranked", ranked.prefix(3).map { "\($0.0):\(String(format: "%.2f", $0.1))" })
            #endif
            // 来回划了几次又不像任何数字，算涂抹；8 也会拐几次弯，但模型对它很有把握
            guard let best = ranked.first, best.1 > 0.25 else { return }
            DispatchQueue.main.async {
                guard let self, self.boardGeneration == generation, self.window != nil else { return }
                self.fly(line, to: best.0, in: cell, notes: capturedNotes, color: capturedColor)
                self.write?(best.0, cell)
            }
        }
    }

    /// 松笔后笔迹缩小、飞到数字落下的位置再淡出：笔记是格子里对应的小格（1 左上、5 正中），正式数字是格子中间
    private func fly(_ line: UIBezierPath, to digit: Int, in cell: Int, notes: Bool, color: UIColor) {
        let box = line.bounds
        guard bounds.width > 0, bounds.height > 0, box.height > 0 else { return }
        let side = bounds.width / 9
        let origin = CGPoint(x: CGFloat(cell % 9) * side, y: CGFloat(cell / 9) * side)
        let target = notes
            ? CGPoint(x: origin.x + (CGFloat((digit - 1) % 3) + 0.5) * side / 3,
                      y: origin.y + (CGFloat((digit - 1) / 3) + 0.5) * side / 3)
            : CGPoint(x: origin.x + side / 2, y: origin.y + side / 2)
        let scale = min(1, side * (notes ? 0.25 : 0.55) / max(1, box.height))
        let ghost = CAShapeLayer()
        ghost.frame = box
        var shift = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        ghost.path = line.cgPath.copy(using: &shift)
        ghost.strokeColor = color.cgColor
        ghost.fillColor = nil
        ghost.lineWidth = 2
        ghost.lineCap = .round
        ghost.lineJoin = .round
        layer.addSublayer(ghost)
        let duration = 0.24
        CATransaction.begin()
        CATransaction.setCompletionBlock { ghost.removeFromSuperlayer() }
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = CGPoint(x: box.midX, y: box.midY); move.toValue = target
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1; shrink.toValue = scale
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]; fade.keyTimes = [0, 0.6, 1]
        let group = CAAnimationGroup()
        group.animations = [move, shrink, fade]
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ghost.position = target
        ghost.transform = CATransform3DMakeScale(scale, scale, 1)
        ghost.opacity = 0
        ghost.add(group, forKey: "fly")
        CATransaction.commit()
    }

    /// 涂抹删除：灰色笔迹和格子里原来的数字一起淡出，配一下轻震动
    private func erase(_ cell: Int, _ line: UIBezierPath) {
        let ghost = CAShapeLayer()
        ghost.path = line.cgPath
        ghost.strokeColor = UIColor.systemGray.cgColor
        ghost.fillColor = nil
        ghost.lineWidth = 2
        ghost.lineCap = .round
        ghost.lineJoin = .round
        layer.addSublayer(ghost)
        CATransaction.begin()
        CATransaction.setCompletionBlock { ghost.removeFromSuperlayer() }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1; fade.toValue = 0; fade.duration = 0.3
        ghost.opacity = 0
        ghost.add(fade, forKey: "fade")
        CATransaction.commit()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.3)) { write?(0, cell) }
    }

    /// iPad 随手写的规则：横着左右来回涂两下以上就算删除。
    /// 横向走的路要明显多于竖向（8、0 这种竖向也走很多，不会误判）。
    static func isScribble(_ strokes: [[CGPoint]], _ box: CGRect) -> Bool {
        guard box.width > 6 else { return false }
        var dx: CGFloat = 0, dy: CGFloat = 0
        for points in strokes {
            for (a, b) in zip(points, points.dropFirst()) { dx += abs(b.x - a.x); dy += abs(b.y - a.y) }
        }
        let x = reversals(strokes, box.width) { $0.x }, y = reversals(strokes, box.height) { $0.y }
        // 横涂两下以上；或者反复画圈（两圈多，横竖折返加起来 8 次以上，一笔写的 8 到不了）
        return (x >= 2 && dx > 1.8 * dy) || x + y >= 8
    }

    /// 数沿某个方向来回折返了几次；每次折返要超过笔迹宽（或高）的 30%，抖动不算
    static func reversals(_ strokes: [[CGPoint]], _ extent: CGFloat, _ axis: (CGPoint) -> CGFloat) -> Int {
        let need = max(4, extent * 0.3)
        var count = 0
        for points in strokes {
            guard var extreme = points.first.map(axis) else { continue }
            var dir: CGFloat = 0
            for p in points.dropFirst() {
                let v = axis(p), d = v - extreme
                if dir == 0 {
                    if abs(d) >= need { dir = d > 0 ? 1 : -1; extreme = v }
                } else if d * dir > 0 {
                    extreme = v
                } else if abs(d) >= need {
                    count += 1; dir = -dir; extreme = v
                }
            }
        }
        return count
    }

    fileprivate static let model: VNCoreMLModel? = {
        guard let ml = try? MNISTClassifier(configuration: MLModelConfiguration()).model else { return nil }
        return try? VNCoreMLModel(for: ml)
    }()
}
