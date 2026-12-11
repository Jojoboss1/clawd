import SwiftUI
import ClawdUsage

enum UsageLevel {
    static func color(_ percent: Double) -> Color {
        switch percent {
        case ..<60: Color(hex: 0x34B36B)
        case ..<85: Color(hex: 0xF2A33A)
        default: Color(hex: 0xE5484D)
        }
    }
}

extension ProviderID {
    var symbol: String {
        switch self {
        case .claudePlan: "sparkle"
        case .claudeCode: "terminal"
        case .codexPlan: "bubble.left.and.text.bubble.right"
        case .codexLocal: "chevron.left.forwardslash.chevron.right"
        case .anthropicAPI: "key"
        case .openAIAPI: "key.horizontal"
        }
    }

    var tint: Color {
        switch self {
        case .claudePlan, .claudeCode, .anthropicAPI: Color(hex: 0xD97757)
        case .codexPlan, .codexLocal, .openAIAPI: Color(hex: 0x10A37F)
        }
    }

    var cardTitle: String {
        switch self {
        case .claudePlan: "Claude"
        case .claudeCode: "Claude Code"
        case .codexPlan: "ChatGPT · Codex"
        case .codexLocal: "Codex"
        case .anthropicAPI: "Anthropic API"
        case .openAIAPI: "OpenAI API"
        }
    }
}

extension Decimal {
    var double: Double { NSDecimalNumber(decimal: self).doubleValue }

    func money(_ code: String = "USD") -> String {
        let v = double
        if v != 0, abs(v) < 0.01 { return "<" + (0.01).formatted(.currency(code: code)) }
        return formatted(.currency(code: code).precision(.fractionLength(abs(v) >= 1000 ? 0 : 2)))
    }
}

extension Int {
    var compactTokens: String { formatted(.number.notation(.compactName).precision(.fractionLength(0...1))) }
}

/// A ring that fills with the share used, green → amber → red.
struct RingGauge: View {
    var percent: Double
    var lineWidth: CGFloat = 7
    @State private var shown = 0.0

    var body: some View {
        let p = min(100, max(0, percent))
        ZStack {
            Circle().stroke(.quaternary, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: shown / 100)
                .stroke(UsageLevel.color(p).gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -1) {
                Text("\(Int(p.rounded()))%")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: p))
                Text("used").font(.system(size: 9, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .onAppear { withAnimation(.spring(duration: 0.8, bounce: 0.2)) { shown = p } }
        .onChange(of: p) { _, new in withAnimation(.spring(duration: 0.6, bounce: 0.15)) { shown = new } }
        .accessibilityElement()
        .accessibilityLabel("\(Int(p.rounded())) percent used")
    }
}

/// Thin horizontal meter.
struct MeterBar: View {
    var fraction: Double
    var color: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(color.gradient).frame(width: max(height, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .animation(.spring(duration: 0.6, bounce: 0.15), value: fraction)
        .accessibilityHidden(true)   // the number it shows is always in the text beside it
    }
}

struct Badge: View {
    var text: String
    var color: Color = .secondary
    var symbol: String?

    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.system(size: 8, weight: .bold)) }
            Text(text)
        }
        .font(.system(size: 10, weight: .semibold, design: .rounded))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .foregroundStyle(color)
        .background(color.opacity(0.13), in: Capsule())
    }
}

/// The shared card frame: icon, title, badges, body.
struct UsageCard<Badges: View, Content: View>: View {
    var id: ProviderID
    var subtitle: String?
    @ViewBuilder var badges: Badges
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: id.symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(id.tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(id.cardTitle).font(.system(size: 13, weight: .semibold, design: .rounded))
                    if let subtitle {
                        Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                badges
            }
            content
        }
        .padding(12)
        .background(.background.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(id.cardTitle)
    }
}

/// "Updated 4 min ago", self-updating.
struct UpdatedLabel: View {
    var date: Date?
    var prefix = "Updated"

    var body: some View {
        if let date {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text("\(prefix) \(Self.ago(date, now: context.date))")
            }
        } else {
            Text("Not updated yet")
        }
    }

    static func ago(_ date: Date, now: Date = .now) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 45 { return "just now" }
        return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
    }
}

/// "Resets in 2 hr, 14 min".
struct ResetLabel: View {
    var date: Date?

    var body: some View {
        if let date {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(Self.text(date, now: context.date))
            }
        }
    }

    static func text(_ date: Date, now: Date = .now) -> String {
        let s = date.timeIntervalSince(now)
        guard s > 30 else { return "Resetting now" }
        let f = DateComponentsFormatter()
        f.unitsStyle = .abbreviated
        f.allowedUnits = s >= 86_400 ? [.day, .hour] : (s >= 3600 ? [.hour, .minute] : [.minute])
        f.maximumUnitCount = 2
        return "Resets in " + (f.string(from: s) ?? "")
    }
}
