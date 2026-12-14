import SwiftUI

@main
struct SlingbaseApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .ignoresSafeArea()
                .statusBarHidden()
                .preferredColorScheme(.dark)
        }
    }
}
