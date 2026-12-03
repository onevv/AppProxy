import SwiftUI

/// 代理设置：跟随系统 / 手动指定 + QUIC 说明
struct ProxySettingsView: View {
    @ObservedObject var configStore: ConfigStore
    @ObservedObject var systemProxyMonitor: SystemProxyMonitor
    @ObservedObject private var language = LanguageStore.shared
    var onSettingsChanged: () -> Void

    @State private var manualHost: String = "127.0.0.1"
    @State private var manualPort: String = "7897"
    @State private var manualProtocol: ProxyProtocolType = .socks5

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeader(
                title: language.text("proxy.title"),
                subtitle: language.text("proxy.subtitle")
            )

            SettingsCard(
                title: language.text("proxy.source.title"),
                subtitle: language.text("proxy.source.subtitle")
            ) {
                Picker(language.text("proxy.source.title"), selection: Binding(
                    get: { configStore.config.followSystemProxy },
                    set: { follow in
                        configStore.modify { $0.followSystemProxy = follow }
                        onSettingsChanged()
                    }
                )) {
                    Text(language.text("proxy.source.follow")).tag(true)
                    Text(language.text("proxy.source.manual")).tag(false)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                HStack {
                    Text(language.format("proxy.source.system", systemProxyMonitor.statusText))
                        .font(.callout)
                    Spacer()
                    Button(language.text("common.refresh")) {
                        systemProxyMonitor.refresh()
                        onSettingsChanged()
                    }
                }
                .foregroundStyle(.secondary)

                Text(language.format("proxy.source.effective", effectiveProxyText))
                    .font(.callout.weight(.medium))
            }

            if !configStore.config.followSystemProxy {
                SettingsCard(
                    title: language.text("proxy.manual.title"),
                    subtitle: language.text("proxy.manual.subtitle")
                ) {
                    Picker(language.text("proxy.manual.title"), selection: $manualProtocol) {
                        Text("SOCKS5").tag(ProxyProtocolType.socks5)
                        Text("HTTP CONNECT").tag(ProxyProtocolType.httpConnect)
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        TextField(language.text("proxy.manual.host"), text: $manualHost)
                            .textFieldStyle(.roundedBorder)
                        TextField(language.text("proxy.manual.port"), text: $manualPort)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 88)
                    }

                    HStack {
                        Button(language.text("proxy.manual.apply")) {
                            applyManualProxy()
                        }
                        .buttonStyle(.borderedProminent)

                        Spacer()

                        if let manual = configStore.config.manualProxy {
                            Text(language.format("proxy.manual.saved", manual.displayString))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            SettingsCard(
                title: language.text("proxy.quit.title"),
                subtitle: language.text("proxy.quit.subtitle")
            ) {
                Toggle(isOn: Binding(
                    get: { configStore.config.keepProxyAfterQuit },
                    set: { value in
                        configStore.modify { $0.keepProxyAfterQuit = value }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(language.text("proxy.quit.toggle"))
                            .font(.body.weight(.medium))
                        Text(configStore.config.keepProxyAfterQuit
                             ? language.text("proxy.quit.on")
                             : language.text("proxy.quit.off"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
            }

            SettingsCard(
                title: language.text("proxy.quic.title"),
                subtitle: nil
            ) {
                Toggle(isOn: Binding(
                    get: { configStore.config.blockQUIC },
                    set: { value in
                        configStore.modify { $0.blockQUIC = value }
                        onSettingsChanged()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(language.text("proxy.quic.toggle"))
                            .font(.body.weight(.medium))
                        Text(language.text("proxy.quic.toggle.detail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                VStack(alignment: .leading, spacing: 8) {
                    Text(language.text("proxy.quic.what"))
                        .font(.callout.weight(.semibold))
                    Text(language.text("proxy.quic.what.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(language.text("proxy.quic.effect"))
                        .font(.callout.weight(.semibold))
                    Text(language.text("proxy.quic.effect.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(language.text("proxy.quic.tip"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .onAppear {
            if let manual = configStore.config.manualProxy {
                manualHost = manual.host
                manualPort = String(manual.port)
                manualProtocol = manual.protocolType
            }
        }
    }

    private var effectiveProxyText: String {
        if configStore.config.followSystemProxy {
            return systemProxyMonitor.currentProxy?.displayString ?? language.text("proxy.effective.none")
        }
        return configStore.config.manualProxy?.displayString ?? language.text("proxy.effective.manualMissing")
    }

    private func applyManualProxy() {
        let host = manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = Int(manualPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        guard !host.isEmpty, port > 0, port <= 65535 else { return }

        let endpoint = ProxyEndpoint(host: host, port: port, protocolType: manualProtocol)
        configStore.modify {
            $0.followSystemProxy = false
            $0.manualProxy = endpoint
        }
        onSettingsChanged()
    }
}
