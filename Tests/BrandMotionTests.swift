import Foundation

@main
struct BrandMotionTests {
    static func main() {
        var m = BrandMotion(variant: .star)
        precondition(m.opacity(at: 0) == 0 && m.displacement(at: 0) == 0)
        m.tap(to: .moon, at: 0)
        precondition(m.bursts.count == 1 && m.opacity(at: 0) == 0)
        precondition(m.displacement(at: 0.06) > 0.7 && m.displacement(at: 0.22) < 0)
        precondition(m.opacity(at: 1) == 1 && m.opacity(at: 3) == 0)

        let x = m.displacement(at: 0.17)
        let alpha = m.opacity(at: 0.17)
        m.tap(to: .star, at: 0.17)
        precondition(m.displacement(at: 0.17) == x && m.opacity(at: 0.17) == alpha)
        precondition(m.sweep?.start == 0 && m.sweep?.variant == .moon)
        precondition(m.bursts.count == 1 && m.bursts[0].started == 0)
        precondition(m.bursts[0].strength(at: 0.25) > 0 && m.bursts[0].ended(at: 0.36))
        precondition(m.bursts[0].sparks.filter(m.bursts[0].canEmit).allSatisfy { $0.delay <= 0.17 })

        m.tap(to: .sun, at: 0.23)
        precondition(m.bursts.count == 2 && m.bursts[1].started == 0.23)
        precondition(m.opacity(at: 3) > 0 && m.opacity(at: 3.24) == 0)
        m.finish()
        m.tap(to: .moon, at: 5)
        precondition(m.clickCount == 4 && m.bursts.isEmpty && m.sweep?.variant == .moon)
        m.tap(to: .sun, at: 5.1, reduceMotion: true)
        precondition(!m.allowsMotion(false) && m.bursts.isEmpty && m.sweep == nil)
        precondition(m.displacement(at: 5.15) == 0 && m.opacity(at: 6) == 1)
        m.finish()
        precondition(m.variant == .sun && m.opacity(at: 6) == 0 && m.started == nil)

        for i in 1...500 {
            let time = Double(i) / 120 + 10
            let last = m.displacement(at: time)
            m.tap(to: i.isMultiple(of: 2) ? .moon : .star, at: time)
            precondition(m.bursts.count <= 2 && m.displacement(at: time) == last)
            precondition(abs(m.displacement(at: time + 0.004)) < 1.6)
        }
        print("PASS: bounce continuity, click parity, bounded bursts, quiet mode, fade and 500 rapid taps")

        for seed in 1...20 {
            let burst = SparkleBurst(seed: seed, started: 0)
            for spark in burst.sparks {
                precondition(spark.delay + spark.life <= SparkleBurst.duration)
                precondition(spark.opacity(0) == 0 && spark.opacity(1) == 0)
                for width in [200.0, 222.0, 300.0] {
                    let bounds = CGSize(width: width, height: 64)
                    let w = min(120, width - 84)
                    let seal = CGRect(x: 26 + (width - w) / 2, y: 16, width: w, height: 32)
                    for n in 0...60 {
                        let p = Double(n) / 60
                        let point = spark.point(p, in: seal, bounds: bounds)
                        let r = spark.size / 2
                        precondition(point.x >= 52 + r && point.x <= width - r)
                        precondition(point.y >= r && point.y <= bounds.height - r)
                        precondition((0...1).contains(spark.opacity(p)))
                    }
                }
            }
        }
        print("PASS: particle bounds, lifetime and brightness at three sidebar widths")
    }
}
