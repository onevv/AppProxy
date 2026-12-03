import Foundation

/// 主应用与系统扩展共用的常量定义
enum Constants {
    /// 主应用 Bundle Identifier
    static let appBundleID = "com.zxzx.appproxy"

    /// 系统扩展 Bundle Identifier
    static let extensionBundleID = "com.zxzx.appproxy.extension"

    /// os.Logger / os_log 使用的子系统标识
    static let subsystem = "com.zxzx.appproxy"

    /// 写入 NETunnelProviderProtocol.providerConfiguration 的配置键
    static let providerConfigJSONKey = "configJSON"

    /// 透明代理在系统偏好中展示的本地化描述
    static let proxyLocalizedDescription = "AppProxy"

    /// 连接日志环形缓冲容量
    static let connectionLogCapacity = 200

    /// 进程匹配结果缓存 TTL（秒）
    static let processMatchCacheTTL: TimeInterval = 5

    /// 进程匹配缓存最大条目
    static let processMatchCacheLimit = 256

    /// 父进程链最大追溯层数
    static let maxParentWalkDepth = 8

    /// 连接上游代理的 TCP 建连超时（秒）——快速失败，避免请求长时间挂起
    static let upstreamConnectTimeout: TimeInterval = 2.0

    /// SOCKS5 / HTTP CONNECT 握手超时（秒）
    static let upstreamHandshakeTimeout: TimeInterval = 3.0

    /// 主 App 探测上游可达性的间隔（秒）
    static let upstreamProbeInterval: TimeInterval = 8.0

    /// 防回环：自身 Bundle ID / 进程名关键词
    static let loopbackBundleIDs: Set<String> = [
        appBundleID,
        extensionBundleID
    ]

    static let loopbackProcessKeywords: [String] = [
        "AppProxy",
        "appproxy"
    ]
}
