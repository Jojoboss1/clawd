import SwiftUI
import ClawdCore
import ClawdUsage

struct UsageActions {
    var refresh: () -> Void = {}
    var openSettings: (SettingsTab) -> Void = { _ in }
    var connectClaude: () -> Void = {}
    var goLiveCodex: () -> Void = {}
    var retry: (ProviderID) -> Void = { _ in }
}

/// The breakdown that opens when you click Clawd.
struct UsagePanelView: View {
    let store: UsageStore
    let settings: AppSettings
    var actions: UsageActions
    /// Off for snapshots, which can't render scroll views.
    var scrolls = true

    @State private var contentHeight: CGFloat = 400

    private static let order: [ProviderID] = [.claudePlan, .codexPlan, .claudeCode, .anthropicAPI, .openAIAPI, .codexLocal]

    var body: some View {
        let maxHeight = max(320, (NSScreen.main?.visibleFrame.height ?? 800) - 90)
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)
            if scrolls {
                ScrollView { cards }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(contentHeight, maxHeight - 60))
            } else {
                cards
            }
        }
        .frame(width: 384)
    }

    private var cards: some View {
        VStack(spacing: 10) {
            ForEach(Self.order.filter(store.isEnabled), id: \.self) { id in
                card(for: id)
            }
            footer
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            ClawdStillView(frame: headerFrame, palette: ClawdPalette.from(settings.palette))
                .frame(width: 38, height: 38)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Usage").font(.system(size: 16, weight: .bold, design: .rounded))
                UpdatedLabel(date: store.lastUpdated)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: actions.refresh) {
                Image(systemName: "arrow.clockwise")
                    .symbolEffect(.rotate, options: .repeat(.continuous), isActive: store.isLoading)
            }
            .buttonStyle(.borderless)
            .help("Refresh")
            .accessibilityLabel("Refresh usage")
            Button { actions.openSettings(.general) } label: { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help("Settings")
                .accessibilityLabel("Settings")
        }
        .font(.system(size: 13, weight: .medium))
    }

    private var headerFrame: RenderFrame {
        var pose = Pose()
        let high = store.highestPlanPercent ?? 0
        pose[.mouthOpacity] = 1
        pose[.mouthSmile] = high >= 90 ? -0.5 : 0.8
        pose[.blush] = high >= 90 ? 0 : 0.5
        if high >= 90 { pose[.browOpacity] = 1; pose[.browAngle] = 14 }
        return RenderFrame(pose: pose, eyeStyle: high >= 90 ? .normal : .happy, eyeAmount: high >= 90 ? 0 : 1)
    }

    // MARK: - Cards

    @ViewBuilder
    private func card(for id: ProviderID) -> some View {
        let state = store.state(id)
        VStack(alignment: .leading, spacing: 4) {
            if let snapshot = state.snapshot {
                switch snapshot {
                case let .plan(limits):
                    PlanCard(id: id, limits: limits, updatedAt: state.updatedAt,
                             onGoLive: id == .codexPlan && !settings.codexLiveEnabled ? actions.goLiveCodex : nil)
                case let .spend(report):
                    SpendCard(id: id, report: report, updatedAt: state.updatedAt)
                }
                if let error = state.error {
                    Label("Couldn't refresh: \(error.message)", systemImage: "exclamationmark.triangle")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).padding(.leading, 6)
                }
            } else if let error = state.error {
                SetupCard(id: id, error: error, actions: actions)
            } else {
                UsageCard(id: id, subtitle: "Loading…") { EmptyView() } content: {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var footer: some View {
        Text("Plan limits come from Claude and ChatGPT. Claude Code and Codex amounts are estimated from local logs. ChatGPT chat message caps have no API, so they can't be shown.")
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.top, 2)
    }
}

/// What a card shows before it can show numbers: connect, add a key, try again.
struct SetupCard: View {
    var id: ProviderID
    var error: UsageError
    var actions: UsageActions

    var body: some View {
        UsageCard(id: id, subtitle: nil) { EmptyView() } content: {
            VStack(alignment: .leading, spacing: 8) {
                Text(explanation)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    button
                }
            }
        }
    }

    private var explanation: String {
        switch (id, error) {
        case (.claudePlan, .notConfigured):
            "See your 5-hour and weekly limits. Connect adds a small status line script to Claude Code (in ~/.claude/settings.json) that saves only these numbers each time Claude Code replies, and Clawd also reads the copy Claude Code keeps for /usage. No login or Keychain needed; Disconnect in Settings takes it out again."
        case (.claudePlan, .noData):
            "Connected. Your limits show up here the next time Claude Code replies or checks your usage."
        case (.anthropicAPI, .notConfigured):
            "Add an Anthropic Admin API key (sk-ant-admin…) to see what your organization spent this month."
        case (.openAIAPI, .notConfigured):
            "Add an OpenAI Admin key (sk-admin-…) to see what your organization spent this month."
        case (.claudeCode, .notConfigured):
            "No Claude Code logs found on this Mac yet."
        case (.codexPlan, .notConfigured), (.codexLocal, .notConfigured):
            "No Codex sessions found on this Mac yet."
        default:
            error.message
        }
    }

    @ViewBuilder
    private var button: some View {
        switch (id, error) {
        case (.claudePlan, .notConfigured), (.claudePlan, .setupFailed):
            Button("Connect Claude plan", action: actions.connectClaude).controlSize(.small).buttonStyle(.borderedProminent)
        case (.anthropicAPI, _) where error.isSetupIssue, (.openAIAPI, _) where error.isSetupIssue:
            Button("Add key…") { actions.openSettings(.keys) }.controlSize(.small)
        case (_, .notConfigured):
            EmptyView()
        default:
            Button("Try again") { actions.retry(id) }.controlSize(.small)
        }
    }
}
