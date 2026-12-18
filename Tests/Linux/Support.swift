#if os(Linux)
import Foundation
import TestCrypto

// 只供 Linux 命令行测试。保留实际文件写入、主队列回调、SQLite 和 SHA-256。
// SwiftUI 订阅与锁屏文件保护效果需在 Apple 平台验证。
protocol ObservableObject {}
@propertyWrapper struct Published<Value> {
    var wrappedValue: Value
}

#if !canImport(CryptoKit)
enum SHA256 {
    static func hash(data: Data) -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: 32)
        data.withUnsafeBytes { bytes in
            test_sha256(bytes.bindMemory(to: UInt8.self).baseAddress, data.count, &digest)
        }
        return digest
    }
}
#endif
#endif
