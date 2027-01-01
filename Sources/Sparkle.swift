import SwiftUI

/// 点击时预先生成一轮礼花。相同种子在不同帧率和侧栏宽度下保持同一组轨迹。
struct SparkleBurst {
    static let duration = 1.52
    static let retirement = 0.18
    let started: Double
    let sparks: [Spark]
    private var retired: Double?

    init(seed: Int, started: Double) {
        self.started = started
        var rng = SeededRandom(seed: seed)
        var sparks: [Spark] = []
        // 三簇向上，两簇向下，每簇的星芒带出四颗细碎光点。
        for i in 0..<5 {
            let up = i.isMultiple(of: 2)
            let x = 0.19 * Double(i - 2) + Double.random(in: -0.035...0.035, using: &rng)
            let y = up ? -0.33 : 0.34
            let start = 0.12 + 0.028 * Double(i) + Double.random(in: 0...0.036, using: &rng)
            for k in -2...2 {
                let main = k == 0
                let angle = Double(k) * 0.49 + x * 0.7 + Double.random(in: -0.21...0.21, using: &rng)
                let distance = (main ? 21 : Double.random(in: 12...23, using: &rng))
                sparks.append(Spark(
                    origin: CGPoint(x: x, y: y),
                    flight: CGPoint(x: sin(angle) * distance, y: cos(angle) * distance * (up ? -1 : 0.71)),
                    gravity: up ? 7.5 : 3,
                    delay: start + Double.random(in: 0...0.05, using: &rng),
                    life: main ? 0.91 : Double.random(in: 0.47...0.84, using: &rng),
                    size: main ? Double.random(in: 5.8...8.2, using: &rng) : Double.random(in: 1.1...2.4, using: &rng),
                    phase: Double.random(in: 0...6.28, using: &rng),
                    tone: main ? 0 : Int.random(in: 0...2, using: &rng), kind: main ? .star : .ember))
            }
        }
        // 几颗出现得稍晚的余星沿篆字边缘轻闪，然后陆续熄灭。
        for i in 0..<7 {
            let x = 0.16 * Double(i - 3) + Double.random(in: -0.04...0.04, using: &rng)
            let side = i.isMultiple(of: 2) ? 1.0 : -1.0
            sparks.append(Spark(
                origin: CGPoint(x: x, y: 0.46 * side),
                flight: CGPoint(x: Double.random(in: -4...4, using: &rng), y: side * 4),
                gravity: 0.8, delay: Double.random(in: 0.28...0.49, using: &rng),
                life: Double.random(in: 0.72...1, using: &rng), size: Double.random(in: 3.6...6.4, using: &rng),
                phase: Double.random(in: 0...6.28, using: &rng),
                tone: i % 3, kind: .twinkle))
        }
        self.sparks = sparks
    }

    mutating func retire(at time: Double) {
        if retired == nil { retired = time }
    }

    // 新一次点击后，只淡出已经亮起的粒子。
    func canEmit(_ spark: Spark) -> Bool { retired.map { started + spark.delay <= $0 } ?? true }

    func strength(at time: Double) -> Double {
        guard time >= started, time < started + Self.duration else { return 0 }
        guard let retired else { return 1 }
        return 1 - BrandMotion.smooth((time - retired) / Self.retirement)
    }

    func ended(at time: Double) -> Bool { time >= started && strength(at: time) == 0 }

    struct Spark {
        enum Kind { case star, ember, twinkle }
        let origin: CGPoint
        let flight: CGPoint
        let gravity: Double
        let delay: Double
        let life: Double
        let size: Double
        let phase: Double
        let tone: Int
        let kind: Kind

        /// 阻力让粒子先快后慢，重力把轨迹拉成弧线。预留边缘空间，避免窄侧栏截断星芒。
        func point(_ p: Double, in seal: CGRect, bounds: CGSize) -> CGPoint {
            let x = seal.midX + origin.x * seal.width
            let y = seal.midY + origin.y * seal.height
            let dx = min(bounds.width - 5 - x, max(56 - x, flight.x))
            let dy = min(bounds.height - 5 - gravity - y, max(5 - y, flight.y))
            let travel = 1 - pow(1 - p, 3)
            return CGPoint(x: x + dx * travel, y: y + dy * travel + gravity * p * p)
        }

        func opacity(_ p: Double) -> Double {
            guard p > 0, p < 1 else { return 0 }
            let afterglow = kind == .twinkle
            let rise = BrandMotion.smooth(p / (afterglow ? 0.2 : 0.09))
            let fade = 1 - BrandMotion.smooth((p - 0.23) / 0.77)
            let glint = afterglow ? 0.62 + 0.38 * sin(11 * p + phase) : 0.92 + 0.08 * sin(9 * p + phase)
            return rise * fade * glint
        }
    }
}

/// 整片礼花只用一层画布。尾迹取同一颗粒子稍早的位置，帧率改变时长度不变。
struct SparkleField: View {
    let bursts: [SparkleBurst]
    let time: Double
    let center: CGPoint
    let seal: CGSize
    @Environment(\.colorScheme) private var scheme

    private static let bright = [Color(red: 1, green: 0.85, blue: 0.47),
                                 Color(red: 1, green: 0.65, blue: 0.22),
                                 Color(red: 1, green: 0.97, blue: 0.84)]
    private static let dark = [Color(red: 0.86, green: 0.49, blue: 0.05),
                               Color(red: 0.95, green: 0.64, blue: 0.11),
                               Color(red: 0.69, green: 0.36, blue: 0.06)]
    private static let star = SparkleShape().path(in: CGRect(x: -0.5, y: -0.5, width: 1, height: 1))

    var body: some View {
        let colors = scheme == .dark ? Self.bright : Self.dark
        let rect = CGRect(x: center.x - seal.width / 2, y: center.y - seal.height / 2,
                          width: seal.width, height: seal.height)
        Canvas { context, size in
            for burst in bursts {
                let age = time - burst.started
                let strength = burst.strength(at: time)
                guard strength > 0 else { continue }
                var layer = context
                layer.opacity = strength
                ignition(layer, age: age, rect: rect, color: colors[0])
                for spark in burst.sparks where burst.canEmit(spark) {
                    let p = (age - spark.delay) / spark.life
                    let alpha = spark.opacity(p)
                    guard alpha > 0.005 else { continue }
                    let at = spark.point(p, in: rect, bounds: size)
                    let tone = colors[spark.tone]
                    let diameter = spark.size * (0.64 + 0.36 * alpha)
                    var ink = layer
                    ink.opacity *= alpha
                    if spark.kind != .twinkle && p < 0.58 {
                        let past = spark.point(max(0, p - 0.079 / spark.life), in: rect, bounds: size)
                        trail(ink, from: past, to: at, color: tone, width: spark.kind == .star ? 1.25 : 0.85)
                    }
                    if spark.kind == .ember {
                        let dot = CGRect(x: at.x - diameter / 2, y: at.y - diameter / 2, width: diameter, height: diameter)
                        ink.fill(Path(ellipseIn: dot), with: .color(tone))
                    } else {
                        let angle = 0.34 * sin(spark.phase) + 1.08 * p
                        star(ink, at: at, diameter: diameter, rotation: angle, color: tone)
                    }
                }
            }
        }
    }

    /// 标记上的一点亮光划过短弧，在篆字左上方引出第一簇礼花。
    private func ignition(_ context: GraphicsContext, age: Double, rect: CGRect, color: Color) {
        guard age >= 0, age < 0.285 else { return }
        func point(_ t: Double) -> CGPoint {
            let p = BrandMotion.smooth(t / 0.23)
            return CGPoint(x: 48 + (rect.minX + 0.10 * rect.width - 48) * p,
                           y: 22 + (rect.minY + 4 - 22) * p - 10 * sin(.pi * p))
        }
        var ink = context
        ink.opacity *= BrandMotion.smooth(age / 0.045) * (1 - BrandMotion.smooth((age - 0.14) / 0.145))
        let tip = point(age)
        trail(ink, from: point(age - 0.037), to: tip, color: color, width: 1.4)
        star(ink, at: tip, diameter: 7.5, rotation: age * 4, color: color)
    }

    private func trail(_ context: GraphicsContext, from: CGPoint, to: CGPoint, color: Color, width: CGFloat) {
        guard hypot(to.x - from.x, to.y - from.y) > 0.5 else { return }
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        let colors = Gradient(colors: [color.opacity(0), color.opacity(0.8)])
        context.stroke(path, with: .linearGradient(colors, startPoint: from, endPoint: to),
                       style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    private func star(_ context: GraphicsContext, at point: CGPoint, diameter: Double,
                      rotation: Double, color: Color) {
        var ink = context
        ink.translateBy(x: point.x, y: point.y)
        ink.rotate(by: .radians(rotation))
        ink.scaleBy(x: diameter, y: diameter)
        let halo = Gradient(colors: [color.opacity(0.43), color.opacity(0)])
        ink.fill(Path(ellipseIn: CGRect(x: -0.88, y: -0.88, width: 1.76, height: 1.76)),
                 with: .radialGradient(halo, center: .zero, startRadius: 0, endRadius: 0.88))
        ink.fill(Self.star, with: .color(color))
    }
}

// MARK: - 四角星（✨ 那种瘦长带凹口的）

struct SparkleShape: Shape {
    var thinness: CGFloat = 0.18

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let k = r * thinness

        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y),
                       control: CGPoint(x: c.x + k, y: c.y - k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r),
                       control: CGPoint(x: c.x + k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y),
                       control: CGPoint(x: c.x - k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r),
                       control: CGPoint(x: c.x - k, y: c.y - k))
        p.closeSubpath()
        return p
    }
}

// MARK: - 可复现的随机数

/// 礼花参数要"随机但不跳变"：视图重算多少次，同一个 seed 都得是同一把。
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: Int) {
        var s = UInt64(bitPattern: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15
        s = s &+ 0x2545_F491_4F6C_DD1D
        if s == 0 { s = 0x1234_5678_9ABC_DEF0 }
        state = s
    }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
