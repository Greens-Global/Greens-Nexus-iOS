import SwiftUI

// The tab bar's icons, drawn from the canvas SVGs (Design/Source/*.dc.html,
// `<nav aria-label="Main">`), 24×24 viewBox. Unselected: 2pt strokes with
// round caps and joins. Selected: Home and More fill; the others thicken to 2.6.

/// One tab's glyph as a Shape in the SVG's 24-unit space, scaled to the rect.
struct TabGlyphShape: Shape {
    let module: AppModule

    func path(in rect: CGRect) -> Path {
        var p = Path()
        switch module {
        case .home:
            // M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z
            p.move(to: CGPoint(x: 3, y: 10.5))
            p.addLine(to: CGPoint(x: 12, y: 3))
            p.addLine(to: CGPoint(x: 21, y: 10.5))
            p.addLine(to: CGPoint(x: 21, y: 20))
            p.addArc(tangent1End: CGPoint(x: 21, y: 21), tangent2End: CGPoint(x: 20, y: 21), radius: 1)
            p.addLine(to: CGPoint(x: 15, y: 21))
            p.addLine(to: CGPoint(x: 15, y: 15))
            p.addLine(to: CGPoint(x: 9, y: 15))
            p.addLine(to: CGPoint(x: 9, y: 21))
            p.addLine(to: CGPoint(x: 4, y: 21))
            p.addArc(tangent1End: CGPoint(x: 3, y: 21), tangent2End: CGPoint(x: 3, y: 20), radius: 1)
            p.closeSubpath()

        case .workday:
            // circle r9 at 12,12; M12 7v5l3 2
            p.addEllipse(in: CGRect(x: 3, y: 3, width: 18, height: 18))
            p.move(to: CGPoint(x: 12, y: 7))
            p.addLine(to: CGPoint(x: 12, y: 12))
            p.addLine(to: CGPoint(x: 15, y: 14))

        case .tasks:
            // M9 11l3 3L22 4
            p.move(to: CGPoint(x: 9, y: 11))
            p.addLine(to: CGPoint(x: 12, y: 14))
            p.addLine(to: CGPoint(x: 22, y: 4))
            // M21 12v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11
            p.move(to: CGPoint(x: 21, y: 12))
            p.addLine(to: CGPoint(x: 21, y: 19))
            p.addArc(tangent1End: CGPoint(x: 21, y: 21), tangent2End: CGPoint(x: 19, y: 21), radius: 2)
            p.addLine(to: CGPoint(x: 5, y: 21))
            p.addArc(tangent1End: CGPoint(x: 3, y: 21), tangent2End: CGPoint(x: 3, y: 19), radius: 2)
            p.addLine(to: CGPoint(x: 3, y: 5))
            p.addArc(tangent1End: CGPoint(x: 3, y: 3), tangent2End: CGPoint(x: 5, y: 3), radius: 2)
            p.addLine(to: CGPoint(x: 16, y: 3))

        case .tickets:
            // M2 9a3 3 0 0 1 0 6v3a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-3a3 3 0 0 1 0-6V6a2 2 0 0 0-2-2H4a2 2 0 0 0-2 2z
            // The 3-unit notches bite into each side; y grows downward, so an
            // increasing angle runs visually clockwise (`clockwise: false`).
            p.move(to: CGPoint(x: 2, y: 9))
            p.addArc(center: CGPoint(x: 2, y: 12), radius: 3, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            p.addLine(to: CGPoint(x: 2, y: 18))
            p.addArc(tangent1End: CGPoint(x: 2, y: 20), tangent2End: CGPoint(x: 4, y: 20), radius: 2)
            p.addLine(to: CGPoint(x: 20, y: 20))
            p.addArc(tangent1End: CGPoint(x: 22, y: 20), tangent2End: CGPoint(x: 22, y: 18), radius: 2)
            p.addLine(to: CGPoint(x: 22, y: 15))
            p.addArc(center: CGPoint(x: 22, y: 12), radius: 3, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
            p.addLine(to: CGPoint(x: 22, y: 6))
            p.addArc(tangent1End: CGPoint(x: 22, y: 4), tangent2End: CGPoint(x: 20, y: 4), radius: 2)
            p.addLine(to: CGPoint(x: 4, y: 4))
            p.addArc(tangent1End: CGPoint(x: 2, y: 4), tangent2End: CGPoint(x: 2, y: 6), radius: 2)
            p.closeSubpath()
            // M13 5v2 / M13 11v2 / M13 17v2 — the perforation
            for y in [5.0, 11.0, 17.0] {
                p.move(to: CGPoint(x: 13, y: y))
                p.addLine(to: CGPoint(x: 13, y: y + 2))
            }

        case .more:
            // four 7×7 rects, rx 2
            for (x, y) in [(3.0, 3.0), (14.0, 3.0), (3.0, 14.0), (14.0, 14.0)] {
                p.addRoundedRect(in: CGRect(x: x, y: y, width: 7, height: 7), cornerSize: CGSize(width: 2, height: 2))
            }
        }
        let scale = min(rect.width, rect.height) / 24
        return p.applying(CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: rect.minX / scale, y: rect.minY / scale))
    }
}

/// The glyph in its selected or unselected style, at 24pt like the canvas.
struct TabGlyph: View {
    let module: AppModule
    var selected = false
    var size: CGFloat = 24

    /// Home and More switch to a solid fill when selected (`fill="currentColor"`).
    private var fills: Bool { selected && (module == .home || module == .more) }

    var body: some View {
        let shape = TabGlyphShape(module: module)
        let scale = size / 24
        Group {
            if fills {
                shape.fill()
            } else {
                shape.stroke(style: StrokeStyle(lineWidth: (selected ? 2.6 : 2) * scale, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

#Preview {
    VStack(spacing: 24) {
        HStack(spacing: 28) {
            ForEach(AppModule.allCases) { TabGlyph(module: $0) }
        }
        HStack(spacing: 28) {
            ForEach(AppModule.allCases) { TabGlyph(module: $0, selected: true) }
        }
        .foregroundStyle(Color.nx.brand)
    }
    .padding()
    .foregroundStyle(Color.nx.dim)
}
