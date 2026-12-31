import SwiftUI
import AppKit
import CodeIslandCore

// MARK: - About Page

struct AboutPage: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var updater = UpdateChecker.shared
    @Environment(\.colorScheme) private var scheme

    private static let lastCheckedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        return formatter
    }()

    var body: some View {
        FlowSettingsPageShell(page: .about, title: l10n["about"]) {
            // Minimal centered hero header (macOS / Vibe Island style)
            VStack(spacing: 8) {
                AppLogoView(size: 64)
                    .padding(.bottom, 2)
                Text("Orim Island")
                    .font(.system(size: 20, weight: .bold))
                Text("v\(AppVersion.current)")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .padding(.bottom, 6)

            // Updates card
            FlowSettingsSection {
                FlowSettingsInteractiveRow(verticalPadding: 11) {
                    updater.checkForUpdates()
                } content: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n["update_check_now"])
                                .font(.system(size: 13.5))
                                .foregroundStyle(.primary)
                            if let checkedDate = updater.lastCheckedDate {
                                Text(String(
                                    format: l10n["update_last_checked"],
                                    Self.lastCheckedFormatter.string(from: checkedDate)
                                ))
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                            }
                        }
                        Spacer()
                        updateStatusSection
                    }
                }
                .disabled(updater.state == .checking)

                FlowSettingsDivider(leadingInset: 44)

                aboutNavigationRow(
                    title: String(format: l10n["release_notes_for_version"], AppVersion.current),
                    subtitle: l10n["about_desc1"],
                    icon: "doc.text",
                    trailing: "v\(AppVersion.current)",
                    url: ReleaseNotesLink.url(forVersion: AppVersion.current).absoluteString
                )

                FlowSettingsDivider(leadingInset: 44)

                FlowSettingsRow(verticalPadding: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.clockwise.circle")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n["update_auto_check"])
                                .font(.system(size: 13.5))
                        }
                        Spacer()
                        Toggle("", isOn: $updater.automaticallyChecksForUpdates)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .disabled(updater.isHomebrewInstall)
                    }
                }

                FlowSettingsDivider(leadingInset: 44)

                FlowSettingsRow(verticalPadding: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n["update_auto_download"])
                                .font(.system(size: 13.5))
                            Text(l10n["update_auto_download_desc"])
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $updater.automaticallyDownloadsUpdates)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .disabled(updater.isHomebrewInstall || !updater.automaticallyChecksForUpdates)
                    }
                }

                FlowSettingsDivider(leadingInset: 44)

                FlowSettingsRow(verticalPadding: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "flask")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n["update_include_beta"])
                                .font(.system(size: 13.5))
                            Text(l10n["update_include_beta_desc"])
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $updater.includeBetaUpdates)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .disabled(updater.isHomebrewInstall)
                    }
                }

                if let reason = updater.readOnlyInstallReason {
                    FlowSettingsDivider(leadingInset: 44)
                    FlowSettingsRow(verticalPadding: 10) {
                        readOnlyLocationNotice(reason)
                    }
                }
            }

            // Links card
            FlowSettingsSection {
                aboutNavigationRow(
                    title: "GitHub",
                    icon: "globe",
                    trailing: "can-mrjin/Orim-Island",
                    url: ReleaseNotesLink.repositoryURL
                )

                FlowSettingsDivider(leadingInset: 44)

                aboutNavigationRow(
                    title: "Issues",
                    icon: "ladybug",
                    trailing: "GitHub",
                    url: ReleaseNotesLink.repositoryURL + "/issues"
                )
            }

            // Diagnostics card (matching Vibe Island's clean footer row)
            FlowSettingsSection(footer: l10n["export_diagnostics_desc"]) {
                FlowSettingsInteractiveRow(verticalPadding: 11) {
                    DiagnosticsExporter.export()
                } content: {
                    HStack(spacing: 10) {
                        Image(systemName: "stethoscope")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        Text(l10n["export_diagnostics"])
                            .font(.system(size: 13.5))
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                }
            }
        }
    }

    private func aboutNavigationRow(
        title: String,
        subtitle: String? = nil,
        icon: String,
        trailing: String? = nil,
        url: String
    ) -> some View {
        FlowSettingsInteractiveRow(verticalPadding: 11) {
            if let dest = URL(string: url) {
                NSWorkspace.shared.open(dest)
            }
        } content: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.primary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if let trailing, !trailing.isEmpty {
                    Text(trailing)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder
    private var updateStatusSection: some View {
        switch updater.state {
        case .idle:
            EmptyView()

        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(l10n["check_for_updates"])
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

        case .upToDate:
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 13))
                Text(String(format: l10n["no_update_body"], AppVersion.current))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

        case let .available(version):
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.blue)
                        .font(.system(size: 13))
                    Text(String(format: l10n["update_available_body"], version, AppVersion.current))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if updater.isHomebrewInstall {
                    HStack(spacing: 8) {
                        Text(l10n["update_homebrew_command"])
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(FlowSettingsPalette.valuePillFill(scheme))
                            )
                        aboutButton(l10n["update_copy_command"], icon: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(l10n["update_homebrew_command"], forType: .string)
                        }
                    }
                }
            }

        case let .failed(message):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.system(size: 13))
                Text(String(format: l10n["update_failed_body"], message))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    /// Sparkle cannot replace a bundle it may not write, and its failure alert
    /// never says why. Say it up front, with the one fix that works.
    private func readOnlyLocationNotice(_ reason: AppInstallLocation.ReadOnlyReason) -> some View {
        let message: String
        switch reason {
        case .translocated: message = l10n["readonly_location_translocated"]
        case .diskImage: message = l10n["readonly_location_disk_image"]
        case .readOnlyVolume: message = l10n["readonly_location_volume"]
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.system(size: 13))
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            aboutButton(l10n["open_applications_folder"], icon: "folder") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        )
    }

    private func aboutButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.primary.opacity(0.85))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(FlowSettingsPalette.valuePillFill(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(FlowSettingsPalette.valuePillBorder(scheme), lineWidth: 0.7)
            )
        }
        .buttonStyle(.plain)
        .onHover { h in
            if h { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }

    private func aboutLink(_ title: String, icon: String, url: String) -> some View {
        aboutButton(title, icon: icon) {
            if let u = URL(string: url) { NSWorkspace.shared.open(u) }
        }
    }
}
