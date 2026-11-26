import SwiftUI

@main
struct TuckawayApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        Text("Tuckaway")
            .frame(minWidth: 400, minHeight: 300)
    }
}
