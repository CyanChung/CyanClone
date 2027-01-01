import SwiftUI

/// 同一条时间轴驱动标记、篆字和礼花。只在点击时改变状态，逐帧按时间求值。
struct BrandMotion {
    static let fadeStart = 2.42
    static let duration = 3.0

    private(set) var variant: BrandVariant
    private(set) var clickCount = 0
    private(set) var started: Double?
    private(set) var bursts: [SparkleBurst] = []
    private(set) var settledAfter = 0.0
    static let sweepDuration = 0.78
    private(set) var sweep: (start: Double, variant: BrandVariant)?
    private var spring = Spring()
    private var previousOpacity = 0.0
    private var quiet = false

    init(variant: BrandVariant) { self.variant = variant }

    /// 欠阻尼弹簧的解析解。连点时保留当前位移与速度，再施加一次有上限的冲量。
    private struct Spring {
        var position = 0.0
        var velocity = 0.0

        func advanced(by t: Double) -> Spring {
            guard t < 0.8 else { return Spring() }
            let decay = 9.5, frequency = 18.0
            let c = cos(frequency * t), s = sin(frequency * t)
            let envelope = exp(-decay * t)
            let b = (velocity + decay * position) / frequency
            let x = envelope * (position * c + b * s)
            let v = envelope * frequency * (b * c - position * s) - decay * x
            return Spring(position: x, velocity: v)
        }
    }

    mutating func tap(to next: BrandVariant, at time: Double, reduceMotion: Bool = false) {
        let age = elapsed(at: time)
        previousOpacity = opacity(at: time)
        clickCount &+= 1
        variant = next
        started = time
        quiet = reduceMotion
        if reduceMotion {
            spring = Spring()
            bursts.removeAll()
            sweep = nil
            settledAfter = 0.24
            return
        }
        spring = spring.advanced(by: age)
        spring.velocity = min(33, spring.velocity + 33 * max(0, 1 - max(0, spring.position)))
        // 连点只延长文字的停留时间，让已开始的流光走完，避免跳回右侧。
        if time >= (sweep?.start ?? -.infinity) + Self.sweepDuration {
            sweep = (time, next)
        }
        bursts.removeAll { $0.ended(at: time) }
        for i in bursts.indices { bursts[i].retire(at: time) }
        if !clickCount.isMultiple(of: 2) {
            // 即使连续快速点击，也只保留上一轮的余光。
            bursts = Array(bursts.suffix(1))
            bursts.append(SparkleBurst(seed: clickCount, started: time))
        }
        settledAfter = clickCount.isMultiple(of: 2) ? 0.8 : SparkleBurst.duration
    }

    mutating func finish() {
        started = nil
        sweep = nil
        bursts.removeAll()
        spring = Spring()
        previousOpacity = 0
    }

    func elapsed(at time: Double) -> Double {
        guard let started else { return Self.duration }
        return max(0, time - started)
    }

    func displacement(at time: Double) -> Double {
        spring.advanced(by: elapsed(at: time)).position
    }

    func opacity(at time: Double) -> Double {
        let age = elapsed(at: time)
        let enter = Self.smooth(age / 0.23)
        let leave = Self.smooth((age - Self.fadeStart) / (Self.duration - Self.fadeStart))
        return (previousOpacity + (1 - previousOpacity) * enter) * (1 - leave)
    }

    func allowsMotion(_ reduceMotion: Bool) -> Bool { !quiet && !reduceMotion }

    static func smooth(_ t: Double) -> Double {
        let x = min(1, max(0, t))
        return x * x * (3 - 2 * x)
    }
}

/// 固定 52 × 52 的按钮命中区，只有标记和装饰层移动。侧栏变宽时按原比例排版篆字。
struct BrandMotionFrame: View {
    let motion: BrandMotion
    let time: Double
    let width: CGFloat
    let reduceMotion: Bool
    var tap: () -> Void = {}

    var body: some View {
        let moving = motion.allowsMotion(reduceMotion)
        let age = motion.elapsed(at: time)
        let bounce = moving ? motion.displacement(at: time) : 0
        let alpha = motion.opacity(at: time)
        let height = min(32, max(0, width - 84) / SealArt.aspect)
        let center = CGPoint(x: 26 + width / 2, y: 32)
        let size = CGSize(width: (height * SealArt.aspect).rounded(), height: height)
        ZStack(alignment: .leading) {
            if moving && height > 0 && !motion.bursts.isEmpty && age < motion.settledAfter {
                SparkleField(bursts: motion.bursts, time: time, center: center, seal: size)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if alpha > 0 && height > 0 {
                SealArt.Stars(height: height, color: .primary.opacity(0.9))
                    .overlay {
                        if moving, let sweep = motion.sweep, time - sweep.start < BrandMotion.sweepDuration {
                            // 沿原稿从右向左扫过一道光，只照亮笔画。
                            let progress = BrandMotion.smooth((time - sweep.start) / BrandMotion.sweepDuration)
                            LinearGradient(colors: [.clear, sweep.variant.glyphColor, .clear],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: size.width * 0.56)
                                .offset(x: size.width * (0.8 - progress * 1.6))
                                .frame(width: size.width)
                                .mask(SealArt.Stars(height: height, color: .white))
                                .opacity(0.82)
                        }
                    }
                    .scaleEffect(moving ? 1 - 0.055 * (1 - alpha) + 0.018 * bounce : 1)
                    .opacity(alpha)
                    .position(x: center.x, y: center.y + (moving ? 3 * (1 - alpha) - bounce : 0))
                    .allowsHitTesting(false)
            }

            Button(action: tap) {
                BrandMark(variant: motion.variant, compact: true)
                    .frame(width: 42, height: 42)
                    .scaleEffect(1 + 0.115 * bounce)
                    .rotationEffect(.degrees(-7 * bounce))
                    .offset(y: -2.5 * bounce)
                    .padding(5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BrandPressStyle(moving: moving, bounce: bounce))
            .accessibilityLabel("Cyan Clone · \(motion.variant.title)")
            .help("现在是「\(motion.variant.title)」· 点击随机换一个")
            .padding(.leading, 10)
        }
        .frame(width: width, height: 64, alignment: .leading)
    }
}

private struct BrandPressStyle: ButtonStyle {
    let moving: Bool
    let bounce: Double
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && moving ? 0.91 : 1)
            .opacity(configuration.isPressed ? 1 : min(1, (hovering ? 0.94 : 0.69) + max(0, bounce) * 0.27))
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.easeOut(duration: configuration.isPressed ? 0.065 : 0.1), value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}
