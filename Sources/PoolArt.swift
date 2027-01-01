import SwiftUI

extension Color {
    init(poolRGB rgb: Int) {
        self.init(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255, opacity: 1)
    }
}

/// 以 64 pt 为画板，卡片、列表和分析页共用同一套轮廓。完全离线绘制，不读取原盘图标。
struct PoolSourceArt: View {
    let volume: Volume
    let online: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let folder = !volume.isDevice
        let rotational = volume.deviceMedium.caseInsensitiveCompare("Rotational") == .orderedSame
        let dark = scheme == .dark
        let virtual = volume.isVirtualDevice
        Canvas { context, size in
            let k = min(size.width, size.height) / 64
            context.translateBy(x: (size.width - k * 64) / 2, y: (size.height - k * 64) / 2)
            context.scaleBy(x: k, y: k)
            if folder {
                Self.folder(&context)
            } else {
                Self.drive(&context, online: online, rotational: rotational, virtual: virtual, dark: dark)
            }
        }
        .shadow(color: .black.opacity(dark ? 0.26 : 0.14), radius: 1.4, y: 1.5)
        .accessibilityHidden(true)
    }

    private static func paint(_ colors: [Int], _ start: CGPoint, _ end: CGPoint) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: colors.map(Color.init(poolRGB:))), startPoint: start, endPoint: end)
    }

    private static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
    }

    private static func drive(_ ctx: inout GraphicsContext, online: Bool, rotational: Bool, virtual: Bool, dark: Bool) {
        let body = rect(2, 33, 60, 23, 7)
        ctx.fill(body, with: paint([0x687487,0xE6ECF3,0x8997A8,0x768598,0x9EACBC,0x626E80],
                                   CGPoint(x: 2, y: 44), CGPoint(x: 62, y: 44)))
        ctx.stroke(body, with: .color(.black.opacity(0.28)), lineWidth: 0.85)
        let face = rect(2.5, 37, 59, 17.5, 6.2)
        ctx.fill(face, with: paint([0x101D30,0x334459,0x192738], CGPoint(x: 32,y: 38), CGPoint(x: 32,y: 54)))
        var lid = Path()
        lid.move(to: CGPoint(x: 16, y: 8))
        lid.addLine(to: CGPoint(x: 48, y: 8))
        lid.addQuadCurve(to: CGPoint(x: 54.5, y: 13), control: CGPoint(x: 53, y: 8))
        lid.addLine(to: CGPoint(x: 61.6, y: 35.7))
        lid.addCurve(to: CGPoint(x: 55.5, y: 43), control1: CGPoint(x: 63, y: 40), control2: CGPoint(x: 60.4,y: 43))
        lid.addLine(to: CGPoint(x: 8.5, y: 43))
        lid.addCurve(to: CGPoint(x: 2.4, y: 35.7), control1: CGPoint(x: 3.6,y: 43), control2: CGPoint(x: 1,y: 40))
        lid.addLine(to: CGPoint(x: 9.5, y: 13))
        lid.addQuadCurve(to: CGPoint(x: 16, y: 8), control: CGPoint(x: 11,y: 8))
        lid.closeSubpath()
        let finish: [Int] = virtual ? [0xD0DEFF,0x95AEE7,0x6B84C2] :
            rotational ? [0xA2B1C6,0x63758C,0x3B4B60] :
            dark ? [0xE3ECFA,0xB5C6DC,0x8193AF] : [0xE8F0FA,0xC1CEE0,0x8D9DB3]
        ctx.fill(lid, with: paint(finish, CGPoint(x: 14,y: 8), CGPoint(x: 40,y: 47)))
        ctx.stroke(lid, with: .color(Color(poolRGB: 0x52657E).opacity(0.50)), lineWidth: 0.95)
        ctx.stroke(lid.applying(CGAffineTransform(translationX: 0.96, y: 1.5).scaledBy(x: 0.97,y: 0.945)),
                   with: .color(.white.opacity(0.50)), lineWidth: 1)
        // 盖板中央压印 C 和星芒。
        var stamp = Path()
        stamp.addArc(center: CGPoint(x: 31,y: 24), radius: 9, startAngle: .degrees(32), endAngle: .degrees(315), clockwise: false)
        var star = Path()
        let points = [(39,13),(40.5,17.5),(45,19),(40.5,20.5),(39,25),(37.5,20.5),(33,19),(37.5,17.5)]
        star.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        star.closeSubpath()
        for shadow in [true, false] {
            let transform = CGAffineTransform(translationX: 0,y: shadow ? 7.25 : 6.4).scaledBy(x: 1,y: 0.78)
            let ink = shadow ? Color.white.opacity(0.42) : Color(poolRGB: 0x2E465F).opacity(0.65)
            ctx.stroke(stamp.applying(transform), with: .color(ink), style: StrokeStyle(lineWidth: 2.8,lineCap: .round))
            ctx.fill(star.applying(transform), with: .color(ink))
        }
        for x in stride(from: 10, through: 24, by: 3.5) {
            ctx.fill(rect(x, 46.6, 1.65, 4.6, 0.8), with: .color(Color(poolRGB: 0x0C1625)))
        }
        ctx.fill(rect(45,46.5,10,5,2.5), with: .color(.black.opacity(0.5)))
        ctx.fill(rect(46.5,47.5,7,3,1.5), with: .color(Color(poolRGB: online ? 0x68FFD0 : 0x768598)))
        if online {
            ctx.fill(rect(47,47.7,5.5,1,0.5), with: .color(.white.opacity(0.75)))
        }
    }

    private static func folder(_ ctx: inout GraphicsContext) {
        var tab = Path()
        tab.move(to: CGPoint(x: 4, y: 44))
        tab.addLine(to: CGPoint(x: 4, y: 16))
        tab.addQuadCurve(to: CGPoint(x: 10,y: 10), control: CGPoint(x: 4,y: 10))
        tab.addLine(to: CGPoint(x: 23,y: 10))
        tab.addCurve(to: CGPoint(x: 35,y: 16), control1: CGPoint(x: 29,y: 10), control2: CGPoint(x: 29,y: 16))
        tab.addLine(to: CGPoint(x: 54,y: 16))
        tab.addQuadCurve(to: CGPoint(x: 60,y: 22), control: CGPoint(x: 60,y: 16))
        tab.addLine(to: CGPoint(x: 60,y: 44))
        tab.closeSubpath()
        ctx.fill(tab, with: paint([0x88D6FF,0x3D90E0,0x1E62AF],CGPoint(x: 0,y: 10),CGPoint(x: 0,y: 34)))
        ctx.stroke(tab, with: .color(Color(poolRGB: 0x297DCD).opacity(0.65)), lineWidth: 0.9)
        ctx.fill(rect(8,19.5,47,24,3),with:.color(Color(poolRGB: 0xBCDCF5)))
        ctx.fill(rect(10,21.5,47,24,3),with:.color(.white))
        let cover = rect(2,24,60,31,5.6)
        ctx.fill(cover, with: paint([0x82D5FF,0x5AB2FA,0x328BE9],CGPoint(x: 25,y: 24),CGPoint(x: 32,y: 55)))
        ctx.stroke(cover, with: .color(Color(poolRGB: 0x297ED1).opacity(0.55)),lineWidth: 0.9)
        ctx.stroke(rect(2.8,24.8,58.4,29.4,5),with:.color(.white.opacity(0.4)),lineWidth: 1.2)
        ctx.fill(rect(10,46,15,2.4,1.2),with:.color(.white.opacity(0.55)))
    }
}

/// 流线只作装饰，与数据无关。静态矢量曲线避免主页空闲时持续刷新。
struct PoolBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: [Color(poolRGB: dark ? 0x142537 : 0x102E46),
                                    Color(poolRGB: dark ? 0x12333F : 0x104553),
                                    Color(poolRGB: dark ? 0x142A45 : 0x133C61)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { ctx, size in
                let w = size.width, h = size.height
                let ice = Color(poolRGB: 0x5EE1F1)
                let aqua = Color(poolRGB: 0x3BE1C3)
                ctx.fill(Path(CGRect(origin:.zero, size:size)),
                         with: .radialGradient(Gradient(colors:[aqua.opacity(0.25),.clear]),
                                               center:CGPoint(x:w * 0.20,y:h * 1.33),
                                               startRadius: 0, endRadius:h * 1.55))
                for i in 0..<22 {
                    let t = CGFloat(i) / 21
                    var line = Path()
                    line.move(to: CGPoint(x: w * 0.17, y: h * (1.18 + t * 0.3)))
                    line.addCurve(to: CGPoint(x: w * 0.68, y: h * (0.95 - t * 0.2)),
                                  control1: CGPoint(x:w * 0.38,y:h * (1.15 - t * 0.9)),
                                  control2: CGPoint(x:w * 0.45,y:h * (0.54 + t * 1.0)))
                    line.addCurve(to: CGPoint(x:w * 1.04,y:h * (0.1 + t * 0.72)),
                                  control1: CGPoint(x:w * 0.84,y:h * (1.10 - t * 0.75)),
                                  control2: CGPoint(x:w * 0.94,y:h * (-0.32 + t * 1.45)))
                    ctx.stroke(line, with:.linearGradient(Gradient(stops:[
                        .init(color:.clear,location:0),.init(color:ice.opacity(0.13),location:0.31),
                        .init(color:ice.opacity(0.045),location:0.83),.init(color:aqua.opacity(0.42),location:1)
                    ]), startPoint:CGPoint(x:w * 0.17,y:0),endPoint:CGPoint(x:w,y:0)),lineWidth:0.7)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct PoolDial: View {
    let space: PoolSpace

    var body: some View {
        let from = Color(poolRGB: space.isLow ? 0xFFC976 : 0x6CA5FF)
        let to = Color(poolRGB: space.isLow ? 0xFF9865 : 0x52F2D1)
        let value = space.fraction
        ZStack {
            Canvas { ctx, size in
                let d = min(size.width,size.height)
                let center = CGPoint(x:size.width/2, y:size.height/2)
                let radius = d * 0.404
                let weight = d * 0.085
                let start = -Double.pi/2
                let end = start + 2 * .pi * value
                func point(_ a: Double, _ r: CGFloat) -> CGPoint {
                    CGPoint(x:center.x + CGFloat(cos(a))*r, y:center.y + CGFloat(sin(a))*r)
                }
                for i in 0..<60 {
                    let angle = start + 2 * .pi * Double(i) / 60
                    let major = i.isMultiple(of: 5)
                    var tick = Path()
                    tick.move(to: point(angle,d * 0.468))
                    tick.addLine(to: point(angle,d * (major ? 0.498 : 0.482)))
                    ctx.stroke(tick, with:.color(.white.opacity(major ? 0.50 : 0.23)),lineWidth: major ? 1.25 : 0.7)
                }
                let track = Path(ellipseIn:CGRect(x:center.x-radius,y:center.y-radius,width:radius*2,height:radius*2))
                ctx.stroke(track,with:.color(.white.opacity(0.13)),lineWidth:weight)
                guard value > 0 else { return }
                var arc = Path()
                arc.addArc(center:center,radius:radius,startAngle:.radians(start),endAngle:.radians(end),clockwise:false)
                let inset = value * 0.55
                let colors = Gradient(stops:[.init(color:from,location:0),
                                             .init(color:Color(poolRGB:space.isLow ? 0xFFB560 : 0x36D4E7),location:inset),
                                             .init(color:to,location:value)])
                ctx.stroke(arc,with:.conicGradient(colors,center:center,angle:.radians(start)),
                           style:StrokeStyle(lineWidth:weight,lineCap:value < 0.04 || value > 0.96 ? .butt : .round))
                if value > 0.045 && value < 0.96 {
                    let dot = point(end,radius)
                    ctx.fill(Path(ellipseIn:CGRect(x:dot.x-2,y:dot.y-2,width:4,height:4)),with:.color(.white))
                }
            }
            VStack(spacing: 1) {
                Text(space.usageText).font(.system(size: 15,weight: .semibold,design:.rounded))
                    .minimumScaleFactor(0.65).lineLimit(1)
                Text("已用").font(.system(size: 10,weight: .medium)).foregroundStyle(.white.opacity(0.8))
            }.frame(width: 54)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("已用 \(space.usageText)")
    }
}
