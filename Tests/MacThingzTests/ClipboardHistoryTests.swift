import AppKit
import Testing
@testable import MacThingz

/// Uses a private pasteboard, so running the tests never touches the real clipboard.
@MainActor
struct ClipboardHistoryTests {
    let pasteboard: NSPasteboard
    let history: ClipboardHistory

    init() {
        pasteboard = NSPasteboard.withUniqueName()
        history = ClipboardHistory(pasteboard: pasteboard)
    }

    private func copyText(_ text: String, extraType: String? = nil) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if let extraType { item.setString("", forType: .init(extraType)) }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        history.check()
    }

    @Test func listsNewestFirst() {
        copyText("one")
        copyText("two\n   lines")
        #expect(history.items.map(\.title) == ["two lines", "one"])
    }

    @Test func movesARepeatedCopyToTheTop() {
        for text in ["one", "two", "one"] { copyText(text) }
        #expect(history.items.map(\.title) == ["one", "two"])
    }

    @Test func skipsPasswords() {
        copyText("hunter2", extraType: "org.nspasteboard.ConcealedType")
        copyText("123456", extraType: "org.nspasteboard.TransientType")
        #expect(history.items.isEmpty)
    }

    @Test func skipsBlankText() {
        copyText(" \n ")
        #expect(history.items.isEmpty)
    }

    @Test func putsTextBackWithItsFormatting() throws {
        let item = NSPasteboardItem()
        item.setString("bold", forType: .string)
        item.setString("<b>bold</b>", forType: .html)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        history.check()
        copyText("something else")

        history.copy(try #require(history.items.last))
        #expect(pasteboard.string(forType: .string) == "bold")
        #expect(pasteboard.string(forType: .html) == "<b>bold</b>")
        history.check()
        #expect(history.items.map(\.title) == ["bold", "something else"])
    }

    @Test func putsSeveralFilesBack() throws {
        let files = [URL(fileURLWithPath: "/tmp/a file.txt"), URL(fileURLWithPath: "/tmp/b.txt")]
        pasteboard.clearContents()
        pasteboard.writeObjects(files as [NSURL])
        history.check()
        #expect(history.items.first?.title == "a file.txt and 1 more")

        copyText("text")
        history.copy(try #require(history.items.last))
        let restored = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        #expect(restored?.map(\.path) == files.map(\.path))
    }

    @Test func keepsImages() async throws {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20, bitsPerSample: 8,
                                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        history.check()
        let item = try #require(history.items.first)
        #expect(item.title == "Image 40 × 20")
        // The small picture is made in the background.
        for _ in 0..<100 where history.items.first?.thumbnail == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(history.items.first?.thumbnail != nil)
        history.copy(item)
        #expect(pasteboard.data(forType: .png) == png)
    }

    @Test func forgetsTheOldestPastTheLimit() {
        for number in 0..<(ClipboardHistory.itemLimit + 5) { copyText("item \(number)") }
        #expect(history.items.count == ClipboardHistory.itemLimit)
        #expect(history.items.last?.title == "item 5")
    }

    @Test func removesAndClears() throws {
        for text in ["one", "two", "three"] { copyText(text) }
        history.remove(try #require(history.items.first { $0.title == "two" }))
        #expect(history.items.map(\.title) == ["three", "one"])
        history.clear()
        #expect(history.items.isEmpty)
    }
}
