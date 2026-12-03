import Darwin
import Foundation
import NetworkExtension

/// 按 Bundle ID / .app 路径前缀 / 父进程链匹配流量，并过滤自身防回环
final class ProcessMatcher {
    struct MatchResult {
        var matched: Bool
        var processName: String
        var bundleIdentifier: String?
        var executablePath: String?
        var ruleName: String?
    }

    private let lock = NSLock()
    private var cache: [pid_t: (result: Bool, ruleName: String?, expiry: Date)] = [:]

    /// 判断 flow 是否应被接管
    func match(flow: NEAppProxyFlow, rules: [ProxyRule]) -> MatchResult {
        let signingID = flow.metaData.sourceAppSigningIdentifier
        let path = resolveExecutablePath(flow: flow)
        let pid = resolvePID(flow: flow)
        let processName: String = {
            if let path {
                return URL(fileURLWithPath: path).lastPathComponent
            }
            return signingID.isEmpty ? "unknown" : signingID
        }()

        // 防回环：自身进程一律放行
        if isLoopback(bundleID: signingID, path: path, processName: processName) {
            return MatchResult(
                matched: false,
                processName: processName,
                bundleIdentifier: signingID,
                executablePath: path,
                ruleName: nil
            )
        }

        let enabledRules = rules.filter(\.enabled)
        guard !enabledRules.isEmpty else {
            return MatchResult(
                matched: false,
                processName: processName,
                bundleIdentifier: signingID,
                executablePath: path,
                ruleName: nil
            )
        }

        // 2) 短时缓存（按 pid）；顺带清理过期项，避免长跑内存膨胀
        if let pid {
            lock.lock()
            pruneExpiredLocked()
            if let cached = cache[pid], cached.expiry > Date() {
                let hit = cached.result
                let ruleName = cached.ruleName
                lock.unlock()
                return MatchResult(
                    matched: hit,
                    processName: processName,
                    bundleIdentifier: signingID,
                    executablePath: path,
                    ruleName: ruleName
                )
            }
            lock.unlock()
        }

        // 3) 直接匹配当前进程
        if let direct = matchRules(bundleID: signingID, path: path, rules: enabledRules) {
            remember(pid: pid, matched: true, ruleName: direct.name)
            return MatchResult(
                matched: true,
                processName: processName,
                bundleIdentifier: signingID,
                executablePath: path,
                ruleName: direct.name
            )
        }

        // 4) 父进程链追溯（最多 N 层）
        if let pid, let ancestor = walkParents(from: pid, rules: enabledRules) {
            remember(pid: pid, matched: true, ruleName: ancestor.name)
            return MatchResult(
                matched: true,
                processName: processName,
                bundleIdentifier: signingID,
                executablePath: path,
                ruleName: ancestor.name
            )
        }

        remember(pid: pid, matched: false, ruleName: nil)
        return MatchResult(
            matched: false,
            processName: processName,
            bundleIdentifier: signingID,
            executablePath: path,
            ruleName: nil
        )
    }

    func clearCache() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }

    // MARK: - Matching helpers

    private func matchRules(bundleID: String?, path: String?, rules: [ProxyRule]) -> ProxyRule? {
        for rule in rules {
            if let bid = rule.bundleIdentifier, !bid.isEmpty,
               let bundleID, bundleID == bid || bundleID.hasPrefix(bid + ".") {
                return rule
            }
            if let appPath = rule.appPath, !appPath.isEmpty,
               let path, Self.path(path, isUnderApp: appPath) {
                return rule
            }
        }
        return nil
    }

    /// 路径是否位于某个 .app 包内（前缀匹配，兼容子进程可执行文件）
    private static func path(_ executable: String, isUnderApp appPath: String) -> Bool {
        let normalizedApp = (appPath as NSString).standardizingPath
        let normalizedExe = (executable as NSString).standardizingPath
        if normalizedExe == normalizedApp { return true }
        let prefix = normalizedApp.hasSuffix("/") ? normalizedApp : normalizedApp + "/"
        return normalizedExe.hasPrefix(prefix)
    }

    private func isLoopback(bundleID: String?, path: String?, processName: String) -> Bool {
        if let bundleID, Constants.loopbackBundleIDs.contains(bundleID) {
            return true
        }
        let haystacks = [processName, path ?? "", bundleID ?? ""].map { $0.lowercased() }
        for keyword in Constants.loopbackProcessKeywords {
            let key = keyword.lowercased()
            if haystacks.contains(where: { $0.contains(key) }) {
                return true
            }
        }
        return false
    }

    private func walkParents(from pid: pid_t, rules: [ProxyRule]) -> ProxyRule? {
        var current = pid
        var seen = Set<pid_t>()

        for _ in 0..<Constants.maxParentWalkDepth {
            guard let parent = parentPID(of: current), parent > 0, parent != current else { break }
            if seen.contains(parent) { break }
            seen.insert(parent)

            let parentPath = executablePath(for: parent)
            let parentName = parentPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
            // 遇到自身父进程时停止追溯，避免误匹配
            if isLoopback(bundleID: nil, path: parentPath, processName: parentName) {
                return nil
            }
            if let hit = matchRules(bundleID: nil, path: parentPath, rules: rules) {
                return hit
            }
            current = parent
        }
        return nil
    }

    // MARK: - PID / path resolution

    private func resolvePID(flow: NEAppProxyFlow) -> pid_t? {
        guard let tokenData = flow.metaData.sourceAppAuditToken, !tokenData.isEmpty else {
            return nil
        }
        return Self.pid(fromAuditTokenData: tokenData)
    }

    private func resolveExecutablePath(flow: NEAppProxyFlow) -> String? {
        if let pid = resolvePID(flow: flow), let path = executablePath(for: pid) {
            return path
        }
        return nil
    }

    private func executablePath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let result = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard result > 0 else { return nil }
        return String(cString: buffer)
    }

    private func parentPID(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let written = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard written == size else { return nil }
        return pid_t(info.pbi_ppid)
    }

    private func remember(pid: pid_t?, matched: Bool, ruleName: String?) {
        guard let pid else { return }
        lock.lock()
        defer { lock.unlock() }
        pruneExpiredLocked()
        if cache.count >= Constants.processMatchCacheLimit {
            // 满了先丢一半最旧的，避免 thrash 式全清导致缓存失效抖动
            let sorted = cache.sorted { $0.value.expiry < $1.value.expiry }
            for entry in sorted.prefix(cache.count / 2) {
                cache.removeValue(forKey: entry.key)
            }
        }
        cache[pid] = (
            result: matched,
            ruleName: ruleName,
            expiry: Date().addingTimeInterval(Constants.processMatchCacheTTL)
        )
    }

    /// 清理过期缓存（调用方需已持有 lock）
    private func pruneExpiredLocked() {
        let now = Date()
        if cache.isEmpty { return }
        cache = cache.filter { $0.value.expiry > now }
    }

    /// 将 sourceAppAuditToken 的 Data 转为 pid。
    /// Darwin 上 pid 位于 audit_token_t.val.5（与 libbsm 的 audit_token_to_pid 一致），
    /// 系统扩展静态链场景下直接取字段，避免额外链接 libbsm。
    private static func pid(fromAuditTokenData data: Data) -> pid_t? {
        let tokenSize = MemoryLayout<audit_token_t>.size
        guard data.count >= tokenSize else { return nil }
        let token = data.withUnsafeBytes { raw -> audit_token_t in
            raw.load(as: audit_token_t.self)
        }
        return pid_t(token.val.5)
    }
}
