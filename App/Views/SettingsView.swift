import OhmKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ThemeController.self) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    @State private var showingSetup = false
    @State private var showingAccount = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Tuya account") {
                    Button(action: openAccount) {
                        HStack {
                            statusLabel
                            Spacer()
                            if let regionName {
                                Text(regionName).foregroundStyle(.secondary)
                            }
                            Image(systemName: model.isConfigured ? "lock.fill" : "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if model.isConfigured {
                    CallBudgetSection()
                }

                Section("Appearance") {
                    Picker("Appearance", selection: Binding(
                        get: { theme.appearance },
                        set: { theme.switchTo($0, from: nil, reduceMotion: reduceMotion) }
                    )) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(isPresented: $showingSetup) { TuyaSetupView() }
            .navigationDestination(isPresented: $showingAccount) { TuyaAccountView() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder private var statusLabel: some View {
        switch model.credentialSource {
        case .keychain:
            Label("Connected", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        case .devFile:
            Label("Connected (Debug file)", systemImage: "hammer.fill").foregroundStyle(.orange)
        case .none:
            Label("Set up Tuya", systemImage: "key.horizontal.fill").foregroundStyle(.tint)
        }
    }

    private var regionName: String? {
        guard let url = model.credentials?.baseURL else { return nil }
        return TuyaRegion.allCases.first { $0.baseURL == url }?.displayName ?? url.host()
    }

    /// Setup needs no unlock (there's nothing to see yet); the account page does, every time.
    private func openAccount() {
        guard model.isConfigured else {
            showingSetup = true
            return
        }
        Task {
            if await OwnerAuthentication.unlock(reason: "Show your Tuya account keys") {
                showingAccount = true
            }
        }
    }
}

/// This device's share of the Tuya API calls: what's used, the limit and the reset day.
private struct CallBudgetSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let budget = model.callBudget
        let now = Date()
        let used = budget.used(at: now)
        let resets = budget.period(containing: now).end
        Section {
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Used this month", value: "\(used.formatted()) of \(budget.monthlyLimit.formatted())")
                ProgressView(value: min(Double(used), Double(budget.monthlyLimit)), total: Double(max(budget.monthlyLimit, 1)))
                Text(paceText(budget.stretch(at: now), resets: resets))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Stepper(
                "Limit: \(budget.monthlyLimit.formatted())",
                value: Binding(get: { budget.monthlyLimit }, set: { model.setCallBudget(monthlyLimit: $0) }),
                in: 1_000...500_000,
                step: 1_000
            )
            Stepper(
                "Resets on day \(budget.resetDay)",
                value: Binding(get: { budget.resetDay }, set: { model.setCallBudget(resetDay: $0) }),
                in: 1...28
            )
        } header: {
            Text("Tuya API calls on this device")
        } footer: {
            Text("""
            Tuya's free trial covers about \(CallBudget.packCalls.formatted()) calls a month, shared by every \
            device using these keys, so each one gets a share. Ohm refreshes less often when this device \
            runs ahead of its share, and stops refreshing on its own near the limit. Set the reset day to \
            match the resource pack's quota refresh in the Tuya console.
            """)
        }
    }

    private func paceText(_ stretch: Double?, resets: Date) -> String {
        let day = resets.formatted(date: .abbreviated, time: .omitted)
        let reset = "Resets \(day)."
        guard let stretch else { return "Automatic refreshing is paused until the reset on \(day)." }
        guard stretch > 1.05 else { return "On pace. \(reset)" }
        return "Ahead of pace: refreshing \(stretch.formatted(.number.precision(.fractionLength(1))))× less often. \(reset)"
    }
}
