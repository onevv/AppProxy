import Foundation
import NetworkExtension

// 启动 NetworkExtension 系统扩展模式，必须在 main.swift 中显式调用
autoreleasepool {
    NEProvider.startSystemExtensionMode()
}

dispatchMain()
