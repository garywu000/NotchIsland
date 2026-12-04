import SwiftUI

/// The ⌘C confirmation: the island blooms a little to each side, a green check draws itself on the left and
/// "Copied" settles on the right. Copying again while it shows replays the check.
struct CopiedView: View {
    let sequence: Int
    let notchWidth: CGFloat
    let width: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var badge = false
    @State private var stroke: CGFloat = 0
    @State private var label = false

    private var wing: CGFloat { max(0, (width - notchWidth) / 2) }

    var body: some View {
        HStack(spacing: 0) {
            CopiedCheck(stroke: stroke, size: 20)
                .scaleEffect(badge ? 1 : 0.4)
                .opacity(badge ? 1 : 0)
                .frame(width: wing)
            Color.clear.frame(width: notchWidth)
            Text("Copied")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1).fixedSize()
                .offset(x: label ? 0 : -6)
                .opacity(label ? 1 : 0)
                .frame(width: wing)
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Copied")
        .task(id: sequence) { await play() }
    }

    private func play() async {
        if reduceMotion { badge = true; stroke = 1; label = true; return }
        badge = false; stroke = 0; label = false
        // Wait for the edges to start moving and the closed-island content to fade, so the check never draws over it.
        try? await Task.sleep(for: .milliseconds(150))
        withAnimation(.spring(response: 0.32, dampingFraction: 0.62)) { badge = true }
        withAnimation(.easeOut(duration: 0.28).delay(0.1)) { stroke = 1 }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.85).delay(0.06)) { label = true }
    }
}

/// A green disc with a check stroked onto it; `stroke` 0…1 draws the check from its short arm to the tip.
struct CopiedCheck: View {
    var stroke: CGFloat
    var size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color.green)
            CheckShape()
                .trim(from: 0, to: stroke)
                .stroke(.white, style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round, lineJoin: .round))
                .padding(size * 0.27)
        }
        .frame(width: size, height: size)
    }
}

struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.02))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY - rect.height * 0.08))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.1))
        return p
    }
}
