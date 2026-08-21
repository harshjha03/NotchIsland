import AppKit

/// Checks GitHub Releases for a newer version and flags it in Settings.
/// Lightweight nudge only — no auto-download (that needs Sparkle + a signed,
/// notarized build). One API call per launch; benign, no data sent.
@MainActor
final class UpdateService: ObservableObject {
    struct Available: Equatable {
        let version: String
        let url: URL
    }

    @Published var update: Available?
    @Published var checking = false

    private static let releasesAPI = URL(
        string: "https://api.github.com/repos/harshjha03/NotchIsland/releases/latest")!

    private var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func check() {
        guard !checking else { return }
        checking = true
        Task {
            defer { checking = false }
            var request = URLRequest(url: Self.releasesAPI)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = root["tag_name"] as? String,
                  let page = (root["html_url"] as? String).flatMap(URL.init)
            else { return }
            let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            if Self.isNewer(latest, than: currentVersion) {
                update = Available(version: latest, url: page)
            } else {
                update = nil
            }
        }
    }

    /// Numeric dotted-version compare ("0.1.10" > "0.1.2").
    private static func isNewer(_ a: String, than b: String) -> Bool {
        let lhs = a.split(separator: ".").map { Int($0) ?? 0 }
        let rhs = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(lhs.count, rhs.count) {
            let l = i < lhs.count ? lhs[i] : 0
            let r = i < rhs.count ? rhs[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}
