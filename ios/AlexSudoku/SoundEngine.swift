import AVFoundation
import Foundation

/// 克制的纸笔微音效引擎：运行时程序化合成暖纸铅笔声、连击五声音阶递增音与木琴完行和弦，
/// 使用 .ambient 会话，不打断音乐/播客，且严格遵循系统静音键。
@MainActor
final class SoundEngine {
    static let shared = SoundEngine()

    private static let enabledKey = "sudoku.soundEnabled"
    private var players: [MoveFeedback: [AVAudioPlayer]] = [:]
    private var comboPlayers: [[AVAudioPlayer]] = []
    private var unitChimePlayers: [AVAudioPlayer] = []
    private var overtakePlayers: [AVAudioPlayer] = []
    private var cursor: [MoveFeedback: Int] = [:]
    private var comboCursor = 0
    private var unitCursor = 0
    private var overtakeCursor = 0
    private var prepared = false

    var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
        }
    }

    private init() {}

    func warmUp() {
        guard isEnabled, !prepared else { return }
        prepare()
    }

    func playOvertake() {
        guard isEnabled else { return }
        if !prepared { prepare() }
        guard !overtakePlayers.isEmpty else { return }
        let p = overtakePlayers[overtakeCursor % overtakePlayers.count]
        overtakeCursor += 1
        p.currentTime = 0
        p.play()
    }

    func play(_ feedback: MoveFeedback, combo: Int = 0, unitCompleted: Bool = false) {
        guard isEnabled, feedback != .none else { return }
        if !prepared { prepare() }

        if feedback == .placed && unitCompleted && !unitChimePlayers.isEmpty {
            let p = unitChimePlayers[unitCursor % unitChimePlayers.count]
            unitCursor += 1
            p.currentTime = 0
            p.play()
            return
        }

        if feedback == .placed && combo > 0 && !comboPlayers.isEmpty {
            let step = min(combo - 1, comboPlayers.count - 1)
            let pool = comboPlayers[step]
            if !pool.isEmpty {
                let p = pool[comboCursor % pool.count]
                comboCursor += 1
                p.currentTime = 0
                p.play()
                return
            }
        }

        guard let pool = players[feedback], !pool.isEmpty else { return }
        let idx = (cursor[feedback] ?? 0) % pool.count
        cursor[feedback] = idx + 1
        let player = pool[idx]
        player.currentTime = 0
        player.play()
    }

    private func prepare() {
        prepared = true
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        players[.placed] = makePool(wav: Self.makePencilStroke(duration: 0.044, freq: 360, scratch: 0.22, volume: 0.24), count: 4)
        players[.note]   = makePool(wav: Self.makePencilStroke(duration: 0.024, freq: 540, scratch: 0.16, volume: 0.14), count: 3)
        players[.erased] = makePool(wav: Self.makePaperBrush(duration: 0.056, volume: 0.16), count: 2)
        players[.wrong]  = makePool(wav: Self.makeSoftThud(duration: 0.075, freq: 145, volume: 0.24), count: 2)
        players[.solved] = makePool(wav: Self.makeWarmChime(notes: [(0.0, 523.25), (0.08, 659.25), (0.16, 783.99), (0.24, 1046.5)], volume: 0.22), count: 1)

        // 五声音阶连击递增音（C5 -> D5 -> E5 -> G5 -> A5 -> C6 -> D6 -> E6），越连越爽但不刺耳
        let pentatonic: [Double] = [523.25, 587.33, 659.25, 783.99, 880.00, 1046.50, 1174.66, 1318.51]
        comboPlayers = pentatonic.map { freq in
            makePool(wav: Self.makeComboPop(freq: freq, volume: 0.20), count: 2)
        }
        unitChimePlayers = makePool(wav: Self.makeWarmChime(notes: [(0.0, 659.25), (0.065, 987.77)], volume: 0.20), count: 2)
        overtakePlayers = makePool(wav: Self.makeWarmChime(notes: [(0.0, 587.33), (0.065, 880.00)], volume: 0.22), count: 2)
    }

    private func makePool(wav: Data, count: Int) -> [AVAudioPlayer] {
        (0..<count).compactMap { _ in
            guard let p = try? AVAudioPlayer(data: wav) else { return nil }
            p.prepareToPlay()
            return p
        }
    }

    // MARK: - Procedural PCM WAV synthesis (22.05 kHz, 16-bit mono)

    private static let sampleRate: Double = 22_050

    private static func makePencilStroke(duration: Double, freq: Double, scratch: Double, volume: Double) -> Data {
        let count = Int(sampleRate * duration)
        var samples = [Double](repeating: 0, count: count)
        var rng: UInt64 = 0x5EED_CAFE_1234_5678
        var prevNoise = 0.0
        for i in 0..<count {
            let t = Double(i) / sampleRate
            let env = sin(min(1, t / 0.003) * .pi / 2) * exp(-t / (duration * 0.28))
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let white = (Double(rng >> 33) / Double(UInt32.max)) * 2.0 - 1.0
            let filtered = prevNoise * 0.60 + white * 0.40
            prevNoise = filtered
            let body = sin(2.0 * .pi * freq * t) * 0.58 + sin(2.0 * .pi * (freq * 1.5) * t) * 0.22
            samples[i] = (body * (1.0 - scratch) + filtered * scratch * 1.3) * env * volume
        }
        return encodeWAV(samples)
    }

    private static func makeComboPop(freq: Double, volume: Double) -> Data {
        let duration = 0.095
        let count = Int(sampleRate * duration)
        var samples = [Double](repeating: 0, count: count)
        var rng: UInt64 = 0x9E37_79B9_7F4A_7C15
        var prevNoise = 0.0
        for i in 0..<count {
            let t = Double(i) / sampleRate
            let attack = sin(min(1, t / 0.0025) * .pi / 2)
            let toneEnv = attack * exp(-t / 0.032)
            let clickEnv = attack * exp(-t / 0.009)
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let white = (Double(rng >> 33) / Double(UInt32.max)) * 2.0 - 1.0
            prevNoise = prevNoise * 0.55 + white * 0.45
            let tone = sin(2.0 * .pi * freq * t) * 0.72 + sin(2.0 * .pi * (freq * 2.0) * t) * 0.16
            samples[i] = (tone * toneEnv + prevNoise * 0.22 * clickEnv) * volume
        }
        return encodeWAV(samples)
    }

    private static func makePaperBrush(duration: Double, volume: Double) -> Data {
        let count = Int(sampleRate * duration)
        var samples = [Double](repeating: 0, count: count)
        var rng: UInt64 = 0x1234_ABCD_9876_5432
        var lp = 0.0
        for i in 0..<count {
            let env = sin(.pi * Double(i) / Double(max(1, count - 1)))
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let white = (Double(rng >> 33) / Double(UInt32.max)) * 2.0 - 1.0
            lp = lp * 0.78 + white * 0.22
            samples[i] = lp * env * volume
        }
        return encodeWAV(samples)
    }

    private static func makeSoftThud(duration: Double, freq: Double, volume: Double) -> Data {
        let count = Int(sampleRate * duration)
        var samples = [Double](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            let env = sin(min(1, t / 0.004) * .pi / 2) * exp(-t / 0.028)
            let pitch = freq * (1.0 - 0.18 * (t / duration))
            samples[i] = sin(2.0 * .pi * pitch * t) * env * volume
        }
        return encodeWAV(samples)
    }

    private static func makeWarmChime(notes: [(delay: Double, freq: Double)], volume: Double) -> Data {
        let duration = (notes.last?.delay ?? 0) + 0.44
        let count = Int(sampleRate * duration)
        var samples = [Double](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            var sum = 0.0
            for note in notes where t >= note.delay {
                let dt = t - note.delay
                let env = sin(min(1, dt / 0.006) * .pi / 2) * exp(-dt / 0.16)
                sum += (sin(2.0 * .pi * note.freq * dt) + 0.20 * sin(4.0 * .pi * note.freq * dt)) * env
            }
            samples[i] = sum * 0.42 * volume
        }
        return encodeWAV(samples)
    }

    private static func encodeWAV(_ samples: [Double]) -> Data {
        let dataSize = samples.count * 2
        var data = Data(capacity: 44 + dataSize)
        func append<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        append(UInt32(36 + dataSize))
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(UInt32(dataSize))
        for s in samples {
            let clamped = max(-1.0, min(1.0, s))
            append(Int16(clamped * 32767.0))
        }
        return data
    }
}
