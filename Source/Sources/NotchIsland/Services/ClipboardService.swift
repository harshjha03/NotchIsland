import AppKit

/// Clipboard history via changeCount polling (0.5s, only while enabled).
/// Captures text and images, Windows Win+V style.
///
/// PRIVACY (load-bearing): items marked ConcealedType or TransientType are
/// skipped — password managers mark secrets with these. History is
/// in-memory only; disabling clears it.
@MainActor
final class ClipboardService: ObservableObject {
    struct Clip: Identifiable {
        enum Content {
            case text(String)
            case image(NSImage)
        }

        let id = UUID()
        let content: Content
        /// Equality key for move-to-top dedupe (text hash / image-data hash).
        let key: Int
    }

    @Published var clips: [Clip] = []

    private static let skippedTypes = [
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
    ]
    // ponytail: images are held full-size in memory; the 15-item cap is the
    // memory ceiling — downscale thumbnails if it ever matters.
    private static let maxClips = 15

    private var timer: Timer?
    private var lastChange = NSPasteboard.general.changeCount

    func setEnabled(_ on: Bool) {
        if on {
            guard timer == nil else { return }
            lastChange = NSPasteboard.general.changeCount
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                MainActor.assumeIsolated { [weak self] in self?.tick() }
            }
        } else {
            timer?.invalidate()
            timer = nil
            clips = []
        }
    }

    func copyBack(_ clip: Clip) {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch clip.content {
        case .text(let text):
            pb.setString(text, forType: .string)
        case .image(let image):
            pb.writeObjects([image])
        }
    }

    private func tick() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChange else { return }
        lastChange = pb.changeCount
        let types = pb.types ?? []
        guard !types.contains(where: Self.skippedTypes.contains) else { return }

        if let text = pb.string(forType: .string),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            insert(Clip(content: .text(text), key: text.hashValue))
        } else if !types.contains(.fileURL),  // Finder file copies aren't "images"
                  let data = pb.data(forType: .tiff) ?? pb.data(forType: .png),
                  let image = NSImage(data: data) {
            insert(Clip(content: .image(image), key: data.hashValue))
        }
    }

    /// Move-to-top on re-copy instead of duplicating.
    private func insert(_ clip: Clip) {
        clips.removeAll { $0.key == clip.key }
        clips.insert(clip, at: 0)
        if clips.count > Self.maxClips {
            clips.removeLast(clips.count - Self.maxClips)
        }
    }
}
