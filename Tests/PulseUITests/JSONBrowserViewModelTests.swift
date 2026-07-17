import XCTest
import Pulse
@testable import PulseUI

final class JSONBrowserViewModelTests: XCTestCase {
    func testInitiallyShowsRootAndItsDirectChildren() {
        let viewModel = makeViewModel(json: [
            "name": "Pulse",
            "metadata": ["version": 1]
        ])

        XCTAssertEqual(viewModel.rows.count, 3)
        XCTAssertTrue(viewModel.rows[0].isExpanded)
        XCTAssertEqual(viewModel.rows[1].name, "metadata")
        XCTAssertFalse(viewModel.rows[1].isExpanded)
        XCTAssertEqual(viewModel.rows[2].name, "name")
    }

    func testExpandsAndCollapsesNestedBranch() {
        let viewModel = makeViewModel(json: ["metadata": ["version": 1]])
        let metadataPath = JSONBrowserViewModel.Path(components: [.key("metadata")])

        viewModel.toggle(metadataPath)
        XCTAssertEqual(viewModel.rows.map(\.name), [nil, "metadata", "version"])

        viewModel.toggle(metadataPath)
        XCTAssertEqual(viewModel.rows.map(\.name), [nil, "metadata"])
    }

    func testCollapseAllCollapsesRoot() {
        let viewModel = makeViewModel(json: ["metadata": ["version": 1]])
        viewModel.toggle(.init(components: [.key("metadata")]))

        viewModel.collapseAll()

        XCTAssertEqual(viewModel.rows.map(\.name), [nil])
        XCTAssertFalse(viewModel.rows[0].isExpanded)
    }

    func testExpandsAncestorsToRevealDecodingError() {
        let context = NetworkLogger.DecodingError.Context(
            codingPath: [.string("items"), .int(0), .string("name")],
            debugDescription: "Expected a string"
        )
        let error = NetworkLogger.DecodingError.typeMismatch(type: "String", context: context)
        let viewModel = makeViewModel(
            json: ["items": [["name": 42]]],
            error: error
        )

        XCTAssertEqual(viewModel.rows.map(\.name), [nil, "items", "[0]", "name"])
        XCTAssertEqual(viewModel.rows.last?.decodingDiagnostic?.path, "$.items[0].name")
    }

    func testLargeArraysUseExpandableGroups() {
        let viewModel = makeViewModel(json: Array(0..<1000))

        XCTAssertEqual(viewModel.rows.count, 5)

        viewModel.toggle(.init(components: [.group(0)]))

        XCTAssertEqual(viewModel.rows.count, 255)
        XCTAssertEqual(viewModel.rows[2].name, "[0]")
        XCTAssertEqual(viewModel.rows[251].name, "[249]")
    }

    func testObjectRowsIncludeTruncatedIdentifierPreview() {
        let viewModel = makeViewModel(json: [
            "items": [[
                "id": "1234567890abcdefghijklmnopqrstuvwxyz",
                "name": "Pulse"
            ]]
        ])

        viewModel.toggle(.init(components: [.key("items")]))

        XCTAssertEqual(viewModel.rows[2].identifierPreview, "1234567890abc...opqrstuvwxyz")
    }

    func testObjectRowsIncludeNumericIdentifierPreview() {
        let viewModel = makeViewModel(json: ["item": ["id": 42]])

        XCTAssertEqual(viewModel.rows[1].identifierPreview, "42")
    }

    func testPrefersRawForPayloadsUpTo64KiB() {
        XCTAssertTrue(makeViewModel(json: [:], byteCount: 64 * 1024).prefersRaw)
        XCTAssertFalse(makeViewModel(json: [:], byteCount: 64 * 1024 + 1).prefersRaw)
    }

    func testTypeMismatchDiagnosticExplainsExpectedAndReceivedValues() {
        let context = NetworkLogger.DecodingError.Context(
            codingPath: [.string("items"), .int(0), .string("name")],
            debugDescription: "Expected to decode String but found number instead"
        )
        let diagnostic = JSONDecodingDiagnostic(
            error: .typeMismatch(type: "String", context: context),
            json: ["items": [["name": 42, "token": "secret"]]]
        )

        XCTAssertEqual(diagnostic.title, "Wrong value type")
        XCTAssertEqual(diagnostic.path, "$.items[0].name")
        XCTAssertEqual(diagnostic.expected, "String")
        XCTAssertEqual(diagnostic.received, "Number: 42")
        XCTAssertTrue(diagnostic.debuggingPrompt.contains("\"name\":42"))
        XCTAssertFalse(diagnostic.debuggingPrompt.contains("secret"))
        XCTAssertTrue(diagnostic.debuggingPrompt.contains("## Relevant Swift Model"))
        XCTAssertTrue(diagnostic.debuggingPrompt.contains("let `name`: String"))
        XCTAssertTrue(diagnostic.debuggingPrompt.contains("## JSON Response"))
        XCTAssertTrue(diagnostic.debuggingPrompt.contains("## Decoding Error"))
    }

    func testPromptIncludesCompleteRedactedJSONOnlyWhenUnder8KiB() {
        let context = NetworkLogger.DecodingError.Context(
            codingPath: [.string("name")],
            debugDescription: "Expected a string"
        )
        let error = NetworkLogger.DecodingError.typeMismatch(type: "String", context: context)
        let json = ["name": 42, "sibling": "included", "accessToken": "secret"] as [String: Any]

        let small = JSONDecodingDiagnostic(error: error, json: json, byteCount: 8 * 1024 - 1)
        let large = JSONDecodingDiagnostic(error: error, json: json, byteCount: 8 * 1024)

        XCTAssertTrue(small.receivedFragmentIsComplete)
        XCTAssertTrue(small.debuggingPrompt.contains("Complete response"))
        XCTAssertTrue(small.debuggingPrompt.contains("\"sibling\":\"included\""))
        XCTAssertTrue(small.debuggingPrompt.contains("\"accessToken\":\"<redacted>\""))
        XCTAssertFalse(small.debuggingPrompt.contains("secret"))
        XCTAssertFalse(large.receivedFragmentIsComplete)
        XCTAssertTrue(large.debuggingPrompt.contains("Focused fragment"))
        XCTAssertFalse(large.debuggingPrompt.contains("sibling"))
    }

    func testPromptRedactsSensitiveFailingValueAndEnforcesSizeLimit() {
        let context = NetworkLogger.DecodingError.Context(
            codingPath: [.string("access_token")],
            debugDescription: String(repeating: "x", count: 20_000)
        )
        let diagnostic = JSONDecodingDiagnostic(
            error: .typeMismatch(type: "Int", context: context),
            json: ["access_token": "top-secret-value"]
        )

        XCTAssertTrue(diagnostic.debuggingPrompt.contains("<redacted>"))
        XCTAssertFalse(diagnostic.debuggingPrompt.contains("top-secret-value"))
        XCTAssertLessThanOrEqual(diagnostic.debuggingPrompt.unicodeScalars.count, 16_003)
    }

    func testPromptRedactsCamelCaseSensitiveAncestorAndTechnicalDetails() {
        let context = NetworkLogger.DecodingError.Context(
            codingPath: [.string("accessToken"), .int(0)],
            debugDescription: "Rejected top-secret-value"
        )
        let diagnostic = JSONDecodingDiagnostic(
            error: .typeMismatch(type: "Int", context: context),
            json: ["accessToken": ["top-secret-value"]]
        )

        XCTAssertTrue(diagnostic.debuggingPrompt.contains("<redacted>"))
        XCTAssertTrue(diagnostic.debuggingPrompt.contains("Decoder details hidden"))
        XCTAssertFalse(diagnostic.debuggingPrompt.contains("top-secret-value"))
    }

    func testPromptRedactsCommonCredentialNames() {
        for key in ["sessionId", "private_key", "credential", "jwt", "auth"] {
            let context = NetworkLogger.DecodingError.Context(
                codingPath: [.string(key)],
                debugDescription: "Rejected credential-value"
            )
            let diagnostic = JSONDecodingDiagnostic(
                error: .typeMismatch(type: "Int", context: context),
                json: [key: "credential-value"]
            )

            XCTAssertTrue(diagnostic.debuggingPrompt.contains("<redacted>"), key)
            XCTAssertFalse(diagnostic.debuggingPrompt.contains("credential-value"), key)
        }
    }

    func testMissingKeyAppearsAsDiagnosticRow() {
        let context = NetworkLogger.DecodingError.Context(
            codingPath: [.string("items"), .int(0)],
            debugDescription: "No value associated with key name"
        )
        let error = NetworkLogger.DecodingError.keyNotFound(codingKey: .string("name"), context: context)
        let viewModel = makeViewModel(json: ["items": [["id": 1]]], error: error)

        XCTAssertEqual(viewModel.rows.map(\.name), [nil, "items", "[0]", "name", "id"])
        XCTAssertEqual(viewModel.rows[3].decodingDiagnostic?.title, "Missing key \"name\"")
        XCTAssertEqual(viewModel.rows[3].decodingDiagnostic?.path, "$.items[0].name")
    }

    private func makeViewModel(
        json: Any,
        byteCount: Int = 0,
        error: NetworkLogger.DecodingError? = nil
    ) -> JSONBrowserViewModel {
        JSONBrowserViewModel(json: json, byteCount: byteCount, error: error) {
            RichTextViewModel(string: NSAttributedString(), contentType: nil)
        }
    }
}
