import UIKit

/// The iPhone or iPad the app runs on, for a symbol (its texts: `scripts/device-strings.mjs`).
enum ThisDevice {
    @MainActor
    static var symbol: String { UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone" }
}
