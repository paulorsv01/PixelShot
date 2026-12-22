import Foundation
import Testing
@testable import PixelShot

@MainActor struct UpdaterTests {
    /// Otherwise a build in development would replace itself with the last release.
    @Test func `A debug build never looks for updates`() {
        #expect(Updater(bundle: .main) == nil)
    }
}
