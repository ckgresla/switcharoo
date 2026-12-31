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
            func dot(_ x: CGFloat, _ y: CGFloat) {
                ctx.fill(Path(ellipseIn: CGRect(x: x - 1.13, y: y - 1.13, width: 2.26, height: 2.26)), with: ink)
            }
            switch mode {
            case .calculator:
                let body = Path(roundedRect: CGRect(x: 2.7, y: 1.6, width: 18.6, height: 20.8), cornerRadius: 5.6)
                ctx.fill(body, with: tint)
                stroke(body)
                line(3.2, 10.6, 20.8, 10.6)
                dot(7.6, 5.9)
                dot(16.4, 5.9)
                stroke(Path { p in
                    p.move(to: .init(x: 10.3, y: 6.6))
                    p.addQuadCurve(to: .init(x: 13.7, y: 6.6), control: .init(x: 12, y: 8.6))
                })
                for y in [14.5, 18.5] { dot(6.9, y); dot(11.1, y) }
                line(16.5, 14.3, 16.5, 18.5)
                line(14.4, 16.4, 18.6, 16.4)
            case .document:
                let cover = Path(roundedRect: CGRect(x: 4, y: 2.3, width: 17.5, height: 19.4), cornerRadius: 4.2)
                ctx.fill(cover, with: tint)
                stroke(cover)
                for y in [7.0, 12.0, 17.0] { line(1.8, y, 6.2, y) }
                ctx.fill(Path { p in
                    p.move(to: .init(x: 13, y: 2.4))
                    p.addLine(to: .init(x: 13, y: 10))
                    p.addLine(to: .init(x: 15.5, y: 8.2))
                    p.addLine(to: .init(x: 18, y: 10))
                    p.addLine(to: .init(x: 18, y: 2.4))
                    p.closeSubpath()
                }, with: ink)
                line(9.6, 13.2, 17.2, 13.2)
                line(9.6, 16.7, 14, 16.7)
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
