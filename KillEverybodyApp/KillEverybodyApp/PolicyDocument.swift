import Foundation

/// 정책 가져오기·보내기용 JSON (버전 호환용 필드 포함).
struct PolicyDocument: Encodable, Equatable {
    let formatVersion: Int
    let exemptBundleIDs: [String]
    let menubarStyleBundleIDs: [String]

    static let currentFormatVersion = 1

    enum PolicyError: LocalizedError {
        case unsupportedVersion, tooLarge
        var errorDescription: String? {
            switch self {
            case .unsupportedVersion: return "Unsupported policy version. Expected version 1."
            case .tooLarge: return "Policy files must not exceed 2 MiB."
            }
        }
    }

    static func normalized(_ ids: [String]) -> [String] {
        var seen = Set<String>(minimumCapacity: ids.count)
        return ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static let limit = 2 * 1024 * 1024

    static func read(from url: URL) throws -> PolicyDocument {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while data.count <= limit, let chunk = try file.read(upToCount: limit + 1 - data.count), !chunk.isEmpty {
            data.append(chunk)
        }
        return try decodeDocument(from: data)
    }

    static func encodeDocument(exempt: [String], menubarStyle: [String]) throws -> Data {
        let doc = PolicyDocument(
            formatVersion: currentFormatVersion,
            exemptBundleIDs: normalized(exempt),
            menubarStyleBundleIDs: normalized(menubarStyle)
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let pretty = try enc.encode(doc)
        guard pretty.count > limit else { return pretty }
        // A valid compact import can exceed the read limit after indentation.
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let compact = try enc.encode(doc)
        guard compact.count <= limit else { throw PolicyError.tooLarge }
        return compact
    }

    static func decodeDocument(from data: Data) throws -> PolicyDocument {
        struct Input: Decodable {
            let formatVersion: Int?
            let version: Int?
            let exemptBundleIDs: [String]
            let menubarStyleBundleIDs: [String]
        }
        guard data.count <= limit else { throw PolicyError.tooLarge }
        let input = try JSONDecoder().decode(Input.self, from: data)
        let versions = [input.formatVersion, input.version].compactMap { $0 }
        guard !versions.isEmpty, versions.allSatisfy({ $0 == currentFormatVersion }) else {
            throw PolicyError.unsupportedVersion
        }
        return PolicyDocument(formatVersion: currentFormatVersion,
                              exemptBundleIDs: normalized(input.exemptBundleIDs),
                              menubarStyleBundleIDs: normalized(input.menubarStyleBundleIDs))
    }
}
