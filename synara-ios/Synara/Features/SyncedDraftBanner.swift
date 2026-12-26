import SwiftUI

/// Shown above the composer when another Synara device saved a newer draft
/// while this one was being typed in. Nothing is overwritten until the user
/// chooses.
struct SyncedDraftBanner: View {
    let truncated: Bool
    let onUse: () -> Void
    let onKeep: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SynaraSpacing.small) {
                headerContent
                Spacer(minLength: SynaraSpacing.small)
                actionButtons
            }
            VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                headerContent
                HStack(spacing: SynaraSpacing.small) {
                    actionButtons
                }
            }
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.vertical, SynaraSpacing.small)
        .background(SynaraColor.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("SyncedDraftBanner")
    }

    private var headerContent: some View {
        HStack(spacing: SynaraSpacing.small) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(SynaraColor.secondaryText)
                .accessibilityHidden(true)
            Text(truncated
                ? String(localized: "Draft updated on another device (too long to sync in full).")
                : String(localized: "Draft updated on another device."))
                .font(SynaraTypography.supporting)
                .foregroundStyle(SynaraColor.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        Button(String(localized: "Keep mine"), action: onKeep)
            .buttonStyle(.bordered)
            .frame(minHeight: SynaraHitTarget.minimum)
            .accessibilityIdentifier("SyncedDraftKeep")
        Button(String(localized: "Use it"), action: onUse)
            .buttonStyle(.borderedProminent)
            .frame(minHeight: SynaraHitTarget.minimum)
            .accessibilityIdentifier("SyncedDraftUse")
    }
}
