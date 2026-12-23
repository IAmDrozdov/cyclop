import AppKit
import SwiftUI

/// A long read-only text with a find bar, drawn again only when its content changes; what the search found is marked.
struct MeetingText<Content: Equatable>: NSViewRepresentable {
    let content: Content
    let query: String
    let render: (Content) -> NSAttributedString

    final class Coordinator {
        var content: Content?
        var query = ""
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let text = scroll.documentView as? NSTextView else { return scroll }
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 22, height: 18)
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView, let storage = text.textStorage else { return }
        let seen = context.coordinator
        let isNewText = seen.content != content
        guard isNewText || seen.query != query else { return }
        if isNewText {
            storage.setAttributedString(render(content))
            text.setSelectedRange(NSRange(location: 0, length: 0))
        }
        seen.content = content
        seen.query = query
        let first = Self.mark(query, in: storage)
        if let first {
            text.layoutSubtreeIfNeeded()
            text.scrollRangeToVisible(first)
        } else if isNewText {
            text.scroll(.zero)
        }
    }

    /// Paints every place the search found and returns the first.
    private static func mark(_ query: String, in storage: NSTextStorage) -> NSRange? {
        let whole = NSRange(location: 0, length: storage.length)
        storage.removeAttribute(.backgroundColor, range: whole)
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return nil }
        let string = storage.string as NSString
        var first: NSRange?
        var rest = whole
        while rest.length > 0 {
            let found = string.range(of: wanted, options: .caseInsensitive, range: rest)
            guard found.location != NSNotFound else { break }
            storage.addAttribute(.backgroundColor, value: NSColor.findHighlightColor.withAlphaComponent(0.55), range: found)
            first = first ?? found
            rest = NSRange(location: found.upperBound, length: whole.length - found.upperBound)
        }
        return first
    }
}
