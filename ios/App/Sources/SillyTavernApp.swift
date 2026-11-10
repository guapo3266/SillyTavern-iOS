import SwiftUI
import STUI

@main
@MainActor
struct SillyTavernApp: App {
    #if NATIVE_UI_TESTS
    private let smokeApp = NativeSmokeFixture.makeIfRequested()
    #endif

    var body: some Scene {
        WindowGroup {
            #if NATIVE_UI_TESTS
            if let smokeApp { RootView(app: smokeApp) } else { RootView() }
            #else
            RootView()
            #endif
        }
    }
}
