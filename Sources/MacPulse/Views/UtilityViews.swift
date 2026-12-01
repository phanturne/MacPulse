import ServiceManagement
import SwiftUI

// MARK: - Junk Cleaner View

struct JunkCleanerView: View {
    @Bindable var state: AppState

    private var allSelected: Bool {
        !state.junkCategories.isEmpty && state.junkCategories.allSatisfy(\.isSelected)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DetailHeader(title: "Safe Junk Cleaner") {
                state.navigate(to: .overview)
            }

            if let freed = state.lastFreedBytes {
                PulseCard(padding: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(PulseTheme.emerald)
                        Text("Freed \(Formatters.bytes(freed)) safely.")
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                    }
                }
            }

            PulseCard(padding: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    if state.isScanningJunk {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Scanning caches, logs, and dev folders…")
                                .font(.system(size: 12))
                                .foregroundStyle(PulseTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 16)
                    } else if state.junkCategories.isEmpty {
                        Text("No reclaimable junk found.")
                            .font(.system(size: 12))
                            .foregroundStyle(PulseTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 16)
                    } else {
                        HStack {
                            Text("Safe regenerable locations")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(PulseTheme.textMuted)
                            Spacer()
                            Button(allSelected ? "Deselect All" : "Select All") {
                                let target = !allSelected
                                for i in state.junkCategories.indices {
                                    state.junkCategories[i].isSelected = target
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(PulseTheme.blue)
                        }
                        .padding(.bottom, 2)

                        ForEach($state.junkCategories) { $cat in
                            JunkCategoryRow(
                                name: cat.name,
                                subtitle: cat.subtitle,
                                bytes: cat.bytes,
                                isSelected: $cat.isSelected
                            )
                        }
                    }
                }
            }

            HStack {
                PillActionButton(
                    title: "Rescan",
                    systemImage: "arrow.clockwise",
                    disabled: state.isScanningJunk || state.isCleaningJunk
                ) {
                    state.scanJunk()
                }

                Spacer()

                PillActionButton(
                    title: state.isCleaningJunk
                        ? "Cleaning…"
                        : "Clean \(Formatters.bytes(state.selectedJunkBytes))",
                    systemImage: "sparkles",
                    tint: PulseTheme.emerald,
                    active: true,
                    disabled: state.isScanningJunk || state.isCleaningJunk || state.selectedJunkBytes == 0
                ) {
                    state.cleanSelectedJunk()
                }
            }
        }
        .onAppear {
            if state.junkCategories.isEmpty && !state.isScanningJunk {
                state.scanJunk()
            }
        }
    }
}

private struct JunkCategoryRow: View {
    let name: String
    let subtitle: String
    let bytes: UInt64
    @Binding var isSelected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: $isSelected)
                .toggleStyle(.checkbox)
                .labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PulseTheme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(PulseTheme.textMuted)
            }
            Spacer()
            Text(Formatters.bytes(bytes))
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(isSelected ? PulseTheme.emerald : PulseTheme.textSecondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(hovering ? Color.white.opacity(0.05) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { isSelected.toggle() }
        .onHover { hovering = $0 }
    }
}

// MARK: - Settings View

struct SettingsView: View {
    @Bindable var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DetailHeader(title: "Settings") {
                state.navigate(to: .overview)
            }

            PulseCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Menu Bar Display")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textSecondary)

                    Picker("", selection: $state.menuBarStyle) {
                        Text("Icon Only").tag(MenuBarStyle.iconOnly)
                        Text("Minimal Dot").tag(MenuBarStyle.minimalDot)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Divider().opacity(0.2)

                    Toggle("Show Temperature in Fahrenheit (°F)", isOn: $state.useFahrenheit)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 12))

                    Toggle("Launch MacPulse at Login", isOn: Binding(
                        get: { state.launchAtLogin },
                        set: { state.setLaunchAtLogin($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))
                }
            }

            PulseCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("AppleSMC Helper")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        Text(state.helperInstalled ? "Installed" : "Not Installed")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(state.helperInstalled ? PulseTheme.emerald : PulseTheme.amber)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background((state.helperInstalled ? PulseTheme.emerald : PulseTheme.amber).opacity(0.14), in: Capsule())
                    }
                    Text(state.helperInstallError ?? "Located at /usr/local/bin/macpulse-smc. Enables 80% battery charge limiting, Discharge mode, and Memory Free Up.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(PulseTheme.textSecondary)

                    HStack(spacing: 8) {
                        PillActionButton(
                            title: state.isInstallingHelper ? "Installing…" : (state.helperInstalled ? "Update Helper…" : "Install Helper…"),
                            tint: state.helperInstalled ? PulseTheme.textPrimary : PulseTheme.amber,
                            active: !state.helperInstalled,
                            disabled: state.isInstallingHelper
                        ) {
                            state.installHelperWithAdminPrompt()
                        }

                        PillActionButton(title: "Re-check") {
                            state.refreshHelperStatus()
                        }

                        Spacer()

                        PillActionButton(title: "Quit MacPulse", tint: PulseTheme.coral, active: true) {
                            state.quitApp()
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }
}
