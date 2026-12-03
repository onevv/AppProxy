import Foundation

/// 主应用 <-> 扩展 IPC 信封（经 NETunnelProviderSession.sendProviderMessage 传输）
struct IPCMessage: Codable, Equatable {
    enum Action: String, Codable {
        /// 主应用 -> 扩展：热更新完整配置
        case updateConfig
        /// 主应用 -> 扩展：拉取环形日志
        case fetchLogs
        /// 主应用 -> 扩展：清空日志
        case clearLogs
        /// 扩展 -> 主应用：成功确认
        case ok
        /// 扩展 -> 主应用：返回日志列表
        case logs
        /// 扩展 -> 主应用：错误
        case error
    }

    var action: Action
    var config: AppConfig?
    var logs: [ConnectionLog]?
    var message: String?

    static func updateConfig(_ config: AppConfig) -> IPCMessage {
        IPCMessage(action: .updateConfig, config: config, logs: nil, message: nil)
    }

    static func fetchLogs() -> IPCMessage {
        IPCMessage(action: .fetchLogs, config: nil, logs: nil, message: nil)
    }

    static func clearLogs() -> IPCMessage {
        IPCMessage(action: .clearLogs, config: nil, logs: nil, message: nil)
    }

    static func ok(_ message: String? = nil) -> IPCMessage {
        IPCMessage(action: .ok, config: nil, logs: nil, message: message)
    }

    static func logs(_ logs: [ConnectionLog]) -> IPCMessage {
        IPCMessage(action: .logs, config: nil, logs: logs, message: nil)
    }

    static func error(_ message: String) -> IPCMessage {
        IPCMessage(action: .error, config: nil, logs: nil, message: message)
    }

    func encode() throws -> Data {
        try JSONEncoder.ipc.encode(self)
    }

    static func decode(from data: Data) throws -> IPCMessage {
        try JSONDecoder.ipc.decode(IPCMessage.self, from: data)
    }
}

extension JSONEncoder {
    /// IPC / 配置共用编码器（ISO8601 时间）
    static let ipc: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

extension JSONDecoder {
    /// IPC / 配置共用解码器（ISO8601 时间）
    static let ipc: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
