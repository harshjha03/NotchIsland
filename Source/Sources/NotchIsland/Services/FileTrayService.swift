import AppKit

/// In-memory tray of dropped files, shareable via AirDrop. No permissions.
@MainActor
final class FileTrayService: ObservableObject {
    @Published var files: [URL] = []

    func add(_ url: URL) {
        guard !files.contains(url) else { return }
        files.append(url)
    }

    func remove(_ url: URL) {
        files.removeAll { $0 == url }
    }

    func airDrop(_ urls: [URL]) {
        guard !urls.isEmpty,
              let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls)
        else { return }
        service.perform(withItems: urls)
    }
}
