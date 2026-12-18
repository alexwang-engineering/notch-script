import SwiftUI
import ServiceManagement

/// Settings › General › Open at login, so the show/hide shortcut and "show when a camera turns on"
/// work after a restart without opening NotchScript first.
struct OpenAtLoginSection: View {
    @State private var status = SMAppService.mainApp.status
    @State private var problem: String?

    var body: some View {
        Section {
            Toggle("Open at login", isOn: Binding(get: { status == .enabled || status == .requiresApproval }, set: change))
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.secondary)
            } else if status == .requiresApproval {
                HStack {
                    Text("Allow NotchScript in Login Items to finish.").foregroundStyle(.secondary)
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }.controlSize(.small)
                }
            }
        }
        .onAppear { status = SMAppService.mainApp.status }
    }

    private func change(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            problem = nil
        } catch {
            problem = "Could not change this: \(error.localizedDescription)"
        }
        status = SMAppService.mainApp.status
    }
}
