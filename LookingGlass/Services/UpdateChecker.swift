import AppKit

/// Polls GitHub's Releases API for newer versions and shows an alert that
/// links the user to the release page. Lightweight alternative to Sparkle —
/// no in-place updates, but no framework dependency either.
final class UpdateChecker {
    static let shared = UpdateChecker()

    /// GitHub repository that hosts release builds. Forks should change these to
    /// their own `<owner>/<repo>` so the app fetches updates from the right place.
    private let owner = "TSAshraf"
    private let repo = "LookingGlass"
    private static let lastCheckKey = "lastUpdateCheck"
    private static let minimumIntervalBetweenChecks: TimeInterval = 24 * 3600 // once a day

    private var apiURL: URL {
        URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!
    }

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0"
    }

    /// Runs `checkForUpdate` if at least 24h have passed since the last attempt.
    /// Silent on errors and on "up to date" — only surfaces UI if a newer
    /// version exists.
    func checkOnLaunchIfDue() {
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) >= Self.minimumIntervalBetweenChecks else { return }
        checkForUpdate { [weak self] result in
            UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
            if case .success(let release?) = result {
                self?.presentUpdateAlert(for: release)
            }
        }
    }

    /// Manual check — surfaces an alert in every outcome.
    func checkAndPresentResult() {
        checkForUpdate { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let release?):
                self.presentUpdateAlert(for: release)
            case .success(nil):
                self.presentUpToDateAlert()
            case .failure(let error):
                self.presentErrorAlert(error)
            }
        }
    }

    private func checkForUpdate(completion: @escaping (Result<GitHubRelease?, Error>) -> Void) {
        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { data, _, error in
            if let error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            guard let data else {
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "UpdateChecker", code: 0,
                                                userInfo: [NSLocalizedDescriptionKey: "Empty response"])))
                }
                return
            }
            do {
                let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
                let latest = release.tagName.hasPrefix("v")
                    ? String(release.tagName.dropFirst())
                    : release.tagName
                let comparison = (self.currentVersion as NSString)
                    .compare(latest, options: .numeric)
                DispatchQueue.main.async {
                    completion(.success(comparison == .orderedAscending ? release : nil))
                }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }.resume()
    }

    // MARK: - Alerts

    private func presentUpdateAlert(for release: GitHubRelease) {
        let alert = NSAlert()
        alert.messageText = "LookingGlass \(release.displayVersion) is available"
        alert.informativeText = release.body?.isEmpty == false
            ? release.body!
            : "You are running \(currentVersion). Open the release page to download the update."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        alert.alertStyle = .informational
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(release.htmlURL)
        }
    }

    private func presentUpToDateAlert() {
        let alert = NSAlert()
        alert.messageText = "You're up to date"
        alert.informativeText = "LookingGlass \(currentVersion) is the latest version."
        alert.addButton(withTitle: "OK")
        alert.alertStyle = .informational
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func presentErrorAlert(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Couldn't check for updates"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

private struct GitHubRelease: Decodable {
    let tagName: String
    let name: String?
    let htmlURL: URL
    let body: String?

    var displayVersion: String {
        if let name, !name.isEmpty { return name }
        return tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
    }

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlURL = "html_url"
        case body
    }
}
