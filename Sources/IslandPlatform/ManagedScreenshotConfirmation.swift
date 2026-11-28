import Foundation

@MainActor @Observable
public final class ManagedScreenshotConfirmation {
    public private(set) var error: String?
    public init() {}

    public func enable(_ service: ScreenshotService) async {
        error = await service.enableManaged() ? nil : "Couldn't change the screenshot settings."
    }

    public func restore(_ service: ScreenshotService) {
        error = service.restoreDefaults() ? nil : "Couldn't change the screenshot settings."
    }
}
