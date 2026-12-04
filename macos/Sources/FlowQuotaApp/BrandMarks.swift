import SwiftUI

/// Vector GitHub Octocat mark normalized to a 24x24 viewBox.
struct GitHubMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 12, y: 2))
        p.addCurve(to: CGPoint(x: 2, y: 12.017),
                   control1: CGPoint(x: 6.477, y: 2),
                   control2: CGPoint(x: 2, y: 6.484))
        p.addCurve(to: CGPoint(x: 8.839, y: 21.521),
                   control1: CGPoint(x: 2, y: 16.442),
                   control2: CGPoint(x: 4.865, y: 20.197))
        p.addCurve(to: CGPoint(x: 9.521, y: 21.038),
                   control1: CGPoint(x: 9.339, y: 21.613),
                   control2: CGPoint(x: 9.521, y: 21.304))
        p.addCurve(to: CGPoint(x: 9.508, y: 19.335),
                   control1: CGPoint(x: 9.521, y: 20.801),
                   control2: CGPoint(x: 9.513, y: 20.170))
        p.addCurve(to: CGPoint(x: 6.139, y: 17.992),
                   control1: CGPoint(x: 6.726, y: 19.940),
                   control2: CGPoint(x: 6.139, y: 17.992))
        p.addCurve(to: CGPoint(x: 5.029, y: 16.526),
                   control1: CGPoint(x: 5.685, y: 16.834),
                   control2: CGPoint(x: 5.029, y: 16.526))
        p.addCurve(to: CGPoint(x: 5.098, y: 15.918),
                   control1: CGPoint(x: 4.121, y: 15.906),
                   control2: CGPoint(x: 5.098, y: 15.918))
        p.addCurve(to: CGPoint(x: 6.628, y: 16.950),
                   control1: CGPoint(x: 6.101, y: 15.988),
                   control2: CGPoint(x: 6.628, y: 16.950))
        p.addCurve(to: CGPoint(x: 9.538, y: 17.782),
                   control1: CGPoint(x: 7.520, y: 18.480),
                   control2: CGPoint(x: 8.969, y: 18.038))
        p.addCurve(to: CGPoint(x: 10.174, y: 16.444),
                   control1: CGPoint(x: 9.630, y: 17.135),
                   control2: CGPoint(x: 9.888, y: 16.694))
        p.addCurve(to: CGPoint(x: 5.619, y: 11.493),
                   control1: CGPoint(x: 7.954, y: 16.191),
                   control2: CGPoint(x: 5.619, y: 15.331))
        p.addCurve(to: CGPoint(x: 6.648, y: 8.805),
                   control1: CGPoint(x: 5.619, y: 10.400),
                   control2: CGPoint(x: 6.009, y: 9.505))
        p.addCurve(to: CGPoint(x: 6.746, y: 6.155),
                   control1: CGPoint(x: 6.545, y: 8.552),
                   control2: CGPoint(x: 6.202, y: 7.533))
        p.addCurve(to: CGPoint(x: 9.496, y: 7.181),
                   control1: CGPoint(x: 6.746, y: 6.155),
                   control2: CGPoint(x: 7.586, y: 5.885))
        p.addCurve(to: CGPoint(x: 12.000, y: 6.844),
                   control1: CGPoint(x: 10.296, y: 6.958),
                   control2: CGPoint(x: 11.150, y: 6.846))
        p.addCurve(to: CGPoint(x: 14.504, y: 7.181),
                   control1: CGPoint(x: 12.850, y: 6.848),
                   control2: CGPoint(x: 13.704, y: 6.960))
        p.addCurve(to: CGPoint(x: 17.251, y: 6.154),
                   control1: CGPoint(x: 16.413, y: 5.885),
                   control2: CGPoint(x: 17.251, y: 6.154))
        p.addCurve(to: CGPoint(x: 17.351, y: 8.805),
                   control1: CGPoint(x: 17.797, y: 7.533),
                   control2: CGPoint(x: 17.453, y: 8.552))
        p.addCurve(to: CGPoint(x: 18.379, y: 11.493),
                   control1: CGPoint(x: 17.991, y: 9.505),
                   control2: CGPoint(x: 18.379, y: 10.400))
        p.addCurve(to: CGPoint(x: 13.813, y: 16.436),
                   control1: CGPoint(x: 18.379, y: 15.341),
                   control2: CGPoint(x: 16.040, y: 16.188))
        p.addCurve(to: CGPoint(x: 14.491, y: 18.291),
                   control1: CGPoint(x: 14.172, y: 16.745),
                   control2: CGPoint(x: 14.491, y: 17.356))
        p.addCurve(to: CGPoint(x: 14.479, y: 21.038),
                   control1: CGPoint(x: 14.491, y: 19.629),
                   control2: CGPoint(x: 14.479, y: 20.710))
        p.addCurve(to: CGPoint(x: 15.167, y: 21.520),
                   control1: CGPoint(x: 14.479, y: 21.306),
                   control2: CGPoint(x: 14.659, y: 21.618))
        p.addCurve(to: CGPoint(x: 22, y: 12.017),
                   control1: CGPoint(x: 19.138, y: 20.194),
                   control2: CGPoint(x: 22, y: 16.440))
        p.addCurve(to: CGPoint(x: 12, y: 2),
                   control1: CGPoint(x: 22, y: 6.484),
                   control2: CGPoint(x: 17.522, y: 2))
        p.closeSubpath()

        return fit(p, in: rect, sourceSize: 24)
    }
}

/// Vector Gitee mark (circle with geometric G cutout) normalized to a 24x24 viewBox.
/// Render with `FillStyle(eoFill: true)` so the inner G punches cleanly through the disc.
struct GiteeMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        // Outer circle (2..22 so it matches GitHubMark's 20pt optical diameter inside 24x24).
        p.addEllipse(in: CGRect(x: 2, y: 2, width: 20, height: 20))

        // Inner G glyph scaled to match the 20pt disc (centered at 12, 12).
        var g = Path()
        g.move(to: CGPoint(x: 18.074, y: 5.333))
        g.addCurve(to: CGPoint(x: 18.666, y: 5.926),
                   control1: CGPoint(x: 18.402, y: 5.333),
                   control2: CGPoint(x: 18.667, y: 5.599))
        g.addLine(to: CGPoint(x: 18.666, y: 7.408))
        g.addCurve(to: CGPoint(x: 18.073, y: 8.000),
                   control1: CGPoint(x: 18.666, y: 7.736),
                   control2: CGPoint(x: 18.401, y: 8.000))
        g.addLine(to: CGPoint(x: 9.777, y: 8.000))
        g.addCurve(to: CGPoint(x: 7.999, y: 9.778),
                   control1: CGPoint(x: 8.795, y: 8.000),
                   control2: CGPoint(x: 7.999, y: 8.796))
        g.addLine(to: CGPoint(x: 7.999, y: 15.408))
        g.addCurve(to: CGPoint(x: 8.592, y: 16.000),
                   control1: CGPoint(x: 7.999, y: 15.735),
                   control2: CGPoint(x: 8.265, y: 16.000))
        g.addLine(to: CGPoint(x: 14.222, y: 16.000))
        g.addCurve(to: CGPoint(x: 16.000, y: 14.222),
                   control1: CGPoint(x: 15.204, y: 16.000),
                   control2: CGPoint(x: 16.000, y: 15.204))
        g.addLine(to: CGPoint(x: 16.000, y: 13.926))
        g.addCurve(to: CGPoint(x: 15.408, y: 13.333),
                   control1: CGPoint(x: 16.000, y: 13.599),
                   control2: CGPoint(x: 15.735, y: 13.333))
        g.addLine(to: CGPoint(x: 11.258, y: 13.333))
        g.addCurve(to: CGPoint(x: 10.666, y: 12.741),
                   control1: CGPoint(x: 10.931, y: 13.333),
                   control2: CGPoint(x: 10.666, y: 13.068))
        g.addLine(to: CGPoint(x: 10.666, y: 11.259))
        g.addCurve(to: CGPoint(x: 11.259, y: 10.667),
                   control1: CGPoint(x: 10.666, y: 10.932),
                   control2: CGPoint(x: 10.932, y: 10.667))
        g.addLine(to: CGPoint(x: 18.074, y: 10.667))
        g.addCurve(to: CGPoint(x: 18.667, y: 11.259),
                   control1: CGPoint(x: 18.401, y: 10.667),
                   control2: CGPoint(x: 18.667, y: 10.932))
        g.addLine(to: CGPoint(x: 18.667, y: 14.667))
        g.addCurve(to: CGPoint(x: 14.667, y: 18.667),
                   control1: CGPoint(x: 18.667, y: 16.876),
                   control2: CGPoint(x: 16.876, y: 18.667))
        g.addLine(to: CGPoint(x: 5.926, y: 18.667))
        g.addCurve(to: CGPoint(x: 5.333, y: 18.074),
                   control1: CGPoint(x: 5.599, y: 18.667),
                   control2: CGPoint(x: 5.333, y: 18.401))
        g.addLine(to: CGPoint(x: 5.333, y: 9.778))
        g.addCurve(to: CGPoint(x: 9.778, y: 5.333),
                   control1: CGPoint(x: 5.333, y: 7.323),
                   control2: CGPoint(x: 7.323, y: 5.333))
        g.closeSubpath()

        let innerScale: CGFloat = 20.0 / 24.0
        let innerTransform = CGAffineTransform(translationX: 2, y: 2).scaledBy(x: innerScale, y: innerScale)
        p.addPath(g.applying(innerTransform))

        return fit(p, in: rect, sourceSize: 24)
    }
}

private func fit(_ path: Path, in rect: CGRect, sourceSize: CGFloat) -> Path {
    let side = min(rect.width, rect.height)
    let scale = side / sourceSize
    let transform = CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2)
        .scaledBy(x: scale, y: scale)
    return path.applying(transform)
}
