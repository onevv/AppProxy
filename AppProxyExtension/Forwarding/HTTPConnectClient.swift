import Foundation
import Network
import OSLog

/// HTTP CONNECT 隧道握手
enum HTTPConnectClient {
    private static let logger = Logger(subsystem: Constants.subsystem, category: "HTTPConnectClient")

    enum HTTPConnectError: Error, LocalizedError {
        case badStatus(Int)
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .badStatus(let code):
                return "HTTP CONNECT 失败，状态码=\(code)"
            case .invalidResponse:
                return "HTTP CONNECT 响应无效"
            }
        }
    }

    /// 完成 HTTP CONNECT 握手，返回响应头之后粘包的残余字节（通常为空）
    static func handshake(
        connection: NWConnection,
        host: String,
        port: UInt16
    ) async throws -> Data {
        // IPv6 字面量按 RFC 3986 需用方括号包裹
        let authority = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]:\(port)" : "\(host):\(port)"
        let request = "CONNECT \(authority) HTTP/1.1\r\nHost: \(authority)\r\nProxy-Connection: Keep-Alive\r\n\r\n"
        guard let requestData = request.data(using: .utf8) else {
            throw HTTPConnectError.invalidResponse
        }

        try await send(connection, requestData)

        var buffer = Data()
        let headerTerminator = Data([0x0D, 0x0A, 0x0D, 0x0A])
        var headerEnd: Range<Data.Index>?
        while true {
            if let range = buffer.range(of: headerTerminator) {
                headerEnd = range
                break
            }
            if buffer.count > 64 * 1024 {
                throw HTTPConnectError.invalidResponse
            }
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { content, _, _, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    if let content, !content.isEmpty {
                        continuation.resume(returning: content)
                        return
                    }
                    continuation.resume(throwing: HTTPConnectError.invalidResponse)
                }
            }
            buffer.append(chunk)
        }

        guard let headerEnd,
              let headerText = String(data: buffer[..<headerEnd.lowerBound], encoding: .utf8) else {
            throw HTTPConnectError.invalidResponse
        }
        let firstLine = headerText.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2, let code = Int(parts[1]) else {
            throw HTTPConnectError.invalidResponse
        }
        guard (200...299).contains(code) else {
            logger.error("HTTP CONNECT 失败: \(firstLine, privacy: .public)")
            throw HTTPConnectError.badStatus(code)
        }

        logger.debug("HTTP CONNECT 隧道已建立 -> \(host, privacy: .public):\(port)")
        return Data(buffer[headerEnd.upperBound...])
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
}
