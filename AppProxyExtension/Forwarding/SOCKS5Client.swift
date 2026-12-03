import Foundation
import Network
import OSLog

/// SOCKS5 无认证握手与 CONNECT 隧道建立
enum SOCKS5Client {
    private static let logger = Logger(subsystem: Constants.subsystem, category: "SOCKS5Client")

    enum SOCKSError: Error, LocalizedError {
        case methodNegotiationFailed
        case connectFailed(code: UInt8)
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .methodNegotiationFailed:
                return "SOCKS5 方法协商失败"
            case .connectFailed(let code):
                return "SOCKS5 CONNECT 失败，状态码=\(code)"
            case .invalidResponse:
                return "SOCKS5 响应无效"
            }
        }
    }

    /// 在已连接的 NWConnection 上完成 SOCKS5 握手，目标为 host:port
    static func handshake(
        connection: NWConnection,
        host: String,
        port: UInt16
    ) async throws {
        // 1) 方法协商：VER=5, NMETHODS=1, METHOD=0x00（无认证）
        try await send(connection, Data([0x05, 0x01, 0x00]))
        let methodReply = try await receiveExact(connection, count: 2)
        guard methodReply.count == 2, methodReply[0] == 0x05, methodReply[1] == 0x00 else {
            logger.error("SOCKS5 方法协商失败: \(methodReply as NSData)")
            throw SOCKSError.methodNegotiationFailed
        }

        // 2) CONNECT 请求
        let request = buildConnectRequest(host: host, port: port)
        try await send(connection, request)

        // 3) 响应：VER, REP, RSV, ATYP, BND.ADDR..., BND.PORT
        let head = try await receiveExact(connection, count: 4)
        guard head.count == 4, head[0] == 0x05 else {
            throw SOCKSError.invalidResponse
        }
        guard head[1] == 0x00 else {
            throw SOCKSError.connectFailed(code: head[1])
        }

        let atyp = head[3]
        let addrLen: Int
        switch atyp {
        case 0x01: // IPv4
            addrLen = 4
        case 0x04: // IPv6
            addrLen = 16
        case 0x03: // 域名
            let lenData = try await receiveExact(connection, count: 1)
            guard let len = lenData.first else { throw SOCKSError.invalidResponse }
            addrLen = Int(len)
        default:
            throw SOCKSError.invalidResponse
        }

        // 读完 BND.ADDR + BND.PORT(2)
        _ = try await receiveExact(connection, count: addrLen + 2)
        logger.debug("SOCKS5 隧道已建立 -> \(host, privacy: .public):\(port)")
    }

    /// 构造 CONNECT 请求；优先按字面量判断 IPv4/IPv6，否则按域名 ATYP=0x03 透传
    private static func buildConnectRequest(host: String, port: UInt16) -> Data {
        var data = Data([0x05, 0x01, 0x00]) // VER, CMD=CONNECT, RSV

        if let v4 = IPv4Address(host) {
            data.append(0x01)
            data.append(contentsOf: v4.rawValue)
        } else if let v6 = IPv6Address(host) {
            data.append(0x04)
            data.append(contentsOf: v6.rawValue)
        } else {
            let hostData = Data(host.utf8)
            let len = UInt8(clamping: hostData.count)
            data.append(0x03)
            data.append(len)
            data.append(hostData.prefix(Int(len)))
        }

        var bePort = port.bigEndian
        withUnsafeBytes(of: &bePort) { data.append(contentsOf: $0) }
        return data
    }

    private static func send(_ connection: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            })
        }
    }

    private static func receiveExact(_ connection: NWConnection, count: Int) async throws -> Data {
        var buffer = Data()
        buffer.reserveCapacity(count)
        while buffer.count < count {
            let needed = count - buffer.count
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: needed) { content, _, _, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    if let content, !content.isEmpty {
                        continuation.resume(returning: content)
                        return
                    }
                    continuation.resume(throwing: SOCKSError.invalidResponse)
                }
            }
            buffer.append(chunk)
        }
        return buffer
    }
}
