import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var keeper: Keeper
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var problem = ""
    private var addable: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { a in
            a.activationPolicy == .regular && a.bundleIdentifier != nil && !keeper.settings.apps.contains { $0.id == a.bundleIdentifier }
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }
    var body: some View {
        Form {
            Section {
                LabeledContent("Now", value: keeper.summary)
                ForEach(keeper.decision.reasons, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
            }
            Section("General") {
                Toggle("Light up a dark screen when I touch the Mac", isOn: $keeper.settings.wakeByHand)
                Toggle("Show the time left in the menu bar", isOn: $keeper.settings.showTime)
                Toggle("Open at login", isOn: Binding(get: { login }, set: { on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; problem = "" }
                    catch { problem = error.localizedDescription }
                    login = SMAppService.mainApp.status == .enabled
                }))
                if !problem.isEmpty { Text(problem).foregroundStyle(.orange) }
            }
            Section("Claude and Codex") {
                Toggle("Stay awake while they are working", isOn: $keeper.settings.whileAI)
                Stepper("Finished after \(Int(keeper.settings.aiWait)) quiet minutes", value: $keeper.settings.aiWait, in: 2...60, step: 1).disabled(!keeper.settings.whileAI)
                Toggle("Keep the screen on too", isOn: $keeper.settings.screenToo)
                Text("Off: Claude and the apps below keep the Mac working, but the screen turns off and locks as usual. A time you pick yourself always keeps the screen on.").font(.callout).foregroundStyle(.secondary)
                Text("Awake looks at when their session files last changed. It never opens them.").font(.callout).foregroundStyle(.secondary)
            }
            Section("While one of these apps is open") {
                ForEach(keeper.settings.apps) { a in
                    HStack { Text(a.name); Spacer(); Button { keeper.settings.apps.removeAll { $0.id == a.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless) }
                }
                Menu("Add an open app") {
                    ForEach(addable, id: \.processIdentifier) { a in
                        Button(a.localizedName ?? "?") { keeper.settings.apps.append(WatchedApp(id: a.bundleIdentifier!, name: a.localizedName ?? a.bundleIdentifier!)) }
                    }
                }.fixedSize()
            }
            Section("Battery") {
                Toggle("Only when plugged in", isOn: $keeper.settings.onlyOnPower)
                Stepper(keeper.settings.batteryFloor == 0 ? "No battery limit" : "Stop at \(Int(keeper.settings.batteryFloor))% battery", value: $keeper.settings.batteryFloor, in: 0...80, step: 5)
                    .disabled(keeper.settings.onlyOnPower)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 700)
    }
}
