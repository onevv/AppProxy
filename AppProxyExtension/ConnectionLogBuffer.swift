import Foundation

/// 线程安全的连接日志环形缓冲（容量固定，覆写最旧记录）
final class ConnectionLogBuffer {
    private let capacity: Int
    private let lock = NSLock()
    private var storage: [ConnectionLog] = []

    init(capacity: Int = Constants.connectionLogCapacity) {
        self.capacity = max(1, capacity)
    }

    func append(_ log: ConnectionLog) {
        lock.lock()
        defer { lock.unlock() }
        if storage.count >= capacity {
            storage.removeFirst(storage.count - capacity + 1)
        }
        storage.append(log)
    }

    func snapshot() -> [ConnectionLog] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func clear() {
        lock.lock()
        storage.removeAll(keepingCapacity: true)
        lock.unlock()
    }
}
