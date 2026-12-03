import Foundation
import OSLog
import SystemConfiguration

/// 监听 macOS 系统代理（SCDynamicStore），优先 SOCKS5，其次 HTTPS/HTTP
@MainActor
final class SystemProxyMonitor: ObservableObject {
    @Published private(set) var currentProxy: ProxyEndpoint?
    @Published private(set) var statusText: String = L10n.text("proxy.system.missing")

    /// 系统代理变化时回调（已在主线程）
    var onChange: ((ProxyEndpoint?) -> Void)?

    private let logger = Logger(subsystem: Constants.subsystem, category: "SystemProxyMonitor")
    private var store: SCDynamicStore?
    private var runLoopSource: CFRunLoopSource?

    init() {
        currentProxy = Self.readSystemProxy()
        refreshStatusText()
        startListening()
    }

    deinit {
        // 清理需在非隔离上下文；store/source 释放即可停止通知
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    /// 主动刷新一次系统代理
    func refresh() {
        let proxy = Self.readSystemProxy()
        apply(proxy)
    }

    // MARK: - SCDynamicStore

    private func startListening() {
        var context = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        guard let dynStore = SCDynamicStoreCreate(
            nil,
            "com.zxzx.appproxy.SystemProxyMonitor" as CFString,
            { _, _, info in
                guard let info else { return }
                let monitor = Unmanaged<SystemProxyMonitor>.fromOpaque(info).takeUnretainedValue()
                Task { @MainActor in
                    monitor.handleProxyChange()
                }
            },
            &context
        ) else {
            logger.error("创建 SCDynamicStore 失败")
            return
        }

        let keys = ["State:/Network/Global/Proxies" as CFString] as CFArray
        SCDynamicStoreSetNotificationKeys(dynStore, keys, nil)

        guard let source = SCDynamicStoreCreateRunLoopSource(nil, dynStore, 0) else {
            logger.error("创建 SCDynamicStore RunLoopSource 失败")
            return
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        store = dynStore
        runLoopSource = source
        logger.info("已开始监听系统代理变化")
    }

    private func handleProxyChange() {
        let proxy = Self.readSystemProxy()
        logger.info("系统代理变更: \(proxy?.displayString ?? "无", privacy: .public)")
        apply(proxy)
    }

    private func apply(_ proxy: ProxyEndpoint?) {
        let changed = proxy != currentProxy
        currentProxy = proxy
        refreshStatusText()
        if changed {
            onChange?(proxy)
        }
    }

    private func refreshStatusText() {
        if let currentProxy {
            statusText = currentProxy.displayString
        } else {
            statusText = L10n.text("proxy.system.missing")
        }
    }

    /// 读取当前系统代理：SOCKS > HTTPS > HTTP
    nonisolated static func readSystemProxy() -> ProxyEndpoint? {
        guard let proxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] else {
            return nil
        }

        if let socksEnable = proxies[kSCPropNetProxiesSOCKSEnable as String] as? Int, socksEnable == 1,
           let host = proxies[kSCPropNetProxiesSOCKSProxy as String] as? String, !host.isEmpty,
           let port = proxies[kSCPropNetProxiesSOCKSPort as String] as? Int, port > 0 {
            return ProxyEndpoint(host: host, port: port, protocolType: .socks5)
        }

        if let httpsEnable = proxies[kSCPropNetProxiesHTTPSEnable as String] as? Int, httpsEnable == 1,
           let host = proxies[kSCPropNetProxiesHTTPSProxy as String] as? String, !host.isEmpty,
           let port = proxies[kSCPropNetProxiesHTTPSPort as String] as? Int, port > 0 {
            return ProxyEndpoint(host: host, port: port, protocolType: .httpConnect)
        }

        if let httpEnable = proxies[kSCPropNetProxiesHTTPEnable as String] as? Int, httpEnable == 1,
           let host = proxies[kSCPropNetProxiesHTTPProxy as String] as? String, !host.isEmpty,
           let port = proxies[kSCPropNetProxiesHTTPPort as String] as? Int, port > 0 {
            return ProxyEndpoint(host: host, port: port, protocolType: .httpConnect)
        }

        return nil
    }
}
