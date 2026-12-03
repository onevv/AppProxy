import AppKit
import SwiftUI

/// 应用规则列表：添加 / 启停 / 删除 / 自定义路径
struct RuleListView: View {
    @ObservedObject var configStore: ConfigStore
    @ObservedObject private var language = LanguageStore.shared
    var onRulesChanged: () -> Void

    @State private var showCustomPathSheet = false
    @State private var customName = ""
    @State private var customPath = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeader(
                title: language.text("rules.title"),
                subtitle: language.text("rules.subtitle")
            )

            SettingsCard {
                HStack(spacing: 10) {
                    Button {
                        pickApplication()
                    } label: {
                        Label(language.text("rules.add"), systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)

                    Button(language.text("rules.addCustom")) {
                        customName = ""
                        customPath = ""
                        showCustomPathSheet = true
                    }

                    Spacer()

                    Text(language.format(
                        "rules.enabledCount",
                        configStore.config.enabledRules.count,
                        configStore.config.rules.count
                    ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if configStore.config.rules.isEmpty {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(language.text("rules.empty.title"))
                            .font(.headline)
                        Text(language.text("rules.empty.detail"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                SettingsCard(title: language.text("rules.list"), subtitle: nil) {
                    ReorderableRuleList(
                        rules: configStore.config.rules,
                        onCommit: { ids in
                            configStore.reorderRules(ids: ids)
                            onRulesChanged()
                        }
                    ) { rule in
                        ruleRow(rule)
                    } separator: {
                        Divider().padding(.vertical, 8)
                    }
                }
            }
        }
        .sheet(isPresented: $showCustomPathSheet) {
            customPathSheet
        }
    }

    @ViewBuilder
    private func ruleRow(_ rule: ProxyRule) -> some View {
        HStack(spacing: 12) {
            RuleDragHandle(ruleID: rule.id, helpText: language.text("rules.reorder"))

            HStack(spacing: 12) {
                Image(nsImage: icon(for: rule))
                    .resizable()
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(rule.name)
                        .font(.body.weight(.medium))
                    if let bid = rule.bundleIdentifier, !bid.isEmpty {
                        Text(bid)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let path = rule.appPath, !path.isEmpty {
                        Text(path)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            .contentShape(Rectangle())
            .ruleDragSource(rule.id)

            Spacer()

            Toggle(language.text("common.on"), isOn: Binding(
                get: { rule.enabled },
                set: { enabled in
                    configStore.setRuleEnabled(id: rule.id, enabled: enabled)
                    onRulesChanged()
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)

            Button {
                configStore.removeRule(id: rule.id)
                onRulesChanged()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.red.opacity(0.85))
            .help(language.text("common.deleteRule"))
        }
        .padding(.vertical, 2)
    }

    private func icon(for rule: ProxyRule) -> NSImage {
        if let path = rule.appPath, !path.isEmpty {
            return InstalledAppScanner.icon(forPath: path)
        }
        let fallback = NSImage(systemSymbolName: "app", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 32, height: 32))
        fallback.size = NSSize(width: 32, height: 32)
        return fallback
    }

    private func pickApplication() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.appearance = AppearanceStore.shared.preference.nsAppearance
        panel.title = language.text("rules.panel.title")
        panel.prompt = language.text("common.add")

        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let info = InstalledAppScanner.info(forAppAt: url.path) else { return }

        let rule = ProxyRule(
            name: info.name,
            bundleIdentifier: info.bundleIdentifier,
            appPath: info.path,
            enabled: true
        )
        configStore.upsertRule(rule)
        onRulesChanged()
    }

    private var customPathSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(language.text("rules.custom.title"))
                .font(.headline)

            Text(language.text("rules.custom.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField(language.text("rules.custom.name"), text: $customName)
                .textFieldStyle(.roundedBorder)

            HStack {
                TextField(language.text("rules.custom.path"), text: $customPath)
                    .textFieldStyle(.roundedBorder)
                Button(language.text("common.browse")) { browseCustomPath() }
            }

            HStack {
                Button(language.text("common.add")) { addCustomPath() }
                    .buttonStyle(.borderedProminent)
                    .disabled(customPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()

                Button(language.text("common.cancel")) { showCustomPathSheet = false }
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func browseCustomPath() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.appearance = AppearanceStore.shared.preference.nsAppearance
        panel.title = language.text("rules.custom.browseTitle")
        panel.prompt = language.text("rules.custom.choose")
        if panel.runModal() == .OK, let url = panel.url {
            customPath = url.path
            if customName.isEmpty {
                customName = url.lastPathComponent
            }
        }
    }

    private func addCustomPath() {
        let path = (customPath as NSString).standardizingPath
        guard !path.isEmpty else { return }
        let name = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule = ProxyRule(
            name: name.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : name,
            bundleIdentifier: nil,
            appPath: path,
            enabled: true
        )
        configStore.upsertRule(rule)
        showCustomPathSheet = false
        onRulesChanged()
    }
}
