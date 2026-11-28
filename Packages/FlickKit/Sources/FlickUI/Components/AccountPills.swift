import SwiftUI
import FlickCore

/// Where a profile's accounts come from, said quietly: one small pill per
/// server. Solid = signed in, dashed = to sign in, faded = offline or off
/// (`AccountPills.tsx`).
struct AccountPills: View {
    var accounts: [ProfileAccount]
    /// Where each row of pills sits (`justify-center`, `-end`, `-start`).
    var alignment: HorizontalAlignment = .center

    var body: some View {
        PillFlow(spacing: 6, alignment: alignment) {
            ForEach(Array(accounts.enumerated()), id: \.offset) { _, account in Pill(account: account) }
        }
    }

    private struct Pill: View {
        var account: ProfileAccount
        @Environment(\.onLightBackground) private var onLight

        var body: some View {
            // Black ink on a white (focused) row: white at 50 % vanished there.
            let ink: Color = onLight ? .black : .white
            HStack(spacing: 4) {
                ProviderLogo(kind: account.kind, size: 12.ui)
                Text(account.serverName).lineLimit(1).truncationMode(.tail)
                if account.state == .offline { Text(L("· offline")).fixedSize() }
                if account.state == .disabled { Text(L("· off")).fixedSize() }
            }
            .font(.flick(size: 12, weight: .medium))
            .foregroundStyle(ink.opacity(onLight ? 0.65 : 0.5))
            .padding(.horizontal, 8.ui).padding(.vertical, 2.ui)
            .background {
                switch account.state {
                case .connected: Capsule().fill(ink.opacity(0.07))
                case .pending: Capsule().strokeBorder(ink.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                case .offline, .disabled: Capsule().fill(ink.opacity(0.04))
                }
            }
            .opacity(account.state == .offline || account.state == .disabled ? 0.5 : 1)
            .frame(maxWidth: 160.ui)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ProfileHelpers.accountTitle(account))
        }
    }
}

extension EnvironmentValues {
    /// The content sits on a white surface (a focused row): quiet text turns dark.
    @Entry var onLightBackground = false
}

/// Wrapping rows (`flex flex-wrap`), centred unless told otherwise; never
/// wider than its widest row.
private struct PillFlow: Layout {
    var spacing: CGFloat
    var alignment: HorizontalAlignment

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[Int]] {
        var rows: [[Int]] = [[]]
        var used: CGFloat = 0
        for (i, view) in subviews.enumerated() {
            let w = view.sizeThatFits(.unspecified).width
            if used > 0, used + spacing + w > width { rows.append([]); used = 0 }
            used += (used > 0 ? spacing : 0) + w
            rows[rows.count - 1].append(i)
        }
        return rows
    }

    private func rowWidth(_ row: [Int], _ subviews: Subviews) -> CGFloat {
        let widths: [CGFloat] = row.map { subviews[$0].sizeThatFits(.unspecified).width }
        return widths.reduce(0, +) + spacing * CGFloat(max(row.count - 1, 0))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width ?? .infinity)
        var height: CGFloat = 0
        var widest: CGFloat = 0
        for row in rows {
            let heights: [CGFloat] = row.map { subviews[$0].sizeThatFits(.unspecified).height }
            height += heights.max() ?? 0
            widest = max(widest, rowWidth(row, subviews))
        }
        height += spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: min(proposal.width ?? widest, widest), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            let sizes = row.map { subviews[$0].sizeThatFits(.unspecified) }
            let total = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(row.count - 1, 0))
            var x = switch alignment {
            case .leading: bounds.minX
            case .trailing: bounds.maxX - total
            default: bounds.midX - total / 2
            }
            for (i, size) in zip(row, sizes) {
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += (sizes.map(\.height).max() ?? 0) + spacing
        }
    }
}
