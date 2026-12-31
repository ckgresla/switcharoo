import SwiftUI

/// Compact two-tone marks drawn on a 24 point grid. The web pointer uses a
/// transparent knockout so the mark works on either surface.
struct LauncherGlyph: View {
    let mode: LauncherModel.Intent
    var body: some View {
        Canvas { ctx, _ in
            let ink = GraphicsContext.Shading.color(.primary)
            let tint = GraphicsContext.Shading.color(.primary.opacity(0.10))
            let pen = StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
            func stroke(_ path: Path) { ctx.stroke(path, with: ink, style: pen) }
            func line(_ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat) {
                stroke(Path { p in
                    p.move(to: CGPoint(x: x, y: y))
                    p.addLine(to: CGPoint(x: endX, y: endY))
                })
            }
            // Small deviations from the grid echo the hand-drawn marks on the site.
            func arc(_ a: CGPoint, _ control: CGPoint, _ b: CGPoint) {
                stroke(Path { p in
                    p.move(to: a)
                    p.addQuadCurve(to: b, control: control)
                })
            }
            switch mode {
            case .calculator:
                // Four open operators. No housing, screen, or ornament.
                arc(.init(x: 2.5, y: 6.6), .init(x: 5.8, y: 6.1), .init(x: 10, y: 6.25))
                arc(.init(x: 6.2, y: 2.65), .init(x: 6, y: 6.1), .init(x: 6.5, y: 10))
                arc(.init(x: 14.4, y: 6.6), .init(x: 17.8, y: 6.3), .init(x: 21.15, y: 6.5))
                arc(.init(x: 3.4, y: 15), .init(x: 6.2, y: 18.3), .init(x: 9.3, y: 20.5))
                arc(.init(x: 9, y: 14.9), .init(x: 6.2, y: 17.1), .init(x: 3.45, y: 20.8))
                arc(.init(x: 14.15, y: 15.7), .init(x: 17.7, y: 15.3), .init(x: 21.2, y: 15.5))
                arc(.init(x: 14.3, y: 19.9), .init(x: 17.4, y: 19.75), .init(x: 21.1, y: 19.9))
            case .document:
                // A swept pen stroke and a short ink line stay legible at 24 pt.
                var feather = Path()
                feather.move(to: .init(x: 5.6, y: 16.5))
                feather.addCurve(to: .init(x: 19.1, y: 2.2), control1: .init(x: 5, y: 9.8), control2: .init(x: 13, y: 2))
                feather.addQuadCurve(to: .init(x: 20.7, y: 3.8), control: .init(x: 21.1, y: 1.85))
                feather.addQuadCurve(to: .init(x: 18, y: 10.9), control: .init(x: 20.1, y: 8.2))
                feather.addLine(to: .init(x: 14.4, y: 11.5))
                feather.addLine(to: .init(x: 16.1, y: 13.2))
                feather.addQuadCurve(to: .init(x: 5.6, y: 16.5), control: .init(x: 11.9, y: 17.6))
                ctx.fill(feather, with: tint)
                stroke(feather)
                arc(.init(x: 2.65, y: 21), .init(x: 6.6, y: 14.3), .init(x: 14.7, y: 7.5))
                arc(.init(x: 9.6, y: 21), .init(x: 15.1, y: 20.3), .init(x: 20.5, y: 20.75))
            case .web:
                let earth = Path(ellipseIn: CGRect(x: 1.7, y: 1.7, width: 18.8, height: 18.8))
                ctx.fill(earth, with: tint)
                stroke(earth)
                stroke(Path(ellipseIn: CGRect(x: 7.2, y: 1.7, width: 7.8, height: 18.8)))
                line(2, 11.1, 20.2, 11.1)
                let arrow = Path { p in
                    p.move(to: .init(x: 13.3, y: 12.8))
                    for point in [(22.1, 16.1), (18.2, 17.6), (16.7, 21.8)] {
                        p.addLine(to: .init(x: point.0, y: point.1))
                    }
                    p.closeSubpath()
                }
                ctx.blendMode = .destinationOut
                ctx.stroke(arrow, with: ink, style: .init(lineWidth: 4.4, lineJoin: .round))
                ctx.blendMode = .normal
                ctx.fill(arrow, with: ink)
                ctx.stroke(arrow, with: ink, style: .init(lineWidth: 1.2, lineJoin: .round))
            case .search, .google: break
            }
        }
    }
}
