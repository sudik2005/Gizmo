import AppKit
import Observation

/// One thing that was copied, with enough of the original to paste it back with its formatting.
struct ClipboardItem: Identifiable, Sendable {
    enum Kind: Sendable { case text, files, image }

    let id = UUID()
    let kind: Kind
    /// Single line shown in the list.
    let title: String
    /// Small picture of a copied image. Follows a moment after the item itself.
    var thumbnail: CGImage?
    /// The copied data by type. Copying several files makes one entry per file.
    let contents: [[NSPasteboard.PasteboardType: Data]]

    var size: Int { contents.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } }
}

/// Remembers what was copied, newest first. It lives in memory only: nothing is written to disk,
/// and it is gone when the app quits.
@MainActor
@Observable
final class ClipboardHistory {
    static let itemLimit = 30
    static let sizeLimit = 64 * 1024 * 1024

    private(set) var items: [ClipboardItem] = []
    /// macOS only lets apps read the clipboard in the background if the person allows it.
    private(set) var isAllowed = false
    /// Item that was just put back on the clipboard, for a short "Copied" message.
    private(set) var justCopied: ClipboardItem.ID?

    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private var lastChange = -1
    @ObservationIgnored private var loop: Task<Void, Never>?

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    /// macOS doesn't announce clipboard changes, so look at its change counter twice a second.
    func start() {
        guard loop == nil else { return }
        refreshAccess()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .milliseconds(500), tolerance: .milliseconds(200))
            }
        }
    }

    private func refreshAccess() {
        if #available(macOS 15.4, *) {
            isAllowed = pasteboard.accessBehavior == .alwaysAllow
        } else {
            isAllowed = true // older versions don't restrict the clipboard
        }
    }

    /// Picks up whatever was copied since the last call.
    func check() {
        let change = pasteboard.changeCount
        guard change != lastChange else { return }
        // Reading without permission would make macOS show a question for every copy.
        refreshAccess()
        guard isAllowed else { return }
        lastChange = change
        guard !Self.isSecret(pasteboard), let item = Self.read(pasteboard) else { return }
        add(item)
        if item.kind == .image, let data = item.contents.first?.values.first { makeThumbnail(from: data, for: item.id) }
    }

    /// Puts an item back on the clipboard, ready to paste.
    func copy(_ item: ClipboardItem) {
        pasteboard.clearContents()
        pasteboard.writeObjects(item.contents.map { content in
            let entry = NSPasteboardItem()
            for (type, data) in content { entry.setData(data, forType: type) }
            return entry
        })
        lastChange = pasteboard.changeCount
        add(item)

        justCopied = item.id
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if justCopied == item.id { justCopied = nil }
        }
    }

    func remove(_ item: ClipboardItem) {
        items.removeAll { $0.id == item.id }
    }

    func clear() {
        items.removeAll()
    }

    private func add(_ item: ClipboardItem) {
        guard item.size <= Self.sizeLimit else { return }
        // Copying the same thing again moves it to the top instead of listing it twice.
        items.removeAll { $0.id == item.id || $0.contents == item.contents }
        items.insert(item, at: 0)
        while items.count > Self.itemLimit || items.reduce(0, { $0 + $1.size }) > Self.sizeLimit {
            items.removeLast()
        }
    }

    /// Reading a big picture takes a while, so that happens in the background.
    private func makeThumbnail(from data: Data, for id: ClipboardItem.ID) {
        Task {
            let thumbnail = await Task.detached(priority: .utility) { ImageReader.thumbnail(data, pixels: 64) }.value
            if let index = items.firstIndex(where: { $0.id == id }) { items[index].thumbnail = thumbnail }
        }
    }

    // MARK: Permission

    /// The app only shows up in System Settings after its first request, so make one, then open the page.
    func askForAccess() {
        guard #available(macOS 15.4, *) else { return }
        let isFirstTime = pasteboard.accessBehavior == .default
        Task {
            if isFirstTime {
                // Waits for the answer, so keep it off the main thread.
                await Task.detached { _ = NSPasteboard.general.string(forType: .string) }.value
            }
            refreshAccess()
            if !isAllowed {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")!)
            }
        }
    }

    // MARK: Reading

    /// Password managers mark what they copy with these, following nspasteboard.org.
    private static let secretTypes: Set<NSPasteboard.PasteboardType> = [
        .init("org.nspasteboard.ConcealedType"),
        .init("org.nspasteboard.TransientType"),
        .init("org.nspasteboard.AutoGeneratedType"),
    ]
    private static let passwordApps: Set<String> = ["com.apple.Passwords", "com.apple.keychainaccess"]

    private static func isSecret(_ pasteboard: NSPasteboard) -> Bool {
        if !secretTypes.isDisjoint(with: pasteboard.types ?? []) { return true }
        return passwordApps.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "")
    }

    private static func read(_ pasteboard: NSPasteboard) -> ClipboardItem? {
        let entries = pasteboard.pasteboardItems ?? []

        let files = entries.compactMap { entry in
            entry.data(forType: .fileURL).flatMap { data in
                URL(dataRepresentation: data, relativeTo: nil).map { (url: $0, data: data) }
            }
        }
        if let first = files.first {
            let name = first.url.lastPathComponent
            return ClipboardItem(kind: .files, title: files.count == 1 ? name : "\(name) and \(files.count - 1) more",
                                 thumbnail: nil, contents: files.map { [.fileURL: $0.data] })
        }

        // Text comes before images because apps like Excel add a picture of the text they copy.
        if let entry = entries.first(where: { $0.string(forType: .string) != nil }),
           let text = entry.string(forType: .string) {
            let title = text.prefix(300).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !title.isEmpty else { return nil }
            return ClipboardItem(kind: .text, title: title, thumbnail: nil, contents: [data(of: entry, [.string, .rtf, .html])])
        }

        for entry in entries {
            for type in [NSPasteboard.PasteboardType.png, .tiff] {
                guard let data = entry.data(forType: type), let size = ImageReader.size(data) else { continue }
                return ClipboardItem(kind: .image, title: "Image \(size.width) × \(size.height)", thumbnail: nil,
                                     contents: [[type: data]])
            }
        }
        return nil
    }

    private static func data(of entry: NSPasteboardItem,
                             _ types: [NSPasteboard.PasteboardType]) -> [NSPasteboard.PasteboardType: Data] {
        types.reduce(into: [:]) { $0[$1] = entry.data(forType: $1) }
    }

    #if DEBUG
    func showSample() {
        isAllowed = true
        items = ["Meeting moved to 3pm, can you tell the others before lunch?", "https://example.com/some/long/link", "npm run build"]
            .map { ClipboardItem(kind: .text, title: $0, thumbnail: nil, contents: [[.string: Data($0.utf8)]]) }
        items.insert(ClipboardItem(kind: .files, title: "Budget 2026.xlsx and 2 more", thumbnail: nil, contents: []), at: 1)
    }
    #endif
}
