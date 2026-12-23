import Testing
@testable import PixelShot

struct ScreenClutterTests {
    private let finder = "com.apple.finder"
    private let notifications = "com.apple.notificationcenterui"

    /// A folder that is open is something people want to show, and only the desktop behind it is in the way.
    @Test func hidingTheDesktopKeepsTheWindowsOfTheFinder() {
        let hidden = ScreenClutter.desktopItems
        #expect(hidden.includes(layer: -2_147_483_603, of: finder))
        #expect(!hidden.includes(layer: 0, of: finder))
        #expect(!hidden.includes(layer: -2_147_483_625, of: "com.apple.wallpaper.agent"))
    }

    /// The same app draws the widgets of the desktop.
    @Test func widgetsAndNotificationsAreTwoChoices() {
        #expect(ScreenClutter.desktopItems.includes(layer: -2_147_483_600, of: notifications))
        #expect(!ScreenClutter.desktopItems.includes(layer: 21, of: notifications))
        #expect(ScreenClutter.notifications.includes(layer: 21, of: notifications))
        #expect(!ScreenClutter.notifications.includes(layer: -2_147_483_600, of: notifications))
        #expect(!ScreenClutter.notifications.includes(layer: 21, of: "com.example.app"))
    }
}
