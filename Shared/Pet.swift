import SwiftUI

enum PetStyle: String, CaseIterable, Identifiable {
    case ember = "Ember"
    case pip = "Pip"

    var id: String { rawValue }
    var species: String { self == .ember ? "Sunset cat" : "Cloud dragon" }
    var highlight: Color { self == .ember ? Color(red: 1, green: 0.81, blue: 0.54) : Color(red: 0.77, green: 1, blue: 0.94) }
    var base: Color { self == .ember ? Color(red: 1, green: 0.43, blue: 0.34) : Color(red: 0.52, green: 0.63, blue: 1) }
}

struct Pet: View {
    var style: PetStyle = .ember
    var walking = false
    var active = false
    var hovering = false
    var reactionStarted: Date?
    var voiceWorkStarted: Date?
    var voiceWorkInProgress = false
    var worried = false
    var sleeping = false
    @State private var workPreview = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var working: Bool { voiceWorkStarted != nil && (voiceWorkInProgress || workPreview) }

    var body: some View {
        let animated = walking || active || hovering || reactionStarted != nil || working || worried || sleeping
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion || !animated)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let step = walking && !reduceMotion ? sin(time * 23) : 0
            let glow = active && !reduceMotion ? (sin(time * 6) + 1) / 2 : 0
            let reaction = reactionStarted.map { min(1, max(0, timeline.date.timeIntervalSince($0) / 0.76)) }
            let hop = !reduceMotion && !walking ? reaction.map { sin(.pi * $0) * 11 } ?? 0 : 0
            let sway = hovering && !reduceMotion && !walking ? sin(time * 8) : 0
            let workTime = voiceWorkStarted.map { max(0, timeline.date.timeIntervalSince($0)) } ?? 0
            let laptop = working ? (reduceMotion ? 1 : min(1, workTime / 0.22)) : 0
            let typing = working && !reduceMotion ? sin(workTime * 19) : 0
            Canvas { context, size in
                var ctx = context
                ctx.scaleBy(x: size.width / 128, y: size.height / 128)
                ctx.fill(Path(ellipseIn: CGRect(x: 23 + hop * 0.6, y: 111, width: 83 - hop * 1.2, height: 10)),
                         with: .color(.black.opacity(0.24 - hop * 0.008)))
                ctx.translateBy(x: 0, y: -abs(step) * 4 - glow * 2 - hop - abs(sway) * 1.5)
                let breathe = sleeping && !reduceMotion ? sin(time * 1.6) : 0
                ctx.translateBy(x: 0, y: breathe * 1.2)
                draw(in: ctx, step: step, glow: glow, sway: sway,
                     happy: (hovering || reactionStarted != nil) && !worried, laptop: laptop, typing: typing)
                if worried && !sleeping { drawWorry(in: ctx, time: reduceMotion ? 0 : time) }
                if sleeping && !active && !hovering { drawSleep(in: context, size: size, time: reduceMotion ? 0 : time) }
                if let reaction {
                    drawCelebration(in: context, size: size, progress: reduceMotion ? 0.3 : reaction)
                }
            }
        }
        .task(id: voiceWorkStarted) {
            workPreview = false
            guard let voiceWorkStarted else { return }
            let remaining = 1.3 + voiceWorkStarted.timeIntervalSinceNow
            guard remaining > 0 else { return }
            workPreview = true
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            workPreview = false
        }
        .accessibilityHidden(true)
    }

    private func draw(in context: GraphicsContext, step: Double, glow: Double, sway: Double,
                      happy: Bool, laptop: Double, typing: Double) {
        let ink = Color(red: 0.16, green: 0.15, blue: 0.26)
        let light = style.highlight
        let base = style.base

        func oval(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Path {
            Path(ellipseIn: CGRect(x: x, y: y, width: width, height: height))
        }

        func paint(_ path: Path, from light: Color, to dark: Color) {
            context.fill(path, with: .linearGradient(.init(colors: [light, dark]),
                                                     startPoint: CGPoint(x: 35, y: 22),
                                                     endPoint: CGPoint(x: 101, y: 106)))
            context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }

        func curve(_ points: [CGPoint], color: Color, width: Double) {
            let path = Path { path in
                path.move(to: points[0])
                path.addQuadCurve(to: points[2], control: points[1])
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }

        let tail = [CGPoint(x: 88, y: 96), CGPoint(x: 119, y: 104), CGPoint(x: 113 + sway * 4, y: 73 + step * 6 + sway * 6)]
        curve(tail, color: ink, width: 13)
        curve(tail, color: base, width: 9)

        if style == .pip {
            for direction in [-1.0, 1.0] {
                let wing = Path { p in
                    p.move(to: CGPoint(x: 64 + 24 * direction, y: 96))
                    p.addQuadCurve(to: CGPoint(x: 64 + 50 * direction, y: 66),
                                   control: CGPoint(x: 64 + 51 * direction, y: 96))
                    p.addQuadCurve(to: CGPoint(x: 64 + 22 * direction, y: 80),
                                   control: CGPoint(x: 64 + 33 * direction, y: 65))
                    p.closeSubpath()
                }
                paint(wing, from: Color(red: 0.72, green: 0.73, blue: 1), to: base)
            }
        }

        paint(oval(35, 72, 58, 39), from: light, to: base)
        paint(oval(38 + step * 5, 96, 18, 17), from: light, to: base)
        paint(oval(71 - step * 5, 96, 18, 17), from: light, to: base)
        let head = Path { p in
            p.move(to: CGPoint(x: 23, y: 52))
            if style == .ember {
                p.addQuadCurve(to: CGPoint(x: 29, y: 17), control: CGPoint(x: 22, y: 25))
                p.addQuadCurve(to: CGPoint(x: 51, y: 33), control: CGPoint(x: 35, y: 12))
                p.addQuadCurve(to: CGPoint(x: 77, y: 33), control: CGPoint(x: 64, y: 29))
                p.addQuadCurve(to: CGPoint(x: 101, y: 17), control: CGPoint(x: 95, y: 13))
                p.addQuadCurve(to: CGPoint(x: 105, y: 51), control: CGPoint(x: 106, y: 28))
            } else {
                p.addQuadCurve(to: CGPoint(x: 38, y: 26), control: CGPoint(x: 20, y: 28))
                p.addQuadCurve(to: CGPoint(x: 49, y: 35), control: CGPoint(x: 42, y: 27))
                p.addQuadCurve(to: CGPoint(x: 78, y: 35), control: CGPoint(x: 64, y: 28))
                p.addQuadCurve(to: CGPoint(x: 93, y: 20), control: CGPoint(x: 82, y: 19))
                p.addQuadCurve(to: CGPoint(x: 105, y: 51), control: CGPoint(x: 105, y: 23))
            }
            p.addCurve(to: CGPoint(x: 64, y: 93), control1: CGPoint(x: 124, y: 80), control2: CGPoint(x: 94, y: 95))
            p.addCurve(to: CGPoint(x: 23, y: 52), control1: CGPoint(x: 28, y: 95), control2: CGPoint(x: 8, y: 78))
            p.closeSubpath()
        }
        paint(head, from: light, to: base)
        if style == .ember {
            for x in [30.0, 98.0] {
                let direction = x < 64 ? 1.0 : -1.0
                let ear = Path { p in
                    p.move(to: CGPoint(x: x, y: 24))
                    p.addLine(to: CGPoint(x: x + 13 * direction, y: 36))
                    p.addLine(to: CGPoint(x: x, y: 41))
                    p.closeSubpath()
                }
                context.fill(ear, with: .color(Color(red: 0.96, green: 0.39, blue: 0.52)))
            }
            curve([CGPoint(x: 59, y: 39), CGPoint(x: 60, y: 48), CGPoint(x: 63, y: 50)], color: base, width: 3)
            curve([CGPoint(x: 69, y: 39), CGPoint(x: 68, y: 48), CGPoint(x: 65, y: 50)], color: base, width: 3)
        } else {
            let horn = Path { p in
                p.move(to: CGPoint(x: 54, y: 37))
                p.addQuadCurve(to: CGPoint(x: 65, y: 13), control: CGPoint(x: 57, y: 18))
                p.addQuadCurve(to: CGPoint(x: 72, y: 36), control: CGPoint(x: 72, y: 18))
                p.closeSubpath()
            }
            paint(horn, from: Color(red: 1, green: 0.95, blue: 0.65), to: .orange)
        }

        context.fill(oval(31, 68, 14, 8), with: .color(.pink.opacity(0.36)))
        context.fill(oval(83, 68, 14, 8), with: .color(.pink.opacity(0.36)))
        for x in [43.0, 75.0] {
            if sleeping && !active && !hovering && laptop == 0 {
                curve([CGPoint(x: x, y: 64), CGPoint(x: x + 5, y: 69), CGPoint(x: x + 10, y: 64)], color: ink, width: 2.7)
                continue
            }
            if happy && laptop == 0 {
                curve([CGPoint(x: x, y: 67), CGPoint(x: x + 5, y: 59), CGPoint(x: x + 10, y: 67)], color: ink, width: 2.7)
                continue
            }
            let eyeHeight = active && glow > 0.96 ? 3.0 : 13.0
            context.fill(oval(x, 60 + (13 - eyeHeight) / 2, 10, eyeHeight), with: .color(ink))
            if eyeHeight > 3 {
                context.fill(oval(x + 2, 62, 3.5, 4), with: .color(.white.opacity(0.92)))
            }
        }
        context.fill(oval(61, 69, 6, 4), with: .color(ink))
        curve([CGPoint(x: 56, y: worried ? 82 : 77), CGPoint(x: 64, y: worried ? 75 : happy ? 88 : 84), CGPoint(x: 72, y: worried ? 82 : 77)], color: ink, width: 2.5)
        if active && laptop == 0 {
            let sparkle = Path { p in
                p.move(to: CGPoint(x: 110, y: 30))
                p.addQuadCurve(to: CGPoint(x: 118, y: 38), control: CGPoint(x: 111, y: 37))
                p.addQuadCurve(to: CGPoint(x: 110, y: 46), control: CGPoint(x: 111, y: 39))
                p.addQuadCurve(to: CGPoint(x: 102, y: 38), control: CGPoint(x: 109, y: 39))
                p.addQuadCurve(to: CGPoint(x: 110, y: 30), control: CGPoint(x: 109, y: 37))
                p.closeSubpath()
            }
            context.fill(sparkle, with: .color(light.opacity(0.55 + glow * 0.45)))
        }
        if laptop > 0 { drawLaptop(in: context, ink: ink, reveal: laptop, typing: typing) }
    }

    private func drawLaptop(in context: GraphicsContext, ink: Color, reveal: Double, typing: Double) {
        var ctx = context
        ctx.opacity = reveal
        ctx.translateBy(x: 64, y: 111)
        ctx.scaleBy(x: reveal, y: reveal)
        ctx.translateBy(x: -64, y: -111)
        let lid = Path(roundedRect: CGRect(x: 41, y: 81, width: 46, height: 24), cornerRadius: 4)
        let keyboard = Path { p in
            p.move(to: CGPoint(x: 42, y: 104))
            p.addLine(to: CGPoint(x: 86, y: 104))
            p.addLine(to: CGPoint(x: 92, y: 112))
            p.addLine(to: CGPoint(x: 36, y: 112))
            p.closeSubpath()
        }
        ctx.fill(lid, with: .color(Color(red: 0.16, green: 0.22, blue: 0.33)))
        ctx.stroke(lid, with: .color(ink), lineWidth: 1.7)
        ctx.fill(keyboard, with: .color(Color(red: 0.55, green: 0.65, blue: 0.78)))
        ctx.stroke(keyboard, with: .color(ink), style: StrokeStyle(lineWidth: 1.7, lineJoin: .round))

        let codeColor = Color(red: 0.59, green: 0.94, blue: 0.82)
        for row in 0..<3 {
            let width = row == 2 ? 13 + (typing + 1) * 5 : 21 - Double(row) * 4
            let line = CGRect(x: 48, y: 87 + Double(row) * 5, width: width, height: 1.5)
            ctx.fill(Path(roundedRect: line, cornerRadius: 0.75), with: .color(codeColor.opacity(0.9 - Double(row) * 0.14)))
        }
        for direction in [-1.0, 1.0] {
            let paw = Path(ellipseIn: CGRect(x: 60 + direction * 13, y: 104 - max(0, typing * direction) * 4,
                                             width: 8, height: 5.5))
            ctx.fill(paw, with: .color(style.highlight))
            ctx.stroke(paw, with: .color(ink), lineWidth: 0.9)
        }
    }

    private func drawWorry(in context: GraphicsContext, time: Double) {
        let ink = Color(red: 0.16, green: 0.15, blue: 0.26)
        for (start, end) in [(CGPoint(x: 41, y: 57), CGPoint(x: 53, y: 53)), (CGPoint(x: 87, y: 57), CGPoint(x: 75, y: 53))] {
            let brow = Path { p in p.move(to: start); p.addLine(to: end) }
            context.stroke(brow, with: .color(ink), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        }
        let drip = (sin(time * 3) + 1) * 1.5
        let drop = Path { p in
            p.move(to: CGPoint(x: 101, y: 40 + drip))
            p.addQuadCurve(to: CGPoint(x: 101, y: 54 + drip), control: CGPoint(x: 93, y: 52 + drip))
            p.addQuadCurve(to: CGPoint(x: 101, y: 40 + drip), control: CGPoint(x: 109, y: 52 + drip))
        }
        context.fill(drop, with: .color(Color(red: 0.55, green: 0.8, blue: 1).opacity(0.9)))
        context.stroke(drop, with: .color(ink), lineWidth: 1)
    }

    private func drawSleep(in context: GraphicsContext, size: CGSize, time: Double) {
        var ctx = context
        ctx.scaleBy(x: size.width / 128, y: size.height / 128)
        for index in 0..<3 {
            let phase = (time * 0.35 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
            let text = Text("z").font(.system(size: 9 + Double(index) * 3, weight: .bold, design: .rounded))
                .foregroundColor(style.highlight.opacity(1 - phase))
            ctx.draw(text, at: CGPoint(x: 100 + Double(index) * 7 + phase * 6, y: 34 - Double(index) * 8 - phase * 10))
        }
    }

    private func drawCelebration(in context: GraphicsContext, size: CGSize, progress: Double) {
        var ctx = context
        ctx.scaleBy(x: size.width / 128, y: size.height / 128)
        for (x, y, drift) in [(19.0, 46.0, -7.0), (112, 43, 8), (104, 25, 4)] {
            let center = CGPoint(x: x + drift * progress, y: y - progress * 12)
            let radius = 4 + (1 - progress) * 2
            let star = Path { p in
                p.move(to: CGPoint(x: center.x, y: center.y - radius))
                p.addQuadCurve(to: CGPoint(x: center.x + radius, y: center.y), control: center)
                p.addQuadCurve(to: CGPoint(x: center.x, y: center.y + radius), control: center)
                p.addQuadCurve(to: CGPoint(x: center.x - radius, y: center.y), control: center)
                p.addQuadCurve(to: CGPoint(x: center.x, y: center.y - radius), control: center)
            }
            ctx.fill(star, with: .color(style.highlight.opacity(1 - progress)))
        }
    }
}
