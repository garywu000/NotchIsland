import AppKit
import IslandCore
import SwiftUI
import Testing
@testable import NotchIslandApp

@Test(arguments: [CGFloat(320), CGFloat(500)])
@MainActor func notificationBannerFitsItsContainer(proposedWidth: CGFloat) throws {
    let note = MirroredNotification(id: "call", app: "FaceTime", title: "Sample call", body: "FaceTime Video", actions: ["Decline", "Accept"])
    let renderer = ImageRenderer(content: TransientBanner(event: .appNotification(note)))
    renderer.proposedSize = .init(width: proposedWidth, height: 28)
    let image = try #require(renderer.nsImage)
    #expect(image.size == CGSize(width: min(proposedWidth, 420), height: 28))
}
