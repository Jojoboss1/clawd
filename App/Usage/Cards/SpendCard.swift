import SwiftUI
import Charts
import ClawdUsage

/// Spend (or tokens, when nothing is priced): today, 7 days, this month, a 30-day chart and the top models.
struct SpendCard: View {
    var id: ProviderID
    var report: SpendReport
    var updatedAt: Date?

    private var showTokens: Bool { !report.unpricedModels.isEmpty && report.monthToDate == 0 }

    var body: some View {
        UsageCard(id: id, subtitle: subtitle) {
            HStack(spacing: 4) {
                if report.isEstimate { Badge(text: "Estimate", color: .secondary) }
                if report.usesUTCDays { Badge(text: "UTC", color: .secondary) }
            }
        } content: {
            HStack(spacing: 0) {
                if showTokens {
                    stat("Today", report.tokensToday.compactTokens + " tok", value: Double(report.tokensToday))
                    stat("This month", report.tokensMonth.compactTokens + " tok", value: Double(report.tokensMonth))
                } else {
                    stat("Today", report.today.money(report.currency), value: report.today.double)
                    stat("7 days", report.last7Days.money(report.currency), value: report.last7Days.double)
                    stat("This month", report.monthToDate.money(report.currency), value: report.monthToDate.double)
                }
            }

            chart.frame(height: 46)

            if let budget = report.budget, budget > 0 {
                budgetRow(budget)
            }

            let top = report.byModel.filter { showTokens ? $0.tokens > 0 : $0.amount > 0 }.prefix(3)
            if !top.isEmpty {
                VStack(spacing: 4) {
                    let maxValue = top.map { showTokens ? Double($0.tokens) : $0.amount.double }.max() ?? 1
                    ForEach(Array(top)) { m in
                        let v = showTokens ? Double(m.tokens) : m.amount.double
                        HStack(spacing: 8) {
                            Text(m.model).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                                .frame(width: 128, alignment: .leading)
                            MeterBar(fraction: v / max(maxValue, 0.0001), color: id.tint.opacity(0.75), height: 5)
                            Text(showTokens ? m.tokens.compactTokens : m.amount.money(report.currency))
                                .font(.system(size: 11, design: .rounded)).monospacedDigit()
                                .frame(width: 62, alignment: .trailing)
                        }
                    }
                }
            }

            if showTokens {
                Text("Prices for \(report.unpricedModels.joined(separator: ", ")) aren't in the pricing table, so this shows tokens. Add them in ~/Library/Application Support/Clawd/Pricing.json.")
                    .font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            } else if report.isEstimate {
                Text("What this usage would cost at API prices. Plan subscribers aren't billed this.")
                    .font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var subtitle: String? {
        if let asOf = report.dataAsOf { return "Data as of " + UpdatedLabel.ago(asOf) }
        return updatedAt.map { "Updated " + UpdatedLabel.ago($0) }
    }

    private func stat(_ title: String, _ text: String, value: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: value))
                .animation(.snappy, value: value)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chart: some View {
        let today = Calendar.current.startOfDay(for: .now)
        return Chart(report.daily) { day in
            BarMark(x: .value("Day", day.day, unit: .day),
                    y: .value(showTokens ? "Tokens" : "Spend", showTokens ? Double(day.tokens) : day.amount.double))
                .foregroundStyle(Calendar.current.isDate(day.day, inSameDayAs: today) ? AnyShapeStyle(id.tint.gradient)
                                                                                       : AnyShapeStyle(id.tint.opacity(0.4)))
                .clipShape(RoundedRectangle(cornerRadius: 2))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .accessibilityLabel("Last 30 days")
    }

    private func budgetRow(_ budget: Decimal) -> some View {
        let used = (report.monthToDate / budget).double
        let left = report.budgetLeft ?? 0
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(left >= 0 ? "\(left.money(report.currency)) left" : "\((-left).money(report.currency)) over budget")
                    .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(left >= 0 ? Color.primary : Color(hex: 0xE5484D))
                Spacer()
                Text("of \(budget.money(report.currency)) monthly budget").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            MeterBar(fraction: used, color: UsageLevel.color(used * 100))
        }
        .accessibilityElement(children: .combine)
    }
}
