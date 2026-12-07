import SwiftUI

/// An editorial vignette for the empty workspace, drawn with native vectors at any display scale.
struct WorkspaceIllustration: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            var art = context
            let scale = size.width / 280
            art.scaleBy(x: scale, y: scale)
            let dark = scheme == .dark
            let paper = Color(rgb: dark ? 0x38332F : 0xFFFCF6)
            let edge = Color(rgb: dark ? 0x675B52 : 0xC9BBA9)
            let ink = Color(rgb: dark ? 0xD2BB9D : 0x61584F)
            let coral = Color(rgb: dark ? 0xDE937B : 0xAC523E)
            let wash = Color(rgb: dark ? 0x302722 : 0xF7EDE2)
            let lane = Color(rgb: dark ? 0x473E36 : 0xF3EBDE)
            let note = Color(rgb: dark ? 0x68463C : 0xF0CDC1)

            func round(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
            }
            func fill(_ path: Path, _ color: Color, in layer: GraphicsContext) {
                layer.fill(path, with: .color(color))
            }
            func line(_ path: Path, _ color: Color, width: CGFloat = 1, dash: [CGFloat] = [], in layer: GraphicsContext) {
                layer.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
            }
            func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color, in layer: GraphicsContext) {
                fill(round(x, y, w, h, h / 2), color, in: layer)
            }

            // Warm wash and a loose pencil trail hold the two small objects together.
            let background = Path { p in
                p.move(to: CGPoint(x: 42, y: 89))
                p.addCurve(to: CGPoint(x: 132, y: 24), control1: CGPoint(x: 63, y: 55), control2: CGPoint(x: 83, y: 20))
                p.addCurve(to: CGPoint(x: 239, y: 111), control1: CGPoint(x: 188, y: 20), control2: CGPoint(x: 250, y: 67))
                p.addCurve(to: CGPoint(x: 113, y: 152), control1: CGPoint(x: 231, y: 147), control2: CGPoint(x: 161, y: 154))
                p.addQuadCurve(to: CGPoint(x: 42, y: 89), control: CGPoint(x: 16, y: 146))
                p.closeSubpath()
            }
            fill(background, wash, in: art)
            let trail = Path { p in
                p.move(to: CGPoint(x: 30, y: 119))
                p.addCurve(to: CGPoint(x: 98, y: 161), control1: CGPoint(x: 7, y: 148), control2: CGPoint(x: 55, y: 162))
                p.addQuadCurve(to: CGPoint(x: 243, y: 139), control: CGPoint(x: 180, y: 160))
            }
            line(trail, edge.opacity(0.84), dash: [2, 5], in: art)

            var document = art
            document.translateBy(x: 49, y: 43)
            document.rotate(by: .degrees(-10))
            fill(round(5, 5, 83, 103, 8), lane, in: document)
            line(round(5, 5, 83, 103, 8), edge, in: document)
            let sheet = Path { p in
                p.move(to: CGPoint(x: 8, y: 0)); p.addLine(to: CGPoint(x: 59, y: 0))
                p.addLine(to: CGPoint(x: 83, y: 24)); p.addLine(to: CGPoint(x: 83, y: 95))
                p.addQuadCurve(to: CGPoint(x: 75, y: 103), control: CGPoint(x: 83, y: 103))
                p.addLine(to: CGPoint(x: 8, y: 103)); p.addQuadCurve(to: CGPoint(x: 0, y: 95), control: CGPoint(x: 0, y: 103))
                p.addLine(to: CGPoint(x: 0, y: 8)); p.addQuadCurve(to: CGPoint(x: 8, y: 0), control: .zero)
                p.closeSubpath()
            }
            fill(sheet, paper, in: document)
            line(sheet, edge, width: 1, in: document)
            let fold = Path { p in
                p.move(to: CGPoint(x: 59, y: 0)); p.addLine(to: CGPoint(x: 59, y: 18))
                p.addQuadCurve(to: CGPoint(x: 65, y: 24), control: CGPoint(x: 59, y: 24)); p.addLine(to: CGPoint(x: 83, y: 24))
            }
            line(fold, edge, in: document)
            bar(14, 19, 33, 5, coral, in: document)
            bar(14, 37, 48, 3, ink.opacity(0.66), in: document)
            bar(14, 47, 39, 3, ink.opacity(0.42), in: document)
            fill(round(14, 63, 53, 23, 4), wash, in: document)
            bar(21, 70, 31, 2, ink.opacity(0.58), in: document)
            bar(21, 77, 24, 2, ink.opacity(0.38), in: document)

            var board = art
            board.translateBy(x: 129, y: 57)
            board.rotate(by: .degrees(8))
            fill(round(3, 5, 108, 78, 9), lane, in: board)
            fill(round(0, 0, 108, 78, 9), paper, in: board)
            line(round(0, 0, 108, 78, 9), edge, width: 1, in: board)
            for x: CGFloat in [9, 57] {
                fill(round(x, 9, 42, 60, 5), wash, in: board)
                bar(x + 6, 16, 17, 2, ink.opacity(0.62), in: board)
                fill(round(x + 5, 24, 32, 13, 3), x == 57 ? note : paper, in: board)
                bar(x + 9, 29, 16, 2, x == 57 ? coral : ink.opacity(0.5), in: board)
                if x == 9 {
                    fill(round(x + 5, 42, 32, 13, 3), paper, in: board)
                    bar(x + 9, 47, 20, 2, ink.opacity(0.5), in: board)
                }
            }

            // Three short ink marks keep the scene playful without adding another UI icon.
            let glint = Path { p in
                p.move(to: CGPoint(x: 227, y: 39)); p.addQuadCurve(to: CGPoint(x: 229, y: 29), control: CGPoint(x: 228, y: 33))
                p.move(to: CGPoint(x: 234, y: 43)); p.addQuadCurve(to: CGPoint(x: 243, y: 36), control: CGPoint(x: 239, y: 39))
                p.move(to: CGPoint(x: 238, y: 50)); p.addLine(to: CGPoint(x: 247, y: 49))
            }
            line(glint, coral.opacity(0.85), width: 1, in: art)
        }
        .frame(width: 280, height: 172)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
