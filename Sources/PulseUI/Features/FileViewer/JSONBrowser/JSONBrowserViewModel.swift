// The MIT License (MIT)
//
// Copyright (c) 2020-2026 Alexander Grebenyuk (github.com/kean).

import Combine
import Foundation
import Pulse

final class JSONBrowserViewModel: ObservableObject {
    struct Path: Hashable {
        enum Component: Hashable {
            case key(String)
            case index(Int)
            case group(Int)
            case missing(String)
        }

        var components: [Component] = []

        func appending(_ component: Component) -> Path {
            Path(components: components + [component])
        }
    }

    struct Row: Identifiable {
        enum Kind {
            case object(Int)
            case array(Int)
            case string(String)
            case number(String)
            case boolean(Bool)
            case null
            case group(String)
            case missing

            var isContainer: Bool {
                switch self {
                case .object, .array, .group: true
                default: false
                }
            }
        }

        let id: Path
        let depth: Int
        let name: String?
        let isArrayElement: Bool
        let kind: Kind
        let identifierPreview: String?
        let isExpanded: Bool
        let decodingDiagnostic: JSONDecodingDiagnostic?
    }

    @Published private(set) var rows: [Row] = []
    let decodingDiagnostic: JSONDecodingDiagnostic?
    let prefersRaw: Bool

    private let json: Any
    private let error: NetworkLogger.DecodingError?
    private let makeRawViewModel: () -> RichTextViewModel
    private var expandedPaths: Set<Path> = [.init()]
    private var objectKeys: [Path: [String]] = [:]

    private static let groupSize = 250
    static let rawModeMaximumByteCount = 64 * 1024
    private static let identifierPreviewMaximumLength = 28

    init(
        json: Any,
        byteCount: Int,
        error: NetworkLogger.DecodingError? = nil,
        makeRawViewModel: @escaping () -> RichTextViewModel
    ) {
        self.json = json
        self.error = error
        self.makeRawViewModel = makeRawViewModel
        self.decodingDiagnostic = error.map { JSONDecodingDiagnostic(error: $0, json: json, byteCount: byteCount) }
        self.prefersRaw = byteCount <= Self.rawModeMaximumByteCount
        expandErrorPath()
        updateRows()
    }

    func makeRawContents() -> RichTextViewModel {
        makeRawViewModel()
    }

    func toggle(_ path: Path) {
        if expandedPaths.remove(path) == nil {
            expandedPaths.insert(path)
        }
        updateRows()
    }

    func collapseAll() {
        expandedPaths = []
        updateRows()
    }

    private func expandErrorPath() {
        guard let codingPath = error?.context?.codingPath else { return }
        var path = Path()
        var value = json
        for key in codingPath {
            expandedPaths.insert(path)
            switch key {
            case .string(let key):
                guard let object = value as? [String: Any], let child = object[key] else { return }
                let keys = keys(for: object, path: path)
                if keys.count > Self.groupSize, let index = keys.firstIndex(of: key) {
                    expandedPaths.insert(path.appending(.group(index / Self.groupSize)))
                }
                path = path.appending(.key(key))
                value = child
            case .int(let index):
                guard let array = value as? [Any], array.indices.contains(index) else { return }
                if array.count > Self.groupSize {
                    expandedPaths.insert(path.appending(.group(index / Self.groupSize)))
                }
                path = path.appending(.index(index))
                value = array[index]
            }
        }
        if case .keyNotFound = error {
            expandedPaths.insert(path)
        }
    }

    private func updateRows() {
        var rows: [Row] = []
        appendRows(for: json, path: .init(), name: nil, depth: 0, to: &rows)
        self.rows = rows
    }

    private func appendRows(
        for value: Any,
        path: Path,
        name: String?,
        isArrayElement: Bool = false,
        depth: Int,
        to rows: inout [Row]
    ) {
        let kind = Self.kind(for: value)
        let isExpanded = kind.isContainer && expandedPaths.contains(path)
        let hasDecodingError = path.components == diagnosticPath?.components
        rows.append(Row(
            id: path,
            depth: depth,
            name: name,
            isArrayElement: isArrayElement,
            kind: kind,
            identifierPreview: (value as? [String: Any]).flatMap(Self.identifierPreview),
            isExpanded: isExpanded,
            decodingDiagnostic: hasDecodingError ? decodingDiagnostic : nil
        ))
        guard isExpanded else { return }

        appendMissingKeyRow(parentPath: path, depth: depth + 1, to: &rows)

        if let object = value as? [String: Any] {
            appendObjectRows(object, path: path, depth: depth + 1, to: &rows)
        } else if let array = value as? [Any] {
            appendArrayRows(array, path: path, depth: depth + 1, to: &rows)
        }
    }

    private func appendObjectRows(_ object: [String: Any], path: Path, depth: Int, to rows: inout [Row]) {
        let keys = keys(for: object, path: path)
        if keys.count > Self.groupSize {
            for start in stride(from: 0, to: keys.count, by: Self.groupSize) {
                let end = min(start + Self.groupSize, keys.count)
                if appendGroup(start: start, end: end, path: path, depth: depth, label: "Keys", to: &rows) {
                    for index in start..<end {
                        let key = keys[index]
                        appendRows(
                            for: object[key]!,
                            path: path.appending(.key(key)),
                            name: key,
                            depth: depth + 1,
                            to: &rows
                        )
                    }
                }
            }
        } else {
            for key in keys {
                appendRows(
                    for: object[key]!,
                    path: path.appending(.key(key)),
                    name: key,
                    depth: depth,
                    to: &rows
                )
            }
        }
    }

    private func appendArrayRows(_ array: [Any], path: Path, depth: Int, to rows: inout [Row]) {
        if array.count > Self.groupSize {
            for start in stride(from: 0, to: array.count, by: Self.groupSize) {
                let end = min(start + Self.groupSize, array.count)
                if appendGroup(start: start, end: end, path: path, depth: depth, label: "Items", to: &rows) {
                    for index in start..<end {
                        appendRows(
                            for: array[index],
                            path: path.appending(.index(index)),
                            name: "[\(index)]",
                            isArrayElement: true,
                            depth: depth + 1,
                            to: &rows
                        )
                    }
                }
            }
        } else {
            for (index, value) in array.enumerated() {
                appendRows(
                    for: value,
                    path: path.appending(.index(index)),
                    name: "[\(index)]",
                    isArrayElement: true,
                    depth: depth,
                    to: &rows
                )
            }
        }
    }

    private func appendGroup(
        start: Int,
        end: Int,
        path: Path,
        depth: Int,
        label: String,
        to rows: inout [Row]
    ) -> Bool {
        let groupPath = path.appending(.group(start / Self.groupSize))
        let isExpanded = expandedPaths.contains(groupPath)
        rows.append(Row(
            id: groupPath,
            depth: depth,
            name: nil,
            isArrayElement: false,
            kind: .group("\(label) \(start)-\(end - 1)"),
            identifierPreview: nil,
            isExpanded: isExpanded,
            decodingDiagnostic: nil
        ))
        return isExpanded
    }

    private func appendMissingKeyRow(parentPath: Path, depth: Int, to rows: inout [Row]) {
        guard let diagnostic = decodingDiagnostic,
              let key = diagnostic.missingKey,
              parentPath.components == diagnostic.codingPath.map(Self.component) else {
            return
        }
        let name = key.debugDescription
        rows.append(Row(
            id: parentPath.appending(.missing(name)),
            depth: depth,
            name: name,
            isArrayElement: key.isIndex,
            kind: .missing,
            identifierPreview: nil,
            isExpanded: false,
            decodingDiagnostic: diagnostic
        ))
    }

    private var diagnosticPath: Path? {
        guard let diagnostic = decodingDiagnostic else { return nil }
        var path = Path(components: diagnostic.codingPath.map(Self.component))
        if let key = diagnostic.missingKey {
            path = path.appending(.missing(key.debugDescription))
        }
        return path
    }

    private func keys(for object: [String: Any], path: Path) -> [String] {
        guard object.count > Self.groupSize else {
            return object.keys.sorted()
        }
        if let keys = objectKeys[path] {
            return keys
        }
        let keys = object.keys.sorted()
        objectKeys[path] = keys
        return keys
    }

    private static func kind(for value: Any) -> Row.Kind {
        if let object = value as? [String: Any] {
            return .object(object.count)
        }
        if let array = value as? [Any] {
            return .array(array.count)
        }
        if let string = value as? String {
            return .string(string)
        }
        if value is NSNull {
            return .null
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .boolean(number.boolValue)
            }
            return .number(number.stringValue)
        }
        return .string(String(describing: value))
    }

    private static func identifierPreview(in object: [String: Any]) -> String? {
        let identifier: String
        if let value = object["id"] as? String {
            identifier = value
        } else if let value = object["id"] as? NSNumber,
                  CFGetTypeID(value) != CFBooleanGetTypeID() {
            identifier = value.stringValue
        } else {
            return nil
        }
        guard identifier.count > identifierPreviewMaximumLength else { return identifier }
        let availableLength = identifierPreviewMaximumLength - 3
        let prefixLength = (availableLength + 1) / 2
        let suffixLength = availableLength - prefixLength
        return "\(identifier.prefix(prefixLength))...\(identifier.suffix(suffixLength))"
    }

    private static func component(_ key: NetworkLogger.DecodingError.CodingKey) -> Path.Component {
        switch key {
        case .string(let key): .key(key)
        case .int(let index): .index(index)
        }
    }
}

private extension NetworkLogger.DecodingError.CodingKey {
    var isIndex: Bool {
        if case .int = self { true } else { false }
    }
}
