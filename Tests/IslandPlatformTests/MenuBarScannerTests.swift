import AppKit
import ApplicationServices
import Testing
@testable import IslandPlatform

@Test func identifiesUnavailableBackgroundProcesses() {
    #expect(MenuBarScanner.isUnavailableBackgroundProcess(policy: .prohibited, error: .cannotComplete))
    #expect(MenuBarScanner.isUnavailableBackgroundProcess(policy: .prohibited, error: .invalidUIElement))
    #expect(!MenuBarScanner.isUnavailableBackgroundProcess(policy: .regular, error: .cannotComplete))
    #expect(!MenuBarScanner.isUnavailableBackgroundProcess(policy: .accessory, error: .cannotComplete))
    #expect(!MenuBarScanner.isUnavailableBackgroundProcess(policy: .prohibited, error: .apiDisabled))
    #expect(!MenuBarScanner.isUnavailableBackgroundProcess(policy: .prohibited, error: .success))
}
