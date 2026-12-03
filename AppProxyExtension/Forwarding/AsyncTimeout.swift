import Foundation

/// 给握手/收包等异步操作加超时，避免上游无响应时长时间挂起
enum AsyncTimeout {
    enum TimeoutError: Error, LocalizedError {
        case timedOut(TimeInterval)

        var errorDescription: String? {
            switch self {
            case .timedOut(let seconds):
                return String(format: "操作超时（%.0f 秒）", seconds)
            }
        }
    }

    static func withTimeout<T>(
        seconds: TimeInterval,
        operation: @escaping () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw TimeoutError.timedOut(seconds)
            }
            guard let value = try await group.next() else {
                throw TimeoutError.timedOut(seconds)
            }
            group.cancelAll()
            return value
        }
    }
}
