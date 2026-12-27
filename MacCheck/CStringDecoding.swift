import Darwin
import Foundation

nonisolated enum NDJSONLineBuffer {
    static func extractLines(from buffer: inout Data) -> [Data] {
        var lines: [Data] = []
        var start = 0
        var consumed = 0

        buffer.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for index in 0..<bytes.count {
                guard bytes[index] == UInt8(ascii: "\n") else { continue }
                if index > start {
                    var end = index
                    if end > start, bytes[end - 1] == UInt8(ascii: "\r") {
                        end -= 1
                    }
                    if end > start {
                        lines.append(Data(bytes[start..<end]))
                    }
                }
                start = index + 1
                consumed = start
            }
        }

        if consumed > 0 {
            buffer.removeSubrange(0..<consumed)
        }
        return lines
    }
}

nonisolated func utf8String(from buffer: [CChar]) -> String {
    let end = buffer.firstIndex(of: 0) ?? buffer.endIndex
    return String(decoding: buffer[..<end].map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

nonisolated func utf8InterfaceName(_ name: UnsafePointer<CChar>?) -> String {
    guard let name else { return "" }
    var bytes: [UInt8] = []
    var cursor = name
    while cursor.pointee != 0 {
        bytes.append(UInt8(bitPattern: cursor.pointee))
        cursor = cursor.successor()
    }
    return String(decoding: bytes, as: UTF8.self)
}
