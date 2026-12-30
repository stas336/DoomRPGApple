import Foundation
import zlib

enum DataError: LocalizedError {
    case invalid(String)
    case missing(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let file): return "Invalid or unsupported data in \(file)."
        case .missing(let file): return "The archive is missing \(file)."
        }
    }
}

func rgb(_ red: Int, _ green: Int, _ blue: Int) -> UInt32 { UInt32(red << 16 | green << 8 | blue) }

struct Reader {
    let bytes: [UInt8]
    let name: String
    var position = 0

    init(_ bytes: [UInt8], _ name: String) {
        self.bytes = bytes
        self.name = name
    }

    @discardableResult
    mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, position >= 0, count <= bytes.count - position else {
            throw DataError.invalid(name)
        }
        let start = position
        position += count
        return bytes[start..<position]
    }

    mutating func number(_ width: Int) throws -> Int {
        let data = try take(width)
        return data.reversed().reduce(0) { ($0 << 8) | Int($1) }
    }

    mutating func byte() throws -> Int { try number(1) }
    mutating func short() throws -> Int { try number(2) }
    mutating func int() throws -> Int { try number(4) }

    mutating func color() throws -> UInt32 { try rgb(byte(), byte(), byte()) }

    /// Reads a list that starts with its length.
    mutating func list<T>(_ read: (inout Reader) throws -> T) throws -> [T] {
        try (0..<short()).map { _ in try read(&self) }
    }

    mutating func string(_ count: Int) throws -> String {
        String(decoding: try take(count).prefix { $0 != 0 }, as: UTF8.self)
    }
}

struct Archive {
    private struct Entry {
        let offset: Int
        let method: Int
        let size: Int
        let compressedSize: Int
        let checksum: Int
    }

    private let bytes: [UInt8]
    private var entries: [String: Entry] = [:]

    init(_ data: Data) throws {
        let name = "DoomRPG.zip"
        bytes = Array(data)
        var reader = Reader(bytes, name)
        guard bytes.count >= 22 else { throw DataError.invalid(name) }
        let tail = max(0, bytes.count - 65557)
        guard let end = (tail...bytes.count - 22).last(where: {
            bytes[$0...].starts(with: [80, 75, 5, 6]) &&
            Int(bytes[$0 + 20]) + Int(bytes[$0 + 21]) * 256 == bytes.count - $0 - 22
        }) else { throw DataError.invalid(name) }

        reader.position = end + 10
        let count = try reader.short()
        let directorySize = try reader.int()
        reader.position = try reader.int()
        guard reader.position + directorySize <= end else { throw DataError.invalid(name) }
        for _ in 0..<count {
            guard try reader.int() == 0x02014b50 else { throw DataError.invalid(name) }
            try reader.take(6)
            let method = try reader.short()
            try reader.take(4)
            let checksum = try reader.int()
            let compressed = try reader.int()
            let size = try reader.int()
            let length = try reader.short()
            let extra = try reader.short()
            let comment = try reader.short()
            try reader.take(8)
            let offset = try reader.int()
            let path = try reader.string(length)
            try reader.take(extra + comment)
            guard !path.hasSuffix("/"), let file = path.split(separator: "/").last else { continue }
            let key = file.lowercased()
            guard entries[key] == nil else { throw DataError.invalid(path) }
            entries[key] = Entry(offset: offset, method: method, size: size,
                                 compressedSize: compressed, checksum: checksum)
        }
    }

    func read(_ name: String) throws -> [UInt8] {
        guard let entry = entries[name.lowercased()] else { throw DataError.missing(name) }
        var reader = Reader(bytes, name)
        reader.position = entry.offset
        guard try reader.int() == 0x04034b50, entry.size <= 32 * 1024 * 1024 else {
            throw DataError.invalid(name)
        }
        try reader.take(2)
        guard try reader.short() & 1 == 0 else { throw DataError.invalid(name) }
        try reader.take(18)
        let length = try reader.short()
        let extra = try reader.short()
        try reader.take(length + extra)
        let compressed = try reader.take(entry.compressedSize)
        var result: [UInt8]
        switch entry.method {
        case 0:
            result = Array(compressed)
        case 8:
            var stream = z_stream()
            guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw DataError.invalid(name)
            }
            defer { inflateEnd(&stream) }
            result = Array(repeating: 0, count: max(1, entry.size))
            let status = compressed.withUnsafeBufferPointer { input in
                result.withUnsafeMutableBufferPointer { output in
                    stream.next_in = UnsafeMutablePointer(mutating: input.baseAddress)
                    stream.avail_in = UInt32(input.count)
                    stream.next_out = output.baseAddress
                    stream.avail_out = UInt32(output.count)
                    return inflate(&stream, Z_FINISH)
                }
            }
            guard status == Z_STREAM_END, Int(stream.total_out) == entry.size else {
                throw DataError.invalid(name)
            }
            if entry.size == 0 { result.removeAll() }
        default: throw DataError.invalid(name)
        }
        guard result.count == entry.size, Int(crc32(0, result, UInt32(result.count))) == entry.checksum else {
            throw DataError.invalid(name)
        }
        return result
    }
}
