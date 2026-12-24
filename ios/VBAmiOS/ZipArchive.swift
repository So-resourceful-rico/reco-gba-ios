import Foundation

/// Minimal ZIP reader/writer using the "stored" (uncompressed) method.
///
/// Save archives contain a 16 MB ROM plus a handful of snapshots, all of
/// which are already compressed or incompressible. Avoiding an external
/// dependency keeps the iOS build self-contained, and stored entries make the
/// format readable by any stock unzip tool if the user wants to inspect it.
enum ZipArchive {
    enum ZipError: Error {
        case malformed
        case unsupportedCompression(UInt16)
        case crcMismatch
    }

    struct Entry {
        let name: String
        let data: Data
    }

    // MARK: - Writer

    /// Packs entries into a stored-method ZIP. Names are used verbatim; the
    /// caller is responsible for keeping them flat file names.
    static func archive(entries: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()

        for entry in entries {
            let nameBytes = Array(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let offset = UInt32(out.count)

            // Local file header (30 bytes + name).
            appendU32(0x04034b50, to: &out)
            appendU16(20, to: &out)            // version needed
            appendU16(0, to: &out)             // flags
            appendU16(0, to: &out)             // method: stored
            appendU16(0, to: &out)             // time
            appendU16(0, to: &out)             // date
            appendU32(crc, to: &out)
            appendU32(size, to: &out)          // compressed size
            appendU32(size, to: &out)          // uncompressed size
            appendU16(UInt16(nameBytes.count), to: &out)
            appendU16(0, to: &out)             // extra length
            out.append(contentsOf: nameBytes)
            out.append(entry.data)

            // Central directory header (46 bytes + name).
            appendU32(0x02014b50, to: &central)
            appendU16(20, to: &central)        // version made by
            appendU16(20, to: &central)        // version needed
            appendU16(0, to: &central)         // flags
            appendU16(0, to: &central)         // method
            appendU16(0, to: &central)         // time
            appendU16(0, to: &central)         // date
            appendU32(crc, to: &central)
            appendU32(size, to: &central)
            appendU32(size, to: &central)
            appendU16(UInt16(nameBytes.count), to: &central)
            appendU16(0, to: &central)         // extra
            appendU16(0, to: &central)         // comment
            appendU16(0, to: &central)         // disk start
            appendU16(0, to: &central)         // internal attrs
            appendU32(0, to: &central)         // external attrs
            appendU32(offset, to: &central)
            central.append(contentsOf: nameBytes)
        }

        let centralOffset = UInt32(out.count)
        out.append(central)

        // End of central directory (22 bytes).
        appendU32(0x06054b50, to: &out)
        appendU16(0, to: &out)                 // this disk
        appendU16(0, to: &out)                 // central dir disk
        appendU16(UInt16(entries.count), to: &out)
        appendU16(UInt16(entries.count), to: &out)
        appendU32(UInt32(central.count), to: &out)
        appendU32(centralOffset, to: &out)
        appendU16(0, to: &out)                 // comment length
        return out
    }

    // MARK: - Reader

    /// Extracts stored-method entries. Rejects paths with separators so an
    /// imported archive can never write outside the Documents directory.
    static func extract(_ data: Data, maxEntryBytes: Int = 256 * 1024 * 1024) throws -> [Entry] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw ZipError.malformed }

        // Find the end-of-central-directory record (last 22 bytes at most,
        // allowing for a trailing comment).
        var eocd: Int?
        if bytes.count >= 22 {
            var i = bytes.count - 22
            let lowerBound = max(0, bytes.count - 65557)
            while i >= lowerBound {
                if u32(bytes, i) == 0x06054b50 { eocd = i; break }
                i -= 1
            }
        }
        guard let eocdStart = eocd else { throw ZipError.malformed }

        let totalEntries = Int(u16(bytes, eocdStart + 10))
        let centralSize = Int(u32(bytes, eocdStart + 12))
        let centralOffset = Int(u32(bytes, eocdStart + 16))
        guard centralOffset >= 0, centralSize >= 0,
              centralOffset + centralSize <= bytes.count else {
            throw ZipError.malformed
        }

        var entries: [Entry] = []
        var pos = centralOffset
        for _ in 0..<totalEntries {
            guard pos + 46 <= bytes.count, u32(bytes, pos) == 0x02014b50 else {
                throw ZipError.malformed
            }
            let method = u16(bytes, pos + 10)
            guard method == 0 else { throw ZipError.unsupportedCompression(method) }
            let crc = u32(bytes, pos + 16)
            let compSize = Int(u32(bytes, pos + 20))
            let nameLen = Int(u16(bytes, pos + 28))
            let extraLen = Int(u16(bytes, pos + 30))
            let commentLen = Int(u16(bytes, pos + 32))
            let localOffset = Int(u32(bytes, pos + 42))
            guard nameLen > 0, pos + 46 + nameLen + extraLen + commentLen <= bytes.count else {
                throw ZipError.malformed
            }
            let name = String(decoding: bytes[pos + 46 ..< pos + 46 + nameLen], as: UTF8.self)
            guard !name.contains("/") && !name.contains("\\"),
                  name != "." && name != ".." else {
                throw ZipError.malformed
            }

            guard localOffset + 30 <= bytes.count, u32(bytes, localOffset) == 0x04034b50 else {
                throw ZipError.malformed
            }
            let localNameLen = Int(u16(bytes, localOffset + 26))
            let localExtraLen = Int(u16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + localNameLen + localExtraLen
            guard dataStart >= 0, compSize >= 0,
                  compSize <= maxEntryBytes,
                  dataStart + compSize <= bytes.count else {
                throw ZipError.malformed
            }
            let payload = Data(bytes[dataStart ..< dataStart + compSize])
            guard crc32(payload) == crc else { throw ZipError.crcMismatch }
            entries.append(Entry(name: name, data: payload))

            pos += 46 + nameLen + extraLen + commentLen
        }
        return entries
    }

    // MARK: - Helpers

    private static func appendU16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
    }

    private static func appendU32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 24) & 0xff))
    }

    private static func u16(_ bytes: [UInt8], _ index: Int) -> UInt16 {
        UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
    }

    private static func u32(_ bytes: [UInt8], _ index: Int) -> UInt32 {
        UInt32(bytes[index]) | (UInt32(bytes[index + 1]) << 8) |
        (UInt32(bytes[index + 2]) << 16) | (UInt32(bytes[index + 3]) << 24)
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1
            }
        }
        return ~crc
    }
}
