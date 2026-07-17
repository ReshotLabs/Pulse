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
        XCTAssertTrue(diagnostic.debuggingPrompt.contains("\"name\" : 42"))
        XCTAssertFalse(diagnostic.debuggingPrompt.contains("secret"))
        XCTAssertTrue(diagnostic.debuggingPrompt.contains("complete Swift model definition was not captured"))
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
        XCTAssertLessThanOrEqual(diagnostic.debuggingPrompt.unicodeScalars.count, 12_003)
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
        error: NetworkLogger.DecodingError? = nil
    ) -> JSONBrowserViewModel {
        JSONBrowserViewModel(json: json, error: error) {
            RichTextViewModel(string: NSAttributedString(), contentType: nil)
        }
    }
}
