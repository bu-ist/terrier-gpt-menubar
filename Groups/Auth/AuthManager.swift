import Foundation
import WebKit
import Combine
import AppKit

/// High-level session phase driven primarily by WebView navigation URLs.
enum SessionPhase: Equatable {
    /// Waiting for the first navigation result.
    case loading
    /// On TerrierChat (or cleared) without an active app session.
    case signedOut
    /// Microsoft / BU SSO intermediate pages.
    case authenticating
    /// Settled on the TerrierChat app host after login.
    case signedIn
    /// The last main-frame load failed at the network level (offline, VPN, DNS, server down).
    case unreachable
}

/// Which TerrierChat host the panel loads. Campus prod vs AIDA nonprod (Ticket Search Desk, KB Desk).
enum TerrierInstance: String, CaseIterable, Identifiable {
    case production
    case nonprod

    var id: String { rawValue }

    /// Include the legacy Test domain, which redirects to the current one.
    nonisolated static func matching(host: String) -> TerrierInstance? {
        let host = host.lowercased()
        if host == "terriergpt.bu.edu" || host.hasSuffix(".terriergpt.bu.edu") {
            return .production
        }
        for domain in ["terrierchat-nonprod.bu.edu", "terriergpt-nonprod.bu.edu"] {
            if host == domain || host.hasSuffix("." + domain) { return .nonprod }
        }
        return nil
    }

    var title: String {
        switch self {
        case .production: return "Production"
        case .nonprod: return "Test"
        }
    }

    var homeURL: URL {
        switch self {
        case .production:
            return URL(string: "https://terriergpt.bu.edu/")!
        case .nonprod:
            // Canonical Test host (AIDA). test.terriergpt-nonprod.bu.edu 307s here.
            return URL(string: "https://test.terrierchat-nonprod.bu.edu/")!
        }
    }

    /// Fresh chat on this instance (agent picker / blank composer).
    var newChatURL: URL {
        switch self {
        case .production:
            return URL(string: "https://terriergpt.bu.edu/c/new")!
        case .nonprod:
            return URL(string: "https://test.terrierchat-nonprod.bu.edu/c/new")!
        }
    }

    /// Recipes / URL schemes pass `nonprod` or `production`; accept a few aliases.
    static func resolve(_ raw: String?) -> TerrierInstance? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return nil }
        switch raw {
        case "nonprod", "test", "terrierchat", "terrierchat-nonprod":
            return .nonprod
        case "production", "prod", "campus":
            return .production
        default:
            return TerrierInstance(rawValue: raw)
        }
    }

    /// Short badge for chrome when not on production.
    var badge: String? {
        switch self {
        case .production: return nil
        case .nonprod: return "TEST"
        }
    }
}

@MainActor
final class AuthManager: ObservableObject {

    static let shared = AuthManager(defaults: .standard)

    private static let instanceDefaultsKey = "TerrierInstance"
    private let defaults: UserDefaults

    @Published private(set) var phase: SessionPhase = .loading
    /// Derived, so it can never disagree with `phase`.
    var isAuthenticated: Bool { phase == .signedIn }
    /// Last main-frame URL the web view reported (debug / future UI).
    @Published private(set) var lastNavigationURL: URL?

    /// Prod campus vs nonprod test host. Persisted; switching reloads home.
    @Published private(set) var instance: TerrierInstance

    var terrierURL: URL { instance.homeURL }

    /// Bumped to reload the current page.
    @Published private(set) var reloadToken = UUID()
    /// Bumped on logout / instance switch so the web view loads home (not a bare reload).
    @Published private(set) var loadHomeToken = UUID()
    /// When set, the next home load uses this URL (e.g. `/c/new` after Ask) then clears.
    // loadHomeToken drives the view update. Consuming the URL during that update must
    // not publish another change or defer a reset that could erase a newer request.
    private var pendingHomeURL: URL?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let raw = defaults.string(forKey: Self.instanceDefaultsKey) ?? ""
        self.instance = TerrierInstance(rawValue: raw) ?? .production
    }

    private func remember(_ target: TerrierInstance) {
        guard target != instance else { return }
        instance = target
        defaults.set(target.rawValue, forKey: Self.instanceDefaultsKey)
    }

    /// Switch Prod ↔ Test and navigate to that host's home.
    /// - Parameter forceReload: bump home even when already on `newValue` (Ask / deep links).
    func setInstance(_ newValue: TerrierInstance, forceReload: Bool = false) {
        guard forceReload || newValue != instance else { return }
        remember(newValue)
        apply(phase: .loading)
        lastNavigationURL = nil
        pendingHomeURL = nil
        loadHomeToken = UUID()
    }

    /// Switch instance if asked and open a fresh `/c/new` in one navigation (Ask / Recipes).
    func prepareAsk(instance raw: String?) {
        if let target = TerrierInstance.resolve(raw) {
            remember(target)
        }
        pendingHomeURL = instance.newChatURL
        lastNavigationURL = nil
        apply(phase: .loading)
        loadHomeToken = UUID()
    }

    func takePendingHomeURL() -> URL? {
        defer { pendingHomeURL = nil }
        return pendingHomeURL
    }

    // MARK: - Navigation-driven session (source of truth)

    /// Call from `WKNavigationDelegate` for main-frame URL changes.
    func updateFromNavigation(url: URL?, committed: Bool = false) {
        guard let url else { return }

        // Ignore empty provisional documents.
        let raw = url.absoluteString.lowercased()
        if raw.isEmpty || raw == "about:blank" || raw.hasPrefix("about:blank") {
            return
        }

        // Back/Forward can cross environments. Reflect the committed page without
        // calling setInstance, which would load home and lose the conversation.
        if committed, let host = url.host, let target = TerrierInstance.matching(host: host) {
            remember(target)
        }
        lastNavigationURL = url
        apply(phase: Self.classify(url: url))
    }

    /// Provisional load started.
    func noteNavigationStarted(url: URL?) {
        if let url {
            let host = (url.host ?? "").lowercased()
            if Self.isIdentityHost(host) || isNonAppCampusHost(host) {
                apply(phase: .authenticating)
                return
            }
        }
    }

    func noteNavigationFailed(error: Error) {
        let nsError = error as NSError
        // Redirects and new loads cancel the previous navigation; that is not a real failure.
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        // Only network failures mean "can't reach TerrierChat". WebKit's own errors (a load
        // that turned into a download, a navigation we cancelled by policy) are not outages.
        if nsError.domain == NSURLErrorDomain {
            apply(phase: .unreachable)
            return
        }
        if phase == .loading || phase == .authenticating {
            apply(phase: .signedOut)
        }
    }

    /// After a failed load: start over from the instance's home page.
    func retry() {
        apply(phase: .loading)
        pendingHomeURL = nil
        loadHomeToken = UUID()
    }

    // MARK: - Actions (UI + Shortcuts)

    func requestReload() {
        reloadToken = UUID()
    }

    func logout() async {
        await logout(clearing: .default())
    }

    func logout(clearing store: WKWebsiteDataStore) async {
        await store.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: Date.distantPast
        )

        apply(phase: .signedOut)
        lastNavigationURL = nil
        pendingHomeURL = nil
        loadHomeToken = UUID()
    }

    /// Hands the current page to the default browser, falling back to the home URL.
    ///
    /// Opening the bare home URL threw away whichever conversation the user was reading,
    /// which made "Open in Browser" close to useless mid-chat.
    var browserURL: URL {
        if isAuthenticated, let current = lastNavigationURL, Self.classify(url: current) == .signedIn {
            return current
        }
        return terrierURL
    }

    func openInBrowser() {
        NSWorkspace.shared.open(browserURL)
    }

    /// Brings the panel forward.
    ///
    /// - Returns: `false` when the status item couldn't be reached, so the caller can tell the
    ///   user to click the menu bar icon instead of claiming success.
    @discardableResult
    func showPanel() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        return MenuBarPanel.show()
    }

    // MARK: - Classification

    private func apply(phase newPhase: SessionPhase) {
        phase = newPhase
    }

    /// Map a main-frame URL to a session phase.
    ///
    /// Order matters: classify the TerrierChat app host before generic SSO query markers
    /// like `client_id=`, which can appear on the app itself and caused false "authenticating".
    static func classify(url: URL) -> SessionPhase {
        let host = (url.host ?? "").lowercased()
        let path = url.path.lowercased()
        let query = (url.query ?? "").lowercased()

        if host.isEmpty {
            return .loading
        }

        // 1) Identity providers → mid-login
        if isIdentityHost(host) {
            return .authenticating
        }

        // 2) TerrierChat app host (before generic SSO query heuristics)
        if isTerrierAppHost(host) {
            if pathLooksSignedOut(path) {
                return .signedOut
            }
            return .signedIn
        }

        // 3) Explicit SSO / SAML style paths on other hosts
        if pathContainsSSOMarkers(path) || queryContainsSSOMarkers(query) || host.contains("shibboleth") {
            return .authenticating
        }

        // 4) Other BU hosts (campus portal steps between Entra and the app)
        if isCampusSSOHost(host) {
            return .authenticating
        }

        return .signedOut
    }

    /// Campus prod and AIDA Test. Canonical Test is `test.terrierchat-nonprod.bu.edu`;
    /// `test.terriergpt-nonprod.bu.edu` still redirects there and must stay trusted.
    nonisolated static func isTerrierAppHost(_ host: String) -> Bool {
        TerrierInstance.matching(host: host) != nil
    }

    private static func isIdentityHost(_ host: String) -> Bool {
        let hosts = [
            "login.microsoftonline.com",
            "login.microsoft.com",
            "login.live.com",
            "sts.windows.net",
            "login.windows.net",
            "device.login.microsoftonline.com",
        ]
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private static func isCampusSSOHost(_ host: String) -> Bool {
        host == "bu.edu" || host.hasSuffix(".bu.edu")
    }

    private static func pathContainsSSOMarkers(_ path: String) -> Bool {
        let markers = ["/saml", "/oauth", "/oidc", "/adfs", "/sso", "/cas/"]
        return markers.contains { path.contains($0) }
    }

    private static func queryContainsSSOMarkers(_ query: String) -> Bool {
        query.contains("saml") || query.contains("sso")
        // Intentionally NOT matching bare `client_id=` (too common on SPAs).
    }

    private static func pathLooksSignedOut(_ path: String) -> Bool {
        let segments = path.split(separator: "/").map(String.init)
        let markers: Set<String> = [
            "login", "log-in", "signin", "sign-in", "sign_in",
            "logout", "log-out", "signout", "sign-out", "sign_out",
        ]
        if segments.contains(where: { markers.contains($0) }) {
            return true
        }
        // Nested routes like /auth/logout, /account/login
        let joined = "/" + segments.joined(separator: "/")
        let prefixes = ["/auth/logout", "/account/login", "/accounts/login"]
        return prefixes.contains { joined == $0 || joined.hasPrefix($0 + "/") }
    }

    /// A BU host that is *not* the TerrierChat app itself — i.e. a campus login hop.
    ///
    /// Named apart from the static `isCampusSSOHost` it wraps; the previous name shadowed the
    /// static one, so which of the two ran at a given call site depended on context.
    private func isNonAppCampusHost(_ host: String) -> Bool {
        guard !Self.isTerrierAppHost(host) else { return false }
        return Self.isCampusSSOHost(host)
    }
}

/// Shared clipboard prompt used by the UI, the Services menu, and Shortcuts.
enum ClipboardPrompt {

    /// Wraps arbitrary text in the app's standard instruction.
    ///
    /// This used to hard-code a Spanish instruction ("Analiza el siguiente contenido..."),
    /// which made an otherwise English app answer in Spanish. It now shares one composer with
    /// the capture pipeline so every entry point produces the same prompt shape.
    static func wrap(_ text: String, instruction: String = PromptComposer.defaultInstruction) -> String {
        PromptComposer.compose(
            instruction: instruction,
            contexts: [CapturedContext(source: .clipboard, title: "Clipboard", body: text)]
        )
    }

    /// Reads the pasteboard, wraps it, and writes the result back.
    @MainActor
    static func prepareFromPasteboard(instruction: String = PromptComposer.defaultInstruction) -> Result<String, PrepareError> {
        guard let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return .failure(.empty)
        }
        let prompt = wrap(text, instruction: instruction)
        write(prompt)
        return .success(prompt)
    }

    /// Reads the pasteboard as a capture, without modifying it.
    @MainActor
    static func captureFromPasteboard() -> CapturedContext? {
        guard let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }

        let firstLine = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? text
        return CapturedContext(
            source: .clipboard,
            title: firstLine.count > 48 ? String(firstLine.prefix(48)) + "…" : firstLine,
            detail: "\(text.count) characters",
            body: text
        )
    }

    /// Replaces the pasteboard contents with `prompt`.
    @MainActor
    static func write(_ prompt: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
    }

    enum PrepareError: Error, LocalizedError {
        case empty

        var errorDescription: String? {
            switch self {
            case .empty:
                return "Copy some text to the clipboard first."
            }
        }
    }
}
