import SwiftUI

@main
struct SlingbaseApp: App {
    var body: some Scene {
        WindowGroup {
            opening
                .ignoresSafeArea()
                .statusBarHidden()
                .preferredColorScheme(.dark)
        }
    }

    /// Cycler. The gravity toy of Phases 1 and 2 is still here in DEBUG builds:
    /// launch with `-SBToy YES`.
    @ViewBuilder private var opening: some View {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "SBToy") { ContentView() } else { CyclerView() }
        #else
        CyclerView()
        #endif
    }
}
