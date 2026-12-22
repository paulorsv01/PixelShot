import AVKit
import SwiftUI
import Testing
@testable import PixelShot

@MainActor struct MoviePlayerTests {
    /// The player of SwiftUI compiles without AVKit in the app and takes it down when it is shown.
    @Test func `A recording can be shown in the history`() {
        let host = NSHostingView(rootView: MoviePlayer(player: AVPlayer()).frame(width: 320, height: 200))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize == CGSize(width: 320, height: 200))
    }
}
