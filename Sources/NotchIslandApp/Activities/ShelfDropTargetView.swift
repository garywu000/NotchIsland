import IslandCore
import SwiftUI

/// Drop-target bloom choreography:
/// - Approaching drags reveal a quiet, 60%-opacity dark target tucked directly under the notch.
/// - Entering the acceptance zone triggers a single crisp spring (response 0.28, damping 0.72) that
///   lifts the kind glyph to 1.08×, illuminates a concentric 18% white inner rim (15 pt radius inside
///   the island's 20 pt corner), and raises the content to full contrast—reading like iPhone Dynamic
///   Island's magnetic "catch" rather than a desktop drop box.
/// - Changing drag kinds morphs the glyph via `.symbolEffect(.replace)`; Reduce Motion collapses all
///   scale and symbol transitions to a clean opacity crossfade.
struct ShelfDropTargetView: View {
    let preview: ShelfDropPreview?
    let accepting: Bool
    let reduceMotion: Bool

    init(preview: ShelfDropPreview?, accepting: Bool, reduceMotion: Bool) {
        self.preview = preview
        self.accepting = accepting
        self.reduceMotion = reduceMotion
    }

    private var symbolName: String {
        guard let kind = preview?.kind else {
            return "tray.and.arrow.down.fill"
        }
        switch kind {
        case .file, .promisedFile: return "doc"
        case .image: return "photo"
        case .text: return "text.quote"
        case .link: return "link"
        }
    }

    private var itemCount: Int {
        preview?.count ?? 0
    }

    private var bloomAnimation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.14)
            : .spring(response: 0.28, dampingFraction: 0.72)
    }

    private var accessibilityText: String {
        if itemCount > 1 {
            return "Drop to add, \(itemCount) items"
        }
        return "Drop to add"
    }

    var body: some View {
        let rimShape = RoundedRectangle(cornerRadius: 15, style: .continuous)

        ZStack {
            rimShape
                .fill(
                    LinearGradient(
                        colors: [.clear, .white.opacity(accepting ? 0.05 : 0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    rimShape.strokeBorder(.white.opacity(accepting ? 0.18 : 0), lineWidth: 1.5)
                }
                .padding(.top, 3)
                .padding(.horizontal, 5)
                .padding(.bottom, 5)
                .allowsHitTesting(false)

            VStack(spacing: 6) {
                Image(systemName: symbolName)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .scaleEffect(accepting && !reduceMotion ? 1.08 : 1.0)
                    .frame(height: 26)
                    .accessibilityHidden(true)

                HStack(spacing: 6) {
                    Text("Drop to add")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if itemCount > 1 {
                        Text("\(itemCount) items")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(.white.opacity(0.16)))
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .opacity.combined(with: .scale(scale: 0.86))
                            )
                    }
                }
            }
            .opacity(accepting ? 1.0 : 0.60)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(bloomAnimation, value: accepting)
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82), value: itemCount)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(accepting ? "Ready to drop" : "")
    }
}
