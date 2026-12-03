import SwiftUI

/// 连接命中日志：搜索、清空、状态标签
struct ConnectionLogView: View {
    @ObservedObject var proxyManager: ProxyManager
    @ObservedObject private var language = LanguageStore.shared
    @State private var keyword: String = ""

    private var filteredLogs: [ConnectionLog] {
        let logs = proxyManager.recentLogs.reversed()
        let key = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return Array(logs) }
        return logs.filter { log in
            log.processName.localizedCaseInsensitiveContains(key)
                || log.destinationDisplay.localizedCaseInsensitiveContains(key)
                || (log.bundleIdentifier?.localizedCaseInsensitiveContains(key) ?? false)
                || (log.detail?.localizedCaseInsensitiveContains(key) ?? false)
                || statusLabel(log.status).localizedCaseInsensitiveContains(key)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeader(
                title: language.text("logs.title"),
                subtitle: language.text("logs.subtitle")
            )

            SettingsCard {
                HStack(spacing: 10) {
                    TextField(language.text("logs.search"), text: $keyword)
                        .textFieldStyle(.roundedBorder)

                    Button(language.text("common.refresh")) {
                        Task { await proxyManager.fetchLogs() }
                    }

                    Button(language.text("common.clear")) {
                        Task { await proxyManager.clearLogs() }
                    }

                    Spacer()

                    Text("\(filteredLogs.count) / \(proxyManager.recentLogs.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if filteredLogs.isEmpty {
                SettingsCard {
                    Text(proxyManager.recentLogs.isEmpty
                         ? language.text("logs.empty")
                         : language.format("logs.empty.match", keyword))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(filteredLogs) { log in
                            logRow(log)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func logRow(_ log: ConnectionLog) -> some View {
        HStack(alignment: .top, spacing: 10) {
            StatusChip(text: statusLabel(log.status), kind: statusKind(log.status))

            VStack(alignment: .leading, spacing: 3) {
                Text("\(log.processName) → \(log.destinationDisplay)")
                    .font(.caption.monospaced())
                HStack(spacing: 8) {
                    Text(log.timestamp, style: .time)
                    if let bid = log.bundleIdentifier, !bid.isEmpty {
                        Text(bid).lineLimit(1).truncationMode(.middle)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                if let detail = log.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private func statusLabel(_ status: ConnectionLog.Status) -> String {
        switch status {
        case .proxied: return language.text("logs.status.proxied")
        case .bypassed: return language.text("logs.status.bypassed")
        case .failed: return language.text("logs.status.failed")
        case .blockedQUIC: return language.text("logs.status.quic")
        }
    }

    private func statusKind(_ status: ConnectionLog.Status) -> StatusChip.Kind {
        switch status {
        case .proxied: return .success
        case .bypassed: return .neutral
        case .failed: return .danger
        case .blockedQUIC: return .warning
        }
    }
}
