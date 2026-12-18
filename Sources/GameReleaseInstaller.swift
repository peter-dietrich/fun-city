import AppKit
import CryptoKit
import Foundation

// Only official, explicitly listed Fun City games may be installed from the network.
// Every ZIP must be attached to a GitHub Release in its own canonical repository.
struct GameDistribution: Sendable {
    let repo: String
    let appName: String
    let bundleID: String

    static let catalogIDs = ["drift", "siege", "swarm", "vortex", "barrage", "soar", "aces", "keys"]

    static func fromRepositoryURL(_ raw: String) -> (id: String, spec: GameDistribution)? {
        guard let url = URLComponents(string:raw.trimmingCharacters(in:.whitespacesAndNewlines)),
              url.scheme == "https", url.host?.lowercased() == "github.com",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil else { return nil }
        let parts = url.path.split(separator:"/")
        guard parts.count == 2, parts[0].lowercased() == "peter-dietrich" else { return nil }
        var name = String(parts[1]).lowercased()
        if name.hasSuffix(".git") { name.removeLast(4) }
        if let id = catalogIDs.first(where:{forGame($0)?.repo == name}), let spec = forGame(id) { return (id,spec) }
        let id = "github:" + name
        guard let spec = forGame(id) else { return nil }
        return (id,spec)
    }

    private static func convention(_ name: String) -> GameDistribution? {
        guard name.count <= 64,
              name.range(of:"^vector-[a-z0-9]+(?:-[a-z0-9]+)*$",options:.regularExpression) != nil,
              name != "vector-prism", name != "vector-prism-hopper", name != "vector-prismhopper" else { return nil }
        let words = name.split(separator:"-")
        let app = words.map{$0.prefix(1).uppercased() + String($0.dropFirst())}.joined()
        let identifier = "io." + words.joined() + ".game"
        guard !catalogIDs.contains(where:{forGame($0)?.appName == app || forGame($0)?.bundleID == identifier}) else { return nil }
        return .init(repo:name,appName:app,bundleID:identifier)
    }

    static func forGame(_ id: String) -> GameDistribution? {
        switch id {
        case "drift":
            return .init(repo: "vector-drift", appName: "VectorDrift", bundleID: "io.vectordrift.prototype")
        case "siege":
            return .init(repo: "vector-siege", appName: "VectorSiege", bundleID: "io.vectorsiege.game")
        case "soar":
            return .init(repo: "vector-soar", appName: "VectorSoar", bundleID: "io.vectorsoar.game")
        case "barrage":
            return .init(repo: "vector-barrage", appName: "VectorBarrage", bundleID: "io.vectorbarrage.game")
        case "keys":
            return .init(repo: "vector-keys", appName: "VectorKeys", bundleID: "io.vectorkeys.game")
        case "aces":
            return .init(repo: "vector-aces", appName: "VectorAces", bundleID: "io.vectoraces.game")
        case "swarm":
            return .init(repo: "vector-swarm", appName: "VectorSwarm", bundleID: "io.vectorswarm.game")
        case "vortex":
            return .init(repo: "vector-vortex", appName: "VectorVortex", bundleID: "io.vectorvortex.game")
        default:
            return id.hasPrefix("github:") ? convention(String(id.dropFirst(7))) : nil
        }
    }

    static func installedURL(forGameID id: String) -> URL? {
        guard let spec = forGame(id) else { return nil }
        let location = gamesDirectory.appendingPathComponent(spec.appName + ".app",isDirectory:true)
        guard FileManager.default.fileExists(atPath:location.path),
              Bundle(url:location)?.bundleIdentifier == spec.bundleID else { return nil }
        return location
    }

    static func installedURL(forBundleID id: String) -> URL? {
        guard let spec = ["drift", "siege", "swarm", "vortex", "barrage", "soar", "aces", "keys"]
            .compactMap({ forGame($0) }).first(where: { $0.bundleID == id }) else { return nil }
        let location = gamesDirectory.appendingPathComponent(spec.appName + ".app", isDirectory: true)
        guard FileManager.default.fileExists(atPath: location.path),
              Bundle(url: location)?.bundleIdentifier == id else { return nil }
        return location
    }

    static var gamesDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
            .appendingPathComponent("Fun City Games", isDirectory: true)
    }
}

private struct GitHubRelease: Decodable {
    let tag_name: String
    let assets: [ReleaseAsset]
    let prerelease: Bool?
    let draft: Bool?
}

private struct ReleaseAsset: Decodable {
    let name: String
    let digest: String?
    let browser_download_url: URL
    let size: Int
}

enum GameDownloadError: LocalizedError {
    case missingRelease(String)
    case unexpectedResponse
    case missingPackage
    case invalidAssetURL
    case missingChecksum
    case checksumMismatch
    case invalidBundle
    case gameRunning
    case extractionFailed
    case untrustedSigner
    case obsoleteVersion

    var errorDescription: String? {
        switch self {
        case .missingRelease(let repo):
            return "No signed downloadable game release is available for \(repo) in this build channel yet. The game has not been installed."
        case .unexpectedResponse: return "GitHub did not return a successful download response."
        case .missingPackage: return "The release has no matching macOS game ZIP."
        case .invalidAssetURL: return "The download address did not match the official game repository."
        case .missingChecksum: return "The release has no SHA-256 digest. For safety, it was not installed."
        case .checksumMismatch: return "The downloaded game's SHA-256 checksum did not match. It was discarded."
        case .invalidBundle: return "The downloaded archive did not contain the expected macOS game application."
        case .gameRunning: return "Quit the game before reinstalling or updating it."
        case .extractionFailed: return "The game archive could not be extracted."
        case .untrustedSigner: return "The game failed Apple Developer ID or Gatekeeper verification. Nothing was installed."
        case .obsoleteVersion: return "A newer game version is installed. Downgrades are blocked."
        }
    }
}

struct GameQuitPrompt {
    let id: String
    let appName: String
}

/// Publication state for each game. A failed API lookup is not the same as
/// a verified absence of a downloadable release.
enum GameReleaseLookupState {
    case published
    case notPublished
    case unavailable
}

@MainActor
final class GameReleaseInstaller: ObservableObject {
    @Published private(set) var status: [String: String] = [:]
    @Published var notice: String?
    @Published var quitPrompt: GameQuitPrompt?
    @Published private(set) var updateAvailable: [String: String] = [:]
    @Published private(set) var downloadAvailable: [String: String] = [:]
    @Published private(set) var checkingUpdates = false
    @Published private(set) var releaseLookup: [String: GameReleaseLookupState] = [:]

    /// Queries release metadata only: never downloads binaries, quits games,
    /// or installs anything without an explicit player action.
    func refreshAvailability(ids: [String] = GameDistribution.catalogIDs) async {
        guard !checkingUpdates else { return }
        checkingUpdates = true
        defer { checkingUpdates = false }
        updateAvailable = [:]
        downloadAvailable = [:]
        releaseLookup = [:]

        for id in ids {
            guard let spec = GameDistribution.forGame(id) else { continue }
            do {
                let release = try await Self.fetchRelease(spec: spec)
                let filename = spec.appName + "-macOS.zip"
                guard release.assets.contains(where: { $0.name == filename }) else {
                    releaseLookup[id] = .unavailable
                    continue
                }
                releaseLookup[id] = .published

                guard let local = GameDistribution.installedURL(forGameID: id) else {
                    downloadAvailable[id] = release.tag_name
                    continue
                }
                let receipt = UserDefaults.standard.string(forKey: "FunCity.InstalledRelease." + id)
                if receipt == release.tag_name { continue }

                let remote = String(release.tag_name
                    .dropFirst(release.tag_name.hasPrefix("v") ? 1 : 0)
                    .split(separator: "-").first ?? "")
                let bundle = Bundle(url: local)
                let installedVersion = bundle?
                    .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                if let installedVersion {
                    let order = installedVersion.compare(remote, options: .numeric)
                    if order == .orderedDescending { continue }
                    if order == .orderedAscending {
                        updateAvailable[id] = release.tag_name
                        continue
                    }
                }
                let newBuild = Int(release.tag_name.split(separator: ".").last ?? "")
                let localBuild = Int(bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
                if let newBuild, let localBuild, newBuild > localBuild {
                    updateAvailable[id] = release.tag_name
                } else if receipt != nil, receipt != release.tag_name {
                    // Same marketing version, different signed release.
                    updateAvailable[id] = release.tag_name
                }
            } catch GameDownloadError.missingRelease(_) {
                releaseLookup[id] = .notPublished
            } catch {
                // Offline and rate-limit states must never be shown as
                // confirmation that a game has no published release.
                releaseLookup[id] = .unavailable
            }
        }
    }

    func discoverRepository(_ raw: String) async throws -> (id: String, spec: GameDistribution) {
        guard let entry = GameDistribution.fromRepositoryURL(raw) else { throw GameDownloadError.invalidAssetURL }
        let release = try await Self.fetchRelease(spec:entry.spec)
        let filename = entry.spec.appName + "-macOS.zip"
        guard let asset = release.assets.first(where:{$0.name == filename}) else { throw GameDownloadError.missingPackage }
        guard asset.size > 0, asset.size < 600_000_000,
              asset.browser_download_url.scheme == "https",
              asset.browser_download_url.host == "github.com",
              asset.browser_download_url.path.hasPrefix("/peter-dietrich/\(entry.spec.repo)/releases/download/"),
              asset.browser_download_url.lastPathComponent == filename else { throw GameDownloadError.invalidAssetURL }
        let digest = asset.digest?.lowercased() ?? ""
        guard (digest.hasPrefix("sha256:") && digest.dropFirst(7).count == 64 && digest.dropFirst(7).allSatisfy{$0.isHexDigit}) ||
              release.assets.contains(where:{$0.name == filename + ".sha256"}) else { throw GameDownloadError.missingChecksum }
        releaseLookup[entry.id] = .published
        if GameDistribution.installedURL(forGameID:entry.id) == nil { downloadAvailable[entry.id] = release.tag_name }
        return entry
    }

    func actionLabel(for id: String, hasApp: Bool) -> String {
        if let state = status[id], state != "READY" { return state }
        if updateAvailable[id] != nil { return "UPDATE GAME" }
        if downloadAvailable[id] != nil { return "DOWNLOAD GAME" }
        return hasApp ? "CHECK / UPDATE" : "CHECK RELEASE"
    }

    /// Check the selected game's release directly rather than scanning every
    /// repository again. An installed/current game is not a missing release.
    func checkOrInstall(_ id: String) {
        guard let spec = GameDistribution.forGame(id), !isBusy(id) else { return }
        if updateAvailable[id] != nil || downloadAvailable[id] != nil {
            install(id)
            return
        }
        Task {
            status[id] = "CHECKING RELEASE"
            defer { status[id] = "READY" }

            do {
                let release = try await Self.fetchRelease(spec: spec)
                guard release.assets.contains(where: { $0.name == spec.appName + "-macOS.zip" }) else {
                    throw GameDownloadError.missingPackage
                }
                releaseLookup[id] = .published
                if let installedApp = GameDistribution.installedURL(forGameID: id) {
                    let receipt = UserDefaults.standard.string(forKey: "FunCity.InstalledRelease." + id)
                    if receipt == release.tag_name {
                        notice = "\(spec.appName) \(release.tag_name) is already installed and up to date."
                        return
                    }

                    let installedBundle = Bundle(url: installedApp)
                    let localVersion = installedBundle?
                        .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                    let remoteVersion = String(release.tag_name
                        .dropFirst(release.tag_name.hasPrefix("v") ? 1 : 0)
                        .split(separator: "-").first ?? "")

                    if let localVersion,
                       localVersion.compare(remoteVersion, options: .numeric) == .orderedDescending {
                        notice = "\(spec.appName) v\(localVersion) is installed and is newer than the published release \(release.tag_name). No downgrade will be attempted."
                        return
                    }
                    if let receipt, receipt.hasPrefix("v"), release.tag_name.hasPrefix("v"),
                       String(receipt.dropFirst().split(separator: "-").first ?? "") == remoteVersion,
                       let oldBuild = Int(receipt.split(separator: ".").last ?? ""),
                       let newBuild = Int(release.tag_name.split(separator: ".").last ?? ""),
                       oldBuild > newBuild {
                        notice = "\(spec.appName) \(receipt) is already installed; the published \(release.tag_name) is older. No downgrade will be attempted."
                        return
                    }
                    if receipt == nil,
                       let localVersion,
                       localVersion.compare(remoteVersion, options: .numeric) == .orderedSame,
                       let installedBuild = Int(installedBundle?
                           .object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""),
                       let newBuild = Int(release.tag_name.split(separator: ".").last ?? ""),
                       installedBuild >= newBuild {
                        notice = "\(spec.appName) v\(localVersion) is installed; no newer published build was found."
                        return
                    }
                    updateAvailable[id] = release.tag_name
                    notice = "\(spec.appName) \(release.tag_name) is available. Select UPDATE GAME to install it."
                } else {
                    downloadAvailable[id] = release.tag_name
                    notice = "\(spec.appName) \(release.tag_name) is published. Select DOWNLOAD GAME to install it."
                }
            } catch GameDownloadError.missingRelease(_) {
                releaseLookup[id] = .notPublished
                if let installed = installedReleaseLabel(id) {
                    notice = "\(installed). No downloadable release is currently visible in this build channel; the installed game is unchanged."
                } else {
                    notice = "\(spec.appName) does not yet have a published downloadable release in this build channel. Nothing was installed."
                }
            } catch {
                releaseLookup[id] = .unavailable
                if let installed = installedReleaseLabel(id) {
                    notice = "\(installed). The GitHub release check could not complete: \(error.localizedDescription). Your installed game is unchanged."
                } else {
                    notice = "Could not check the GitHub release for \(spec.appName): \(error.localizedDescription). Nothing was installed."
                }
            }
        }
    }

    /// Xcode Debug builds can install signed development prereleases, and
    /// distributed Release builds only see published stable game releases.
    /// This is a build policy, not an end-user toggle.
    private static func fetchRelease(spec: GameDistribution) async throws -> GitHubRelease {
        #if DEBUG || FUNCITY_DEVELOPMENT
        let url = URL(string: "https://api.github.com/repos/peter-dietrich/\(spec.repo)/releases?per_page=30")!
        #else
        let url = URL(string: "https://api.github.com/repos/peter-dietrich/\(spec.repo)/releases/latest")!
        #endif
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("FunCityArcade/0.4", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GameDownloadError.unexpectedResponse
        }
        if http.statusCode == 404 { throw GameDownloadError.missingRelease(spec.repo) }
        guard http.statusCode == 200 else { throw GameDownloadError.unexpectedResponse }
        #if DEBUG || FUNCITY_DEVELOPMENT
        let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
        // GitHub lists newest created releases first. Prefer a release with a
        // complete ZIP and checksum rather than a draft or metadata-only tag.
        guard let release = releases.first(where: { release in
            release.draft != true &&
            release.assets.contains(where: { $0.name == spec.appName + "-macOS.zip" })
        }) else { throw GameDownloadError.missingRelease(spec.repo) }
        return release
        #else
        return try JSONDecoder().decode(GitHubRelease.self, from: data)
        #endif
    }

    func quitGameAndRetryInstall() {
        guard let prompt = quitPrompt,
              let spec = GameDistribution.forGame(prompt.id) else { return }
        quitPrompt = nil
        status[prompt.id] = "QUITTING GAME"
        Task {
            // Never force-kill an app. Let macOS request a normal quit so the
            // game can flush preferences and saves. Stop if it refuses.
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: spec.bundleID)
            for application in running { _ = application.terminate() }
            var closed = false
            for _ in 0..<40 {
                if NSRunningApplication.runningApplications(withBundleIdentifier: spec.bundleID).isEmpty {
                    closed = true
                    break
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            status[prompt.id] = "READY"
            guard closed else {
                notice = "\(spec.appName) did not quit. Save your game, quit it using its app menu (Command-Q), then retry. Fun City will not force quit or overwrite a running game."
                return
            }
            install(prompt.id)
        }
    }

    func isBusy(_ id: String) -> Bool {
        guard let s = status[id] else { return false }
        return s != "READY"
    }

    /// Displays the managed installation rather than another Xcode-built copy.
    func installedReleaseLabel(_ id: String) -> String? {
        guard let spec = GameDistribution.forGame(id),
              let managed = GameDistribution.installedURL(forGameID: id) else {
            return nil
        }
        if let receipt = UserDefaults.standard.string(forKey: "FunCity.InstalledRelease." + id) {
            return "FUN CITY INSTALLED: " + receipt
        }
        if let version = Bundle(url: managed)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            return "FUN CITY INSTALLED: v" + version
        }
        return "FUN CITY INSTALLED"
    }

    /// Install signed releases; Debug builds may use development prereleases.
    func install(_ id: String) {
        guard let spec = GameDistribution.forGame(id), !isBusy(id) else { return }
        // Query release metadata first. Do not interrupt a running game when
        // it is already the latest installed release.
        Task {
            do {
                status[id] = "CHECKING RELEASE"
                let release = try await Self.fetchRelease(spec: spec)
                let receiptKey = "FunCity.InstalledRelease." + id
                let managedApp = GameDistribution.installedURL(forGameID: id)
                if let managedApp {
                    if UserDefaults.standard.string(forKey: receiptKey) == release.tag_name {
                        status[id] = "READY"
                        notice = "\(spec.appName) \(release.tag_name) is already installed."
                        return
                    }
                    // Never downgrade a managed installation to an older
                    // build of the same version, including development tags.
                    if let oldTag = UserDefaults.standard.string(forKey: receiptKey),
                       oldTag.hasPrefix("v"),
                       release.tag_name.hasPrefix("v"),
                       String(oldTag.dropFirst().split(separator: "-").first ?? "") ==
                           String(release.tag_name.dropFirst().split(separator: "-").first ?? ""),
                       let oldBuild = Int(oldTag.split(separator: ".").last ?? ""),
                       let newBuild = Int(release.tag_name.split(separator: ".").last ?? ""),
                       oldBuild > newBuild {
                        throw GameDownloadError.obsoleteVersion
                    }
                    if let localVersion = Bundle(url: managedApp)?
                        .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        let remoteVersion = String(release.tag_name
                            .dropFirst(release.tag_name.hasPrefix("v") ? 1 : 0)
                            .split(separator: "-").first ?? "")
                        if localVersion.compare(remoteVersion, options: .numeric) == .orderedDescending {
                            throw GameDownloadError.obsoleteVersion
                        }
                    }
                }
                let filename = spec.appName + "-macOS.zip"
                guard let asset = release.assets.first(where: { $0.name == filename }) else {
                    throw GameDownloadError.missingPackage
                }
                guard asset.size > 0, asset.size < 600_000_000,
                      asset.browser_download_url.scheme == "https",
                      asset.browser_download_url.host == "github.com",
                      asset.browser_download_url.path.hasPrefix("/peter-dietrich/\(spec.repo)/releases/download/"),
                      asset.browser_download_url.lastPathComponent == filename else {
                    throw GameDownloadError.invalidAssetURL
                }

                // Prefer GitHub's server-calculated asset digest. Older releases can
                // provide the workflow's sibling .sha256 asset as a fallback.
                let expectedDigest: String
                if let digest = asset.digest?.lowercased(), digest.hasPrefix("sha256:"),
                   digest.dropFirst(7).count == 64 {
                    expectedDigest = String(digest.dropFirst(7))
                } else if let sidecar = release.assets.first(where: { $0.name == filename + ".sha256" }) {
                    guard sidecar.browser_download_url.scheme == "https",
                          sidecar.browser_download_url.host == "github.com",
                          sidecar.browser_download_url.path.hasPrefix("/peter-dietrich/\(spec.repo)/releases/download/"),
                          sidecar.browser_download_url.lastPathComponent == filename + ".sha256" else {
                        throw GameDownloadError.invalidAssetURL
                    }
                    let (checkData, checkResponse) = try await URLSession.shared.data(from: sidecar.browser_download_url)
                    guard (checkResponse as? HTTPURLResponse)?.statusCode == 200,
                          let text = String(data: checkData, encoding: .utf8),
                          let token = text.split(whereSeparator: \.isWhitespace).first,
                          token.count == 64,
                          token.allSatisfy({ $0.isHexDigit }) else {
                        throw GameDownloadError.missingChecksum
                    }
                    expectedDigest = String(token).lowercased()
                } else {
                    throw GameDownloadError.missingChecksum
                }

                status[id] = "DOWNLOADING"
                let (download, downloadResponse) = try await URLSession.shared.download(from: asset.browser_download_url)
                guard (downloadResponse as? HTTPURLResponse)?.statusCode == 200 else {
                    throw GameDownloadError.unexpectedResponse
                }
                // URLSession's download URL is temporary: move the file immediately
                // before any asynchronous digest or extraction work can begin.
                let archived = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fun-city-download-\(UUID().uuidString).zip")
                try FileManager.default.moveItem(at: download, to: archived)
                defer { try? FileManager.default.removeItem(at: archived) }
                let size = try FileManager.default.attributesOfItem(atPath: archived.path)[.size] as? NSNumber
                guard let size, size.int64Value == Int64(asset.size) else {
                    throw GameDownloadError.checksumMismatch
                }

                status[id] = "VERIFYING"
                let actualDigest = try await Task.detached(priority: .userInitiated) {
                    let data = try Data(contentsOf: archived, options: [.mappedIfSafe])
                    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                }.value
                guard actualDigest == expectedDigest else { throw GameDownloadError.checksumMismatch }
                if !NSRunningApplication.runningApplications(withBundleIdentifier: spec.bundleID).isEmpty {
                    status[id] = "READY"
                    quitPrompt = GameQuitPrompt(id: id, appName: spec.appName)
                    return
                }

                status[id] = "INSTALLING"
                let installedURL = try await Self.installArchive(archived, spec: spec)
                guard Bundle(url: installedURL)?.bundleIdentifier == spec.bundleID else {
                    throw GameDownloadError.invalidBundle
                }
                UserDefaults.standard.set(release.tag_name, forKey: receiptKey)
                updateAvailable.removeValue(forKey: id)
                downloadAvailable.removeValue(forKey: id)
                status[id] = "READY"
                notice = "\(spec.appName) \(release.tag_name) is installed in ~/Applications/Fun City Games. Select PLAY NOW to launch it."
            } catch {
                status[id] = "READY"
                notice = error.localizedDescription
            }
        }
    }

    nonisolated private static func installArchive(_ zipURL: URL, spec: GameDistribution) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let temp = fm.temporaryDirectory.appendingPathComponent("fun-city-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: temp) }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", zipURL.path, temp.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw GameDownloadError.extractionFailed }

            let apps = try fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: [.isSymbolicLinkKey])
                .filter { $0.pathExtension.lowercased() == "app" }
            guard apps.count == 1,
                  apps[0].lastPathComponent == spec.appName + ".app",
                  (try apps[0].resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true,
                  Bundle(url: apps[0])?.bundleIdentifier == spec.bundleID else {
                throw GameDownloadError.invalidBundle
            }
            // Validate official Apple Developer ID identity, intact signature,
            // and Gatekeeper acceptance BEFORE copying over an existing game.
            try Self.verifySignedApp(apps[0], expectedID: spec.bundleID)
            try fm.createDirectory(at: GameDistribution.gamesDirectory, withIntermediateDirectories: true)
            let destination = GameDistribution.gamesDirectory
                .appendingPathComponent(spec.appName + ".app", isDirectory: true)
            let staging = GameDistribution.gamesDirectory
                .appendingPathComponent(".install-\(UUID().uuidString).app", isDirectory: true)
            let backup = GameDistribution.gamesDirectory
                .appendingPathComponent(".backup-\(UUID().uuidString).app", isDirectory: true)

            try fm.copyItem(at: apps[0], to: staging)
            guard Bundle(url: staging)?.bundleIdentifier == spec.bundleID else {
                try? fm.removeItem(at: staging)
                throw GameDownloadError.invalidBundle
            }
            let replacing = fm.fileExists(atPath: destination.path)
            if replacing {
                guard Bundle(url:destination)?.bundleIdentifier == spec.bundleID else {
                    try? fm.removeItem(at:staging)
                    throw GameDownloadError.invalidBundle
                }
                try fm.moveItem(at: destination, to: backup)
            }
            do {
                try fm.moveItem(at: staging, to: destination)
                if replacing { try? fm.removeItem(at: backup) }
            } catch {
                if replacing, !fm.fileExists(atPath: destination.path) {
                    try? fm.moveItem(at: backup, to: destination)
                }
                try? fm.removeItem(at: staging)
                throw error
            }
            return destination
        }.value
    }
    nonisolated private static func verifySignedApp(_ url: URL, expectedID: String) throws {
        func execute(_ tool: String, _ arguments: [String]) throws -> String {
            let command = Process()
            let output = Pipe()
            command.executableURL = URL(fileURLWithPath: tool)
            command.arguments = arguments
            command.standardOutput = output
            command.standardError = output
            try command.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            command.waitUntilExit()
            guard command.terminationStatus == 0 else {
                throw GameDownloadError.untrustedSigner
            }
            return String(decoding: data, as: UTF8.self)
        }

        _ = try execute("/usr/bin/codesign", ["--verify", "--deep", "--strict", url.path])
        let details = try execute("/usr/bin/codesign", ["--display", "--verbose=4", url.path])
        guard details.contains("TeamIdentifier=6C9RJ9VDE2"),
              details.contains("Authority=Developer ID Application: Peter Dietrich (6C9RJ9VDE2)"),
              details.contains("Identifier=" + expectedID) else {
            throw GameDownloadError.untrustedSigner
        }
        let assessment = try execute("/usr/sbin/spctl", ["--assess", "--type", "execute", "--verbose=4", url.path])
        guard assessment.contains("source=Notarized Developer ID") else {
            throw GameDownloadError.untrustedSigner
        }
    }

}
