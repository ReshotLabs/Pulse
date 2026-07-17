// The MIT License (MIT)
//
// Copyright (c) 2020-2026 Alexander Grebenyuk (github.com/kean).

import SwiftUI

@available(iOS 18, tvOS 18, macOS 15, watchOS 11, visionOS 1, *)
struct JSONBrowserView: View {
    private enum Mode {
        case tree
        case raw
    }

    @ObservedObject var viewModel: JSONBrowserViewModel
    @State private var mode: Mode
    @State private var rawViewModel: RichTextViewModel?
    @State private var selectedDiagnostic: JSONDecodingDiagnostic?
#if os(iOS) || os(visionOS)
    @State private var shareItems: ShareItems?
#endif

    init(viewModel: JSONBrowserViewModel) {
        self.viewModel = viewModel
        self._mode = State(initialValue: viewModel.prefersRaw ? .raw : .tree)
    }

    var body: some View {
        Group {
            switch mode {
            case .tree:
                List {
                    if let diagnostic = viewModel.decodingDiagnostic {
                        JSONDecodingErrorBanner(diagnostic: diagnostic) {
                            selectedDiagnostic = diagnostic
                        }
                    }
                    ForEach(viewModel.rows) { row in
                        JSONBrowserRow(row: row) {
                            viewModel.toggle(row.id)
                        } showDecodingError: {
                            selectedDiagnostic = row.decodingDiagnostic
                        }
                    }
                }
                .listStyle(.plain)
                .environment(\.defaultMinListRowHeight, 24)
            case .raw:
                if let rawViewModel {
#if os(iOS) || os(visionOS)
                    RichTextView(viewModel: rawViewModel)
                        .textViewBarItemsHidden(true)
#else
                    RichTextView(viewModel: rawViewModel)
#endif
                } else {
                    ProgressView()
                }
            }
        }
        .onChange(of: mode, initial: true) {
            rawViewModel = mode == .raw ? viewModel.makeRawContents() : nil
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Menu {
                    Picker("View", selection: $mode) {
                        Label("Tree", systemImage: "list.bullet.indent").tag(Mode.tree)
                        Label("Raw", systemImage: "doc.plaintext").tag(Mode.raw)
                    }
                    if mode == .tree {
                        Divider()
                        Button("Collapse All", systemImage: "arrow.up.and.down.text.horizontal") {
                            viewModel.collapseAll()
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("JSON view options")
            }
#if os(iOS) || os(visionOS)
            ToolbarItem(placement: .automatic) {
                Menu {
                    if let diagnostic = viewModel.decodingDiagnostic {
                        Button("Copy Debugging Prompt", systemImage: "doc.on.doc") {
                            UXPasteboard.general.string = diagnostic.debuggingPrompt
                        }
                        Divider()
                    }
                    AttributedStringShareMenu(shareItems: $shareItems) {
                        (rawViewModel ?? viewModel.makeRawContents()).textStorage
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share JSON")
            }
#endif
        }
#if os(iOS) || os(visionOS)
        .sheet(item: $shareItems, content: ShareView.init)
#endif
        .sheet(item: $selectedDiagnostic) {
            JSONDecodingDiagnosticView(diagnostic: $0)
        }
    }
}

@available(iOS 18, tvOS 18, macOS 15, watchOS 11, visionOS 1, *)
private struct JSONBrowserRow: View {
    let row: JSONBrowserViewModel.Row
    let toggle: () -> Void
    let showDecodingError: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Group {
                if row.kind.isContainer {
                    Button(action: toggle) {
                        contents
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(row.isExpanded ? "Expanded" : "Collapsed")
                } else {
                    contents
                }
            }
            if row.decodingDiagnostic != nil {
                Button(action: showDecodingError) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.red)
                        .padding(6)
                        .background(Color.red.opacity(0.12), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show decoding error")
            }
        }
        .font(.system(.footnote, design: .monospaced))
        .listRowInsets(.init(top: 1, leading: 10, bottom: 1, trailing: 10))
        .listRowBackground(row.decodingDiagnostic == nil ? Color.clear : Color.secondaryFill.opacity(0.55))
    }

    private var contents: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                .font(.caption2.weight(.semibold))
                .frame(width: 8)
                .opacity(row.kind.isContainer ? 1 : 0)
            value
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.middle)
            metadata
        }
        .padding(.leading, min(CGFloat(row.depth) * 12, 120))
        .contentShape(.rect)
    }

    private var value: Text {
        let name = row.name.map {
            Text("\(row.isArrayElement ? $0 : Self.quoted($0)): ")
                .foregroundStyle(Color(UXColor.label))
        } ?? Text("")
        switch row.kind {
        case .object:
            if let identifier = row.identifierPreview {
                return name + Text("id: ").foregroundStyle(Color(JSONColors.punctuation))
                    + Text(identifier).foregroundStyle(Color(JSONColors.valueString))
            }
            return name + Text("{ }").foregroundStyle(Color(JSONColors.punctuation))
        case .array:
            return name + Text("[ ]").foregroundStyle(Color(JSONColors.punctuation))
        case .string(let string):
            return name + Text(Self.quoted(string)).foregroundStyle(Color(JSONColors.valueString))
        case .number(let number):
            return name + Text(number).foregroundStyle(Color(JSONColors.valueOther))
        case .boolean(let value):
            return name + Text(value ? "true" : "false").foregroundStyle(Color(JSONColors.null))
        case .null:
            return name + Text("null").foregroundStyle(Color(JSONColors.null))
        case .group(let title):
            return Text(title).foregroundStyle(Color(JSONColors.punctuation))
        case .missing:
            return name + Text("<missing>").foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private var metadata: some View {
        switch row.kind {
        case .object(let count):
            countMetadata(count, systemImage: "key", unit: count == 1 ? "key" : "keys")
        case .array(let count):
            countMetadata(count, systemImage: "list.number", unit: count == 1 ? "item" : "items")
        default:
            EmptyView()
        }
    }

    private func countMetadata(_ count: Int, systemImage: String, unit: String) -> some View {
        HStack(spacing: 3) {
            Text("\(count)")
            Image(systemName: systemImage)
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) \(unit)")
    }

    private static func quoted(_ string: String) -> String {
        String(reflecting: string)
    }
}

@available(iOS 18, tvOS 18, macOS 15, watchOS 11, visionOS 1, *)
private struct JSONDecodingErrorBanner: View {
    let diagnostic: JSONDecodingDiagnostic
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .font(.title3)
                    .foregroundStyle(.red)
                    .frame(width: 36, height: 36)
                    .background(Color.red.opacity(0.12), in: .circle)
                VStack(alignment: .leading, spacing: 5) {
                    Text(diagnostic.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(diagnostic.explanation)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(diagnostic.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.secondaryFill.opacity(0.45))
        .accessibilityHint("Shows the decoding error explanation and suggested fix")
    }
}

@available(iOS 18, tvOS 18, macOS 15, watchOS 11, visionOS 1, *)
private struct JSONDecodingDiagnosticView: View {
    let diagnostic: JSONDecodingDiagnostic
    @State private var isPromptCopied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    diagnosticSection("What happened") {
                        Text(diagnostic.explanation)
                    }
                    diagnosticSection("Location") {
                        Text(diagnostic.path)
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                    }
                    if diagnostic.expected != nil || diagnostic.received != nil {
                        VStack(spacing: 10) {
                            if let expected = diagnostic.expected {
                                diagnosticValue(title: "Expected", value: expected, systemImage: "checkmark.circle")
                            }
                            if let received = diagnostic.received {
                                diagnosticValue(title: "Received", value: received, systemImage: "arrow.down.circle")
                            }
                        }
                    }
#if os(iOS) || os(visionOS)
                    Button(action: copyDebuggingPrompt) {
                        Label(
                            isPromptCopied ? "Prompt Copied" : "Copy Debugging Prompt",
                            systemImage: isPromptCopied ? "checkmark" : "doc.on.doc"
                        )
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .sensoryFeedback(.success, trigger: isPromptCopied)
                    Text("Copies the inferred model requirement, JSON context, and decoder error. Responses under 8 KB are included in full; common secret-bearing fields are redacted.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .multilineTextAlignment(.center)
#endif
                    DisclosureGroup("Technical details") {
                        Text(diagnostic.technicalDetails)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(.top, 10)
                    }
                    .font(.subheadline.weight(.semibold))
                }
                .padding(20)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Decode Error")
#if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    ButtonClose()
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.hierarchical)
                .font(.title2)
                .foregroundStyle(.red)
                .frame(width: 48, height: 48)
                .background(Color.red.opacity(0.12), in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(diagnostic.title)
                    .font(.title2.weight(.semibold))
                Text("The response did not match the Swift model.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func diagnosticSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
                .font(.body)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func diagnosticValue(title: String, value: String, systemImage: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.body.monospaced())
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.secondaryFill.opacity(0.55), in: .rect(cornerRadius: 12))
    }

#if os(iOS) || os(visionOS)
    private func copyDebuggingPrompt() {
        UXPasteboard.general.string = diagnostic.debuggingPrompt
        isPromptCopied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            isPromptCopied = false
        }
    }
#endif
}
