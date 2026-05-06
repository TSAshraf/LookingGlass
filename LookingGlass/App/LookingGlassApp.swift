import SwiftUI

@main
struct LookingGlassApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // LookingGlass lives entirely in the menu bar popover.
        Settings { EmptyView() }
    }
}
