import Foundation
import OSLog

/// 主应用本地 JSON 配置读写（Application Support），不含 App Group
@MainActor
final class ConfigStore: ObservableObject {
    @Published private(set) var config: AppConfig

    private let logger = Logger(subsystem: Constants.subsystem, category: "ConfigStore")
    private let fileURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("AppProxy", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("config.json")

        if let loaded = Self.load(from: fileURL) {
            config = loaded
            logger.info("已从磁盘加载配置，规则数=\(loaded.rules.count)")
        } else {
            config = .default
            logger.info("使用默认配置")
        }
    }

    /// 用完整配置覆盖并持久化
    func update(_ newConfig: AppConfig) {
        config = newConfig
        save()
    }

    /// 局部更新
    func modify(_ block: (inout AppConfig) -> Void) {
        var copy = config
        block(&copy)
        config = copy
        save()
    }

    /// 写入或按 Bundle ID / 路径合并规则
    func upsertRule(_ rule: ProxyRule) {
        if let index = config.rules.firstIndex(where: {
            $0.id == rule.id
                || (rule.bundleIdentifier != nil && $0.bundleIdentifier == rule.bundleIdentifier)
                || (rule.appPath != nil && $0.appPath == rule.appPath)
        }) {
            modify { cfg in
                var merged = rule
                merged.id = cfg.rules[index].id
                cfg.rules[index] = merged
            }
        } else {
            modify { $0.rules.append(rule) }
        }
    }

    func setRuleEnabled(id: UUID, enabled: Bool) {
        guard let index = config.rules.firstIndex(where: { $0.id == id }) else { return }
        modify { $0.rules[index].enabled = enabled }
    }

    func removeRule(id: UUID) {
        modify { $0.rules.removeAll { $0.id == id } }
    }

    /// 按给定顺序重排规则。匹配按列表顺序进行，所以这里会改实际优先级。
    /// 顺序没变时不写盘。
    func reorderRules(ids: [UUID]) {
        let current = config.rules.map(\.id)
        guard ids != current else { return }
        modify { cfg in
            let map = Dictionary(uniqueKeysWithValues: cfg.rules.map { ($0.id, $0) })
            var ordered: [ProxyRule] = []
            var seen = Set<UUID>()
            for id in ids {
                guard let rule = map[id], seen.insert(id).inserted else { continue }
                ordered.append(rule)
            }
            for rule in cfg.rules where !seen.contains(rule.id) {
                ordered.append(rule)
            }
            cfg.rules = ordered
        }
    }

    /// 生成带 activeProxy 的运行时配置（供启停 / IPC）
    func runtimeConfig(systemProxy: ProxyEndpoint?) -> AppConfig {
        var runtime = config
        if runtime.followSystemProxy {
            runtime.activeProxy = systemProxy
        } else {
            runtime.activeProxy = runtime.manualProxy
        }
        return runtime
    }

    // MARK: - Private

    private func save() {
        do {
            // 持久化时清空 activeProxy，避免把瞬时系统代理写死到磁盘
            var toSave = config
            toSave.activeProxy = nil
            let data = try JSONEncoder.ipc.encode(toSave)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            logger.error("保存配置失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func load(from url: URL) -> AppConfig? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.ipc.decode(AppConfig.self, from: data)
    }
}
