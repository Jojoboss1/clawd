import SwiftUI
import ClawdUsage

/// Claude or ChatGPT/Codex plan limits: rings for the main windows, bars for the rest.
struct PlanCard: View {
    var id: ProviderID
    var limits: PlanLimits
    var updatedAt: Date?
    var onGoLive: (() -> Void)?

    var body: some View {
        UsageCard(id: id, subtitle: subtitle) {
            HStack(spacing: 4) {
                if let plan = limits.planName { Badge(text: plan, color: id.tint) }
                switch limits.source {
                case .live: Badge(text: "Live", color: Color(hex: 0x34B36B), symbol: "circle.fill")
                case .logSnapshot: Badge(text: "From logs", color: .secondary, symbol: "doc.text")
                case .claudeCode: Badge(text: "From Claude Code", color: .secondary, symbol: "terminal")
                }
            }
        } content: {
            let main = Array(limits.windows.prefix(2))
            let rest = Array(limits.windows.dropFirst(2))
            if limits.windows.isEmpty {
                Text("No limits reported yet.").font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 12) {
                ForEach(main) { w in
                    VStack(spacing: 6) {
                        RingGauge(percent: w.usedPercent).frame(width: 74, height: 74)
                        VStack(spacing: 1) {
                            Text(w.label).font(.system(size: 12, weight: .semibold, design: .rounded))
                            Text("\(Int(w.leftPercent.rounded()))% left")
                                .font(.system(size: 11, design: .rounded)).monospacedDigit()
                                .foregroundStyle(UsageLevel.color(w.usedPercent))
                            if w.resetsAt == nil, w.usedPercent == 0 {
                                // Claude Code reports no running window: nothing counted in it yet.
                                Text("Not started").font(.system(size: 10.5)).foregroundStyle(.secondary)
                            } else {
                                ResetLabel(date: w.resetsAt).font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
            if !rest.isEmpty {
                VStack(spacing: 7) {
                    ForEach(rest) { w in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(w.label).font(.system(size: 11.5, weight: .medium))
                                Spacer()
                                Text("\(Int(w.usedPercent.rounded()))% used").font(.system(size: 11, design: .rounded)).monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            MeterBar(fraction: w.usedPercent / 100, color: UsageLevel.color(w.usedPercent))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if let extra = limits.extra, extra.isEnabled {
                extraUsage(extra)
            }
            if let credits = limits.credits, credits.hasCredits || credits.unlimited {
                HStack {
                    Label("Credits", systemImage: "creditcard").font(.system(size: 11.5, weight: .medium))
                    Spacer()
                    Text(credits.unlimited ? "Unlimited" : (credits.balance ?? "–"))
                        .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                }
            }
            if case .logSnapshot = limits.source, let onGoLive {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("These numbers come from Codex's own logs and update when you use Codex.")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Go live", action: onGoLive).controlSize(.small)
                }
            }
            if case .claudeCode = limits.source {
                Text("Updates while you use Claude Code.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let note = limits.note {
                Text(note).font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var subtitle: String? {
        switch limits.source {
        case .live: updatedAt.map { "Updated " + UpdatedLabel.ago($0) }
        case let .logSnapshot(asOf), let .claudeCode(asOf): "As of " + UpdatedLabel.ago(asOf)
        }
    }

    @ViewBuilder
    private func extraUsage(_ extra: ExtraUsage) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Extra usage").font(.system(size: 11.5, weight: .medium))
                Spacer()
                if let used = extra.usedCredits, let limit = extra.monthlyLimit {
                    Text("\(used.money()) of \(limit.money())").font(.system(size: 11, design: .rounded)).monospacedDigit()
                } else if let used = extra.usedCredits {
                    Text("\(used.money()) used").font(.system(size: 11, design: .rounded)).monospacedDigit()
                }
            }
            if let u = extra.utilization ?? fraction(extra) {
                MeterBar(fraction: u > 1 ? u / 100 : u, color: id.tint)
            }
        }
    }

    private func fraction(_ e: ExtraUsage) -> Double? {
        guard let used = e.usedCredits, let limit = e.monthlyLimit, limit > 0 else { return nil }
        return (used / limit).double
    }
}
