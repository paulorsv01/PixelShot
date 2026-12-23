import PixelKit
import SwiftUI

/// People think of the edges that they want and not of how sensitive something is.
extension EdgeDetector.Sensitivity {
    var title: LocalizedStringKey {
        switch self {
        case .low: "Strong"
        case .medium: "Normal"
        case .high: "Faint"
        }
    }

    var lower: Self { self == .high ? .medium : .low }
    var higher: Self { self == .low ? .medium : .high }
}
