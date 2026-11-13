import XCTest
import AppKit
import SwiftUI
@testable import Margin

@MainActor
final class EditorViewTests: XCTestCase {
    func testBoldCommandOnSelection() {
        let store = ProjectStore()
        let pane = TextPane(store: store, path: "x.md", mode: .reader)
        let c = pane.makeCoordinator()
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        tv.delegate = c
        c.textView = tv
        let out = MarkdownRenderer.render("On the bus I took the note.\n")
        c.original = out; c.mapping = out
        tv.textStorage?.setAttributedString(out.text)
        let r = (tv.string as NSString).range(of: "took")
        tv.setSelectedRange(r)
        c.perform(.bold)
        let f = tv.textStorage!.attribute(.font, at: r.location, effectiveRange: nil) as! NSFont
        XCTAssertTrue(NSFontManager.shared.traits(of: f).contains(.boldFontMask), "font: \(f)")
        c.flushPending()
        XCTAssertEqual(store.drafts["x.md"], "On the bus I **took** the note.\n")
    }
}
