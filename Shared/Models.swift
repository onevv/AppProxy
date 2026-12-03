import Foundation

/// 上游代理协议类型
enum ProxyProtocolType: String, Codable, Equatable, CaseIterable {
    case socks5
    case httpConnect
}

/// 代理服务器端点
struct ProxyEndpoint: Codable, Equatable, Hashable {
    var host: String
    var port: Int
    var protocolType: ProxyProtocolType

    var displayString: String {
        let proto = protocolType == .socks5 ? "SOCKS5" : "HTTP"
        return "\(host):\(port) (\(proto))"
    }

    var isValid: Bool {
        !host.isEmpty && port > 0 && port <= 65535
    }
}

/// 按应用透明代理规则
struct ProxyRule: Codable, Equatable, Identifiable, Hashable {
    var id: UUID
    /// 显示名称（如 ExampleApp）
    var name: String
    /// 目标 Bundle ID（可为空，仅按路径匹配）
    var bundleIdentifier: String?
    /// `.app` 路径前缀，例如 `/Applications/Example.app`
    var appPath: String?
    /// 是否启用该规则
    var enabled: Bool

    init(
        id: UUID = UUID(),
        name: String,
        bundleIdentifier: String? = nil,
        appPath: String? = nil,
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.appPath = appPath
        self.enabled = enabled
    }
}

/// 主应用与扩展同步的完整运行配置
struct AppConfig: Codable, Equatable {
    /// 是否自动跟随 macOS 系统代理
    var followSystemProxy: Bool
    /// 手动指定的代理（followSystemProxy == false 时生效）
    var manualProxy: ProxyEndpoint?
    /// 主应用解析后的当前生效代理；扩展只读此字段。系统代理关闭且无手动代理时为 nil
    var activeProxy: ProxyEndpoint?
    /// 应用规则列表
    var rules: [ProxyRule]
    /// 是否拦截目标 App 的 UDP 443（禁用 QUIC，强制降级 TCP）
    var blockQUIC: Bool
    /// 总开关：关闭时扩展对所有流放行
    var masterEnabled: Bool
    /// 用户期望的代理开关。用于下次启动恢复；若开启「退出后保持代理」则退出时也不清掉
    var preferProxyEnabled: Bool
    /// 退出 App 后是否继续由系统扩展维持透明代理（无需菜单栏进程常驻）
    var keepProxyAfterQuit: Bool

    static let `default` = AppConfig(
        followSystemProxy: true,
        manualProxy: nil,
        activeProxy: nil,
        rules: [],
        blockQUIC: false,
        masterEnabled: true,
        preferProxyEnabled: false,
        keepProxyAfterQuit: false
    )

    enum CodingKeys: String, CodingKey {
        case followSystemProxy
        case manualProxy
        case activeProxy
        case rules
        case blockQUIC
        case masterEnabled
        case preferProxyEnabled
        case keepProxyAfterQuit
    }

    init(
        followSystemProxy: Bool,
        manualProxy: ProxyEndpoint?,
        activeProxy: ProxyEndpoint?,
        rules: [ProxyRule],
        blockQUIC: Bool,
        masterEnabled: Bool,
        preferProxyEnabled: Bool,
        keepProxyAfterQuit: Bool
    ) {
        self.followSystemProxy = followSystemProxy
        self.manualProxy = manualProxy
        self.activeProxy = activeProxy
        self.rules = rules
        self.blockQUIC = blockQUIC
        self.masterEnabled = masterEnabled
        self.preferProxyEnabled = preferProxyEnabled
        self.keepProxyAfterQuit = keepProxyAfterQuit
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        followSystemProxy = try container.decodeIfPresent(Bool.self, forKey: .followSystemProxy) ?? true
        manualProxy = try container.decodeIfPresent(ProxyEndpoint.self, forKey: .manualProxy)
        activeProxy = try container.decodeIfPresent(ProxyEndpoint.self, forKey: .activeProxy)
        rules = try container.decodeIfPresent([ProxyRule].self, forKey: .rules) ?? []
        blockQUIC = try container.decodeIfPresent(Bool.self, forKey: .blockQUIC) ?? false
        masterEnabled = try container.decodeIfPresent(Bool.self, forKey: .masterEnabled) ?? true
        preferProxyEnabled = try container.decodeIfPresent(Bool.self, forKey: .preferProxyEnabled) ?? false
        // 默认关闭：退出 App 时停止代理，并记住开关状态供下次启动恢复
        keepProxyAfterQuit = try container.decodeIfPresent(Bool.self, forKey: .keepProxyAfterQuit) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(followSystemProxy, forKey: .followSystemProxy)
        try container.encodeIfPresent(manualProxy, forKey: .manualProxy)
        try container.encodeIfPresent(activeProxy, forKey: .activeProxy)
        try container.encode(rules, forKey: .rules)
        try container.encode(blockQUIC, forKey: .blockQUIC)
        try container.encode(masterEnabled, forKey: .masterEnabled)
        try container.encode(preferProxyEnabled, forKey: .preferProxyEnabled)
        try container.encode(keepProxyAfterQuit, forKey: .keepProxyAfterQuit)
    }

    /// 当前已启用的规则
    var enabledRules: [ProxyRule] {
        rules.filter(\.enabled)
    }

    /// 是否具备可转发的上游代理
    var hasActiveProxy: Bool {
        activeProxy?.isValid == true
    }

    /// 从 JSON 字符串解码（扩展 startProxy / IPC 共用，非 MainActor）
    static func decode(fromJSON json: String) -> AppConfig? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder.ipc.decode(AppConfig.self, from: data)
    }

    /// 编码为 JSON 字符串
    func encodeJSONString() -> String {
        guard let data = try? JSONEncoder.ipc.encode(self),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}

/// 连接命中日志（扩展侧环形缓冲，经 IPC 拉取）
struct ConnectionLog: Codable, Equatable, Identifiable {
    enum Status: String, Codable, Equatable {
        case proxied
        case bypassed
        case failed
        case blockedQUIC
    }

    var id: UUID
    var timestamp: Date
    var processName: String
    var bundleIdentifier: String?
    var destinationHost: String
    var destinationPort: Int
    var status: Status
    var detail: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        processName: String,
        bundleIdentifier: String? = nil,
        destinationHost: String,
        destinationPort: Int,
        status: Status,
        detail: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.processName = processName
        self.bundleIdentifier = bundleIdentifier
        self.destinationHost = destinationHost
        self.destinationPort = destinationPort
        self.status = status
        self.detail = detail
    }

    var destinationDisplay: String {
        "\(destinationHost):\(destinationPort)"
    }
}
