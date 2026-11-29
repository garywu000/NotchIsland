import SwiftUI
import Testing
@testable import NotchIslandApp

@Test @MainActor func headerActionsKeepAMinimumTargetAndFitLongLabels() {
    func measure(_ title: String) -> CGSize {
        NSHostingView(rootView: HeaderTextButton(title: title, action: {}).fixedSize()).fittingSize
    }
    let short = measure("X")
    #expect(short.width >= 24 && short.height >= 24)
    #expect(measure("Clear finished sample items").width > short.width)
    let pill = NSHostingView(rootView: HeaderPillButton(title: "X", isDestructive: true, action: {}).fixedSize())
    #expect(pill.fittingSize.width >= 24 && pill.fittingSize.height >= 24)
}
