import SwiftUI
import ServiceManagement
import ClawdCore
import ClawdUsage

enum SettingsTab: String, Hashable { case general, sources, keys, about }

@Observable
final class SettingsNavigation {
    var tab: SettingsTab = .general
}

struct SettingsView: View {
    let settings: AppSettings
    let store: UsageStore
    let navigation: SettingsNavigation
    var connectClaude: () -> Void

    var body: some View {
        @Bindable var nav = navigation
        TabView(selection: $nav.tab) {
            GeneralSettings(settings: settings)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            SourcesSettings(settings: settings, store: store, connectClaude: connectClaude)
                .tabItem { Label("Sources", systemImage: "chart.bar") }
                .tag(SettingsTab.sources)
            KeysSettings(settings: settings, store: store)
                .tabItem { Label("API Keys", systemImage: "key") }
                .tag(SettingsTab.keys)
            AboutSettings(settings: settings)
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag(SettingsTab.about)
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Bindable var settings: AppSettings
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Show Clawd on the desktop", isOn: $settings.showClawd)
                Picker("Size", selection: $settings.size) {
                    ForEach(ClawdSize.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Colour", selection: $settings.palette) {
                    ForEach(PaletteChoice.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in setLaunchAtLogin(on) }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Personality") {
                Picker("Random faces", selection: $settings.emotionFrequency) {
                    ForEach(EmotionFrequency.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                Toggle("Random thoughts when nothing is happening", isOn: $settings.musingsEnabled)
                Picker("Fall asleep after", selection: $settings.sleepAfterMinutes) {
                    Text("5 minutes").tag(5)
                    Text("10 minutes").tag(10)
                    Text("30 minutes").tag(30)
                    Text("Never").tag(0)
                }
            }
            Section("Usage") {
                Toggle("React to usage (worried, deflated, celebrating)", isOn: $settings.usageReactions)
                LabeledContent("Warn at") {
                    HStack {
                        Slider(value: $settings.warnThreshold, in: 0.5...0.95, step: 0.05)
                        Text("\(Int(settings.warnThreshold * 100))%").monospacedDigit().frame(width: 38, alignment: .trailing)
                    }
                }
                Toggle("Show the highest limit % in the menu bar", isOn: $settings.menuBarPercent)
            }
        }
        .formStyle(.grouped)
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change this: \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

// MARK: - Sources

private struct SourcesSettings: View {
    @Bindable var settings: AppSettings
    let store: UsageStore
    var connectClaude: () -> Void

    var body: some View {
        Form {
            Section {
                row(.claudePlan, $settings.claudePlanEnabled,
                    "5-hour and weekly limits from your Claude subscription, as Claude Code reports them. Connect adds a small status line script to Claude Code that saves only these numbers; Clawd also reads the copy Claude Code keeps for /usage. No login or Keychain access.") {
                    if store.claudePlanConnected {
                        Button("Disconnect") { store.disconnectClaudePlan() }.controlSize(.small)
                    } else {
                        Button("Connect…", action: connectClaude).controlSize(.small)
                    }
                }
                row(.claudeCode, $settings.claudeLocalEnabled,
                    "What your Claude Code usage would cost at API prices, from ~/.claude logs.") { EmptyView() }
            }
            Section {
                row(.codexPlan, $settings.codexPlanEnabled,
                    "5-hour and weekly Codex limits, read from Codex's own logs. Turn on Live to ask ChatGPT directly with your Codex login (read-only), so the numbers stay current even when you aren't using Codex.") {
                    Toggle("Live", isOn: $settings.codexLiveEnabled)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .onChange(of: settings.codexLiveEnabled) { _, _ in store.refresh(.codexPlan) }
                }
                row(.codexLocal, $settings.codexLocalEnabled, "Tokens per day from ~/.codex session logs.") { EmptyView() }
            }
            Section {
                row(.anthropicAPI, $settings.anthropicAPIEnabled, "Organization spend from the Anthropic Admin API.") { EmptyView() }
                row(.openAIAPI, $settings.openAIAPIEnabled, "Organization spend from the OpenAI Admin API.") { EmptyView() }
            }
        }
        .formStyle(.grouped)
        .onChange(of: [settings.claudePlanEnabled, settings.claudeLocalEnabled, settings.codexPlanEnabled,
                       settings.codexLocalEnabled, settings.anthropicAPIEnabled, settings.openAIAPIEnabled]) { _, _ in
            store.sourcesChanged()
        }
    }

    private func row<Extra: View>(_ id: ProviderID, _ on: Binding<Bool>, _ detail: String,
                                  @ViewBuilder extra: () -> Extra) -> some View {
        let state = store.state(id)
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: on) {
                Label(id.cardTitle, systemImage: id.symbol)
            }
            .toggleStyle(.switch)
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Group {
                    if !on.wrappedValue {
                        Text("Off")
                    } else if state.loading {
                        Text("Checking…")
                    } else if let error = state.error {
                        Text(error.message).foregroundStyle(error.isSetupIssue ? Color.secondary : Color.orange)
                    } else if let at = state.updatedAt {
                        Text("OK · updated \(UpdatedLabel.ago(at))").foregroundStyle(Color(hex: 0x34B36B))
                    }
                }
                .font(.caption)
                Spacer()
                if on.wrappedValue {
                    extra()
                    Button("Test") { store.refresh(id) }.controlSize(.small)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - API keys

private struct KeysSettings: View {
    @Bindable var settings: AppSettings
    let store: UsageStore

    var body: some View {
        Form {
            KeyRow(vendor: .anthropic, title: "Anthropic Admin key", store: store,
                   help: "Console → Settings → Admin keys. Needs an organization (not available on individual accounts).",
                   budget: $settings.anthropicBudget, provider: .anthropicAPI)
            KeyRow(vendor: .openai, title: "OpenAI Admin key", store: store,
                   help: "platform.openai.com → Settings → Organization → Admin keys.",
                   budget: $settings.openAIBudget, provider: .openAIAPI)
            Section {
                Text("Keys are stored in your Keychain under “app.clawd.desktop.admin-keys”, only sent to api.anthropic.com and api.openai.com, and never written to disk in plain text. “Left” is your monthly budget minus this month's spend: neither vendor reports a credit balance to Admin keys.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct KeyRow: View {
    let vendor: AdminKeyStore.Vendor
    let title: String
    let store: UsageStore
    let help: String
    @Binding var budget: Double
    let provider: ProviderID

    @State private var draft = ""
    @State private var saved: String?
    @State private var message: String?

    var body: some View {
        Section(title) {
            if let saved {
                LabeledContent("Saved key") {
                    HStack {
                        Text(saved).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                        Button("Remove", role: .destructive) { remove() }
                    }
                }
            }
            HStack {
                SecureField(saved == nil ? "Paste key" : "Replace key", text: $draft)
                    .textContentType(.password)
                Button("Save") { save() }.disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(help).font(.caption).foregroundStyle(.secondary)
            LabeledContent("Monthly budget") {
                TextField("Budget", value: $budget, format: .currency(code: "USD"))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 120)
                    .onSubmit { store.refresh(provider) }
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        saved = (try? store.keys.key(for: vendor)).flatMap { $0 }.map(AdminKeyStore.masked)
    }

    private func save() {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !AdminKeyStore.looksLikeAdminKey(key, for: vendor) {
            message = "That doesn't look like an Admin key (they start with \(vendor.expectedPrefix)). Saved anyway; the test below will tell."
        } else {
            message = nil
        }
        do {
            try store.keys.setKey(key, for: vendor)
            draft = ""
            load()
            store.refresh(provider)
        } catch {
            message = "Couldn't save to the Keychain: \(error.localizedDescription)"
        }
    }

    private func remove() {
        try? store.keys.removeKey(for: vendor)
        saved = nil
        store.refresh(provider)
    }
}

// MARK: - About

private struct AboutSettings: View {
    let settings: AppSettings

    var body: some View {
        VStack(spacing: 10) {
            ClawdStillView(frame: RenderFrame(pose: aboutPose, eyeStyle: .happy, eyeAmount: 1), palette: ClawdPalette.from(settings.palette))
                .frame(width: 120, height: 120)
            Text("Clawd").font(.system(size: 22, weight: .bold, design: .rounded))
            Text("Version 1.0").foregroundStyle(.secondary)
            Text("A friendly desktop buddy that keeps an eye on your Claude and ChatGPT usage.\nClawd is a fan project and isn't affiliated with Anthropic or OpenAI.")
                .multilineTextAlignment(.center)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Custom phrases and prices: ~/Library/Application Support/Clawd/Phrases.json and Pricing.json")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    private var aboutPose: Pose {
        var p = Pose()
        p[.mouthOpacity] = 1; p[.mouthSmile] = 0.9; p[.blush] = 0.6; p[.armR] = 120
        return p
    }
}
