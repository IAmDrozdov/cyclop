import AppKit
import SwiftUI

/// The field on top, the same keystrokes in the other layout below it.
/// Nothing is kept: the text is view state and goes with the pane.
struct KeyboardLayoutPane: View {
    /// Whether the panel holds the keyboard; the field follows it, as in Translate.
    @Binding var wantsKeyboard: Bool

    @FocusState private var focused: Bool
    #if CYCLOP_DEMO
    @State private var input = Demo.layoutText
    #else
    @State private var input = ""
    #endif
    @State private var copied = false

    private var output: String { KeyboardLayout.retype(input) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            field
            result
        }
        .padding(.top, 2)
        .onAppear { focused = wantsKeyboard }
        .onChange(of: wantsKeyboard) { _, wants in focused = wants }
    }

    private var field: some View {
        // An editor rather than a vertical TextField, for the reason in `TranslatePane`.
        TextEditor(text: $input)
            .textEditorStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .font(.system(size: 15))
            .foregroundStyle(.white)
            .tint(Theme.secondary)
            .focused($focused)
            .padding(.leading, -5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .onKeyPress(.escape) {
                input = ""
                return .handled
            }
            // Return copies; Shift-Return still breaks the line.
            .onKeyPress(keys: [.return]) { press in
                guard !press.modifiers.contains(.shift) else { return .ignored }
                copy()
                return .handled
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.surface)
            )
    }

    private var result: some View {
        HStack(alignment: .top, spacing: 6) {
            ScrollView(showsIndicators: false) {
                Text(output)
                    .font(.system(size: 15))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            if !output.isEmpty {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(copied ? Color.green : Theme.secondary)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { copy() }
        .help(localized("Copy"))
        .animation(Theme.contentAnimation, value: copied)
    }

    private func copy() {
        guard !output.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(output, forType: .string)
        flash($copied)
    }
}
