import ServiceManagement
import SwiftUI

/// macOS keeps this setting, and the user can also change it in System Settings, so it's read again whenever the app comes forward.
struct LoginToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        let _ = Trace.render(Self.self)
        Toggle("Open at Login", isOn: Binding(get: { status == .enabled }, set: set))
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                status = SMAppService.mainApp.status
            }
            .alert("Couldn’t Change Open at Login", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            } message: {
                Text(error ?? "")
            }
    }

    private func set(_ isOn: Bool) {
        // Turned off in System Settings: only the user can allow it again, there.
        if isOn, status == .requiresApproval { return SMAppService.openSystemSettingsLoginItems() }
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Trace.error("Changing the login item failed", error)
            self.error = error.localizedDescription
        }
        status = SMAppService.mainApp.status
    }
}
