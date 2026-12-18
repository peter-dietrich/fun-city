import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@main
struct FunCityApp: App {
    @NSApplicationDelegateAdaptor(ArcadeIconAppDelegate.self) private var iconDelegate
    @StateObject private var launcherUpdater = FunCityLauncherUpdater.shared

    var body: some Scene {
        WindowGroup("Fun City Arcade") {
            ArcadeLobby().preferredColorScheme(.dark).frame(minWidth: 800, minHeight: 600)
        }
        .defaultSize(width: 1100, height: 770)
        .commands { 
            GameHelpCommands()
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("Check for Fun City Updates…") {
                    launcherUpdater.checkForUpdates()
                }
                .disabled(!launcherUpdater.canCheckForUpdates)
                #if DEBUG
                Button("Get Signed Development Edition…") {
                    NSWorkspace.shared.open(URL(string:"https://github.com/peter-dietrich/fun-city/releases/tag/funcity-dev")!)
                }
                #endif
            }
        }
    }
}

private struct ArcadeGame: Codable, Identifiable {
    var id: String
    var title: String
    var tagline: String
    var description: String
    var bundleID: String?
    var appPath: String?
    var artwork: String
    var builtIn: Bool

    static let featured: [ArcadeGame] = [
        ArcadeGame(id: "drift", title: "VECTOR DRIFT", tagline: "SPACE COMBAT / 1 PLAYER",
                   description: "Asteroids, black holes, hyperspace and one more wave.",
                   bundleID: "io.vectordrift.prototype", appPath: nil, artwork: "space", builtIn: true),
        ArcadeGame(id: "siege", title: "VECTOR SIEGE", tagline: "TANK COMBAT / 1 PLAYER",
                   description: "Defend the horizon from a wireframe tank cockpit.",
                   bundleID: "io.vectorsiege.game", appPath: nil, artwork: "tank", builtIn: true),
        ArcadeGame(id: "vortex", title: "VECTOR VORTEX", tagline: "TUBE SHOOTER / 1 PLAYER",
                   description: "Ride the rim, vaporize the climbers, survive the neon vortex.",
                   bundleID: "io.vectorvortex.game", appPath: nil, artwork: "vortex", builtIn: true),
        ArcadeGame(id: "swarm", title: "VECTOR SWARM", tagline: "SPACE INVASION / 1 PLAYER",
                   description: "Blast enemy formations, survive diving attacks, rescue wingmen.",
                   bundleID: "io.vectorswarm.game", appPath: nil, artwork: "swarm", builtIn: true),
        ArcadeGame(id: "soar", title: "VECTOR SOAR", tagline: "AERIAL COMBAT / 1 PLAYER",
                   description: "Flap, climb, dive and dominate neon airspace.",
                   bundleID: "io.vectorsoar.game", appPath: nil, artwork: "soar", builtIn: true),
        ArcadeGame(id: "barrage", title: "VECTOR BARRAGE", tagline: "MISSILE DEFENSE / 1 PLAYER",
                   description: "Protect six cities with timed interceptor explosions.",
                   bundleID: "io.vectorbarrage.game", appPath: nil, artwork: "barrage", builtIn: true),
        ArcadeGame(id: "aces", title: "VECTOR ACES", tagline: "WWII AIR COMBAT / 1 PLAYER",
                   description: "Choose an American fighter and survive cinematic dogfight waves.",
                   bundleID: "io.vectoraces.game", appPath: nil, artwork: "aces", builtIn: true),
        ArcadeGame(id: "keys", title: "VECTOR KEYS", tagline: "KEYBOARD PRACTICE / 1 PLAYER",
                   description: "Explore keyboard skills through discovery, navigation and code missions.",
                   bundleID: "io.vectorkeys.game", appPath: nil, artwork: "keys", builtIn: true)
    ]

    var accent: Color {
        artwork == "keys" ? Color(red: 0.48, green: 0.91, blue: 0.72)
        : artwork == "aces" ? Color(red: 1, green: 0.75, blue: 0.4)
        : artwork == "soar" ? Color(red: 0.27, green: 0.91, blue: 0.96)
        : artwork == "barrage" ? Color(red: 1, green: 0.62, blue: 0.28)
        : artwork == "swarm" ? Color(red: 0.9, green: 0.44, blue: 0.9)
        : artwork == "tank" ? Color(red: 0.51, green: 1, blue: 0.59)
        : artwork == "space" ? Color(red: 0.45, green: 0.82, blue: 1)
        : artwork == "vortex" ? Color(red: 1, green: 0.30, blue: 0.77)
        : Color(red: 1, green: 0.72, blue: 0.39)
    }
}

@MainActor
private final class ArcadeLibrary: ObservableObject {
    @Published var games: [ArcadeGame]
    @Published var message: String?
    private let key = "FunCity.Library.v1"

    init() {
        let stored = UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([ArcadeGame].self, from: $0) } ?? []
        // Retired cabinet migration: older Fun City installations may still
        // have the discontinued title in their persisted library. Remove it
        // before building the active catalog, without deleting its .app or data.
        var library = stored.filter { $0.id != "prism" && $0.bundleID != "io.prismhopper.game" }
        for game in ArcadeGame.featured where !library.contains(where: { $0.id == game.id }) {
            library.append(game)
        }
        games = library
        if library.count != stored.count,
           let data = try? JSONEncoder().encode(library) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func location(for game: ArcadeGame) -> URL? {
        // An explicitly selected application always wins, including a developer
        // build in DerivedData. Managed releases are the default only when there
        // is no valid explicit selection.
        if let path = game.appPath {
            let url = URL(fileURLWithPath: path)
            if url.pathExtension.lowercased() == "app",
               FileManager.default.fileExists(atPath: url.path),
               Bundle(url: url)?.bundleIdentifier == game.bundleID {
                return url
            }
        }
        if let identifier = game.bundleID {
            return GameDistribution.installedURL(forGameID: game.id)
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)
        }
        return nil
    }

    func play(_ game: ArcadeGame) {
        guard let url = location(for: game) else {
            message = "Choose DOWNLOAD GAME to install \(game.title) from its signed release."
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, error in
            if let error = error {
                DispatchQueue.main.async { self?.message = "Launch failed: \(error.localizedDescription)" }
            }
        }
    }

    func addRepository(id: String, spec: GameDistribution) -> String {
        if let existing = games.first(where:{$0.id == id || $0.bundleID == spec.bundleID}) { return existing.id }
        let title = spec.repo.split(separator:"-").joined(separator:" ").uppercased()
        games.append(ArcadeGame(id:id,title:title,tagline:"FUNCITY / 1 PLAYER",
            description:"Official FunCity game from github.com/peter-dietrich/" + spec.repo,
            bundleID:spec.bundleID,appPath:nil,artwork:"generic",builtIn:false))
        save()
        return id
    }

    func remove(_ game: ArcadeGame) {
        guard !game.builtIn else { return }
        games.removeAll { $0.id == game.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(games) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// Short original two-tone cabinet-selection chime. Audio is synthesized in
/// memory; no sound file downloads and no copyrighted game audio.
private final class ArcadeChime {
    static let shared = ArcadeChime()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    private init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try? engine.start()
    }

    func play() {
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning else { return }
        let sampleRate = format.sampleRate
        let frameCount = AVAudioFrameCount(sampleRate * 0.23)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let audio = buffer.floatChannelData?.pointee else { return }
        buffer.frameLength = frameCount
        for i in 0..<Int(frameCount) {
            let t = Double(i) / sampleRate
            let note = t < 0.105 ? 523.25 : 783.99
            let localT = t < 0.105 ? t : t - 0.105
            let envelope = min(1, localT * 110) * exp(-localT * 21) *
                           max(0, min(1, (0.23 - t) * 24))
            let wave = sin(2 * Double.pi * note * localT) +
                       0.13 * sin(2 * Double.pi * note * 2 * localT)
            audio[i] = Float(0.16 * wave * envelope)
        }
        player.scheduleBuffer(buffer, completionHandler: nil)
        if !player.isPlaying { player.play() }
    }
}

private struct ArcadeLobby: View {
    @StateObject private var library = ArcadeLibrary()
    @StateObject private var installer = GameReleaseInstaller()
    @State private var selection = "drift"
    @State private var showingOriginStory = false
    @State private var showingHighScores = false
    @State private var showingAddGame = false
    @State private var repositoryURL = ""
    @State private var repositoryError = ""
    @State private var discoveringRepository = false
    private var current: ArcadeGame? {
        library.games.first(where: { $0.id == selection }) ?? library.games.first
    }

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.045, blue: 0.09).ignoresSafeArea()
            Canvas { context, size in
                var path = Path()
                for x in stride(from: CGFloat(0), through: size.width, by: 48) {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                }
                for y in stride(from: CGFloat(0), through: size.height, by: 48) {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(path, with: .color(.white.opacity(0.025)))
            }
            .ignoresSafeArea().allowsHitTesting(false)
            ScrollView {
                VStack(alignment: .leading, spacing: 25) {
                    header
                    originBanner

                    if let game = current { featured(game) }

                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("THE ARCADE FLOOR")
                                .font(.system(size: 21, weight: .heavy, design: .monospaced))
                                .tracking(1.7)
                            Text("SELECT YOUR NEXT GAME")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.5)).tracking(2)
                        }
                        Spacer()
                        Button {
                            repositoryURL = ""
                            repositoryError = ""
                            showingAddGame = true
                        } label: {
                            Label("ADD GAME", systemImage: "plus.square")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                        }
                        .buttonStyle(.bordered).tint(.orange)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 18)], spacing: 18) {
                        ForEach(library.games) { game in
                            Button { ArcadeChime.shared.play(); selection = game.id } label: {
                                CabinetCard(game: game, selected: current?.id == game.id,
                                            managedInstalled: GameDistribution.installedURL(forGameID: game.id) != nil,
                                            localLinked: library.location(for: game) != nil,
                                            updateAvailable: installer.updateAvailable[game.id] != nil,
                                            downloadAvailable: installer.downloadAvailable[game.id] != nil,
                                            releaseLookup: installer.releaseLookup[game.id],
                                            checkingReleases: installer.checkingUpdates,
                                            busy: installer.isBusy(game.id))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack {
                        Text("FUN CITY ARCADE / REBUILT FOR MAC")
                        Spacer()
                        Text("\(library.games.count) CABINETS")
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.38)).tracking(1.3)
                }
                .padding(30)
                .frame(maxWidth: 1150)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $showingOriginStory) {
            FunCityOriginStoryView()
        }
        .sheet(isPresented: $showingHighScores) {
            FunCityHighScoresView()
        }
        .sheet(isPresented: $showingAddGame) { addGameSheet }
        .task {
            await installer.refreshAvailability(ids: library.games.map(\.id))
        }
        .confirmationDialog(
            "Quit \(installer.quitPrompt?.appName ?? "Game") and install update?",
            isPresented: Binding(
                get: { installer.quitPrompt != nil },
                set: { if !$0 { installer.quitPrompt = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Quit Game & Install Update") {
                installer.quitGameAndRetryInstall()
            }
            Button("Cancel", role: .cancel) { installer.quitPrompt = nil }
        } message: {
            Text("Fun City will request a normal quit, wait for the game to close, and resume installation. Save your current game before continuing. It will never force quit.")
        }
        .alert("FUN CITY", isPresented: Binding(
            get: { library.message != nil || installer.notice != nil },
            set: { if !$0 { library.message = nil; installer.notice = nil } }
        )) {
            Button("OK", role: .cancel) { library.message = nil; installer.notice = nil }
        } message: {
            Text(library.message ?? installer.notice ?? "")
        }
    }

    private var addGameSheet: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("ADD GAME").font(.title2.bold())
            Text("Official game catalog").font(.headline)
            Text("Choose a cabinet already included in FunCity.").foregroundStyle(.secondary)
            ForEach(ArcadeGame.featured) { game in
                Button(game.title) { selection = game.id; showingAddGame = false }
                    .buttonStyle(.borderless)
            }
            Divider()
            Text("Add from GitHub").font(.headline)
            Text("Enter an official peter-dietrich/vector-* repository URL. FunCity checks for a compatible release; installation and signature verification require a separate Download Game action.").font(.caption).foregroundStyle(.secondary)
            TextField("https://github.com/peter-dietrich/vector-keys",text:$repositoryURL).textFieldStyle(.roundedBorder)
            if !repositoryError.isEmpty { Text(repositoryError).font(.caption).foregroundStyle(.orange) }
            HStack {
                Button("Cancel") { showingAddGame = false }.disabled(discoveringRepository)
                Spacer()
                if discoveringRepository { ProgressView().controlSize(.small) }
                Button("Check & Add") {
                    discoveringRepository = true; repositoryError = ""
                    Task {
                        defer { discoveringRepository = false }
                        do {
                            let entry = try await installer.discoverRepository(repositoryURL)
                            selection = library.addRepository(id:entry.id,spec:entry.spec)
                            showingAddGame = false
                        } catch { repositoryError = error.localizedDescription }
                    }
                }.buttonStyle(.borderedProminent).disabled(discoveringRepository || repositoryURL.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width:530)
    }

    private static var launcherVersionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        #if DEBUG || FUNCITY_DEVELOPMENT
        return "v\(version) (\(build)) DEV"
        #else
        return "v\(version) (\(build))"
        #endif
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("FUN CITY ARCADE")
                        .font(.system(size: 34, weight: .black, design: .rounded))
                        .tracking(3)
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .shadow(color: .pink.opacity(0.9), radius: 16)
                        .accessibilityHint("Welcome to Fun City Arcade")
                    Text(Self.launcherVersionLabel)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                        .fixedSize(horizontal: true, vertical: false)
                }
                Text("Every Great Adventure Started With a Quarter.")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button {
                showingHighScores = true
            } label: {
                Label("HIGH SCORES", systemImage: "trophy")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .background(Color.orange.opacity(0.075), in: Capsule())
                    .overlay(Capsule().stroke(Color.orange.opacity(0.36)))
            }
            .buttonStyle(.plain)
            .help("Personal bests across all seven Fun City arcade games")
        }
    }

    private var originBanner: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("They said arcades would ruin our eyesight, empty our pockets, corrupt our youth, and turn us into video-game addicts.")
                .font(.system(size: 12, weight: .medium))
                .lineSpacing(0)
                .foregroundStyle(.white.opacity(0.81))
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .center, spacing: 10) {
                Text("Forty-five years later, we're still playing. Only now, we're building the games.")
                    .font(.system(size: 12, weight: .semibold))
                    .lineSpacing(0)
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    showingOriginStory = true
                } label: {
                    Label("READ OUR STORY", systemImage: "arrow.up.right")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .buttonStyle(.bordered)
                .tint(.orange)
            }
            Text("INSERT QUARTER  ·  IGNORE THE GROWN-UPS  ·  SAVE THE UNIVERSE")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(1.3)
                .foregroundStyle(.orange.opacity(0.84))
                .padding(.top, 5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.09, blue: 0.12),
                    Color(red: 0.08, green: 0.085, blue: 0.15)
                ], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.orange.opacity(0.27)))
    }

    private func featured(_ game: ArcadeGame) -> some View {
        HStack(spacing: 22) {
            CabinetArt(kind: game.artwork, accent: game.accent)
                .frame(width: 300, height: 210)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 10) {
                featuredDetails(game)
                Spacer(minLength: 0)
                featuredActions(game)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 246)
        .background(Color(red: 0.07, green: 0.08, blue: 0.15), in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(game.accent.opacity(0.27)))
    }

    private func featuredDetails(_ game: ArcadeGame) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            featuredTitle(game)
            featuredInstalledVersion(game)
            featuredLaunchTarget(game)
            featuredUpdateStatus(game)
        }
    }

    private func featuredTitle(_ game: ArcadeGame) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("NOW SELECTED  //  CABINET")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .tracking(2).foregroundStyle(game.accent)
            Text(game.title)
                .font(.system(size: 30, weight: .black, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(game.description)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.62))
        }
    }

    @ViewBuilder
    private func featuredInstalledVersion(_ game: ArcadeGame) -> some View {
        if let version = installer.installedReleaseLabel(game.id) {
            Label(version, systemImage: "checkmark.seal.fill")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.green)
        }
    }

    private func launchTargetText(for game: ArcadeGame) -> String? {
        guard let selectedApp = library.location(for: game) else { return nil }
        let bundle = Bundle(url: selectedApp)
        let version = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        return "PLAY TARGET: " + selectedApp.path + "  •  v" + version + " (" + build + ")"
    }

    @ViewBuilder
    private func featuredLaunchTarget(_ game: ArcadeGame) -> some View {
        if let target = launchTargetText(for: game) {
            Text(target)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(.cyan.opacity(0.8))
                .lineLimit(2)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func featuredUpdateStatus(_ game: ArcadeGame) -> some View {
        if let tag = installer.updateAvailable[game.id] {
            Label("UPDATE AVAILABLE: " + tag, systemImage: "arrow.down.circle.fill")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.orange)
        } else if installer.downloadAvailable[game.id] != nil,
                  GameDistribution.installedURL(forGameID: game.id) == nil {
            Label("DOWNLOAD AVAILABLE", systemImage: "icloud.and.arrow.down")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.cyan)
        }
    }

    private func featuredActions(_ game: ArcadeGame) -> some View {
                HStack(spacing: 10) {
                    Button {
                        ArcadeChime.shared.play()
                        library.play(game)
                    } label: {
                        Label("PLAY NOW", systemImage: "play.fill")
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .padding(.horizontal, 15).padding(.vertical, 10)
                            .foregroundStyle(.black)
                            .background(game.accent, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: [])
                    if GameDistribution.forGame(game.id) != nil {
                        Button {
                            installer.checkOrInstall(game.id)
                        } label: {
                            Label(installer.actionLabel(
                                for: game.id,
                                hasApp: library.location(for: game) != nil
                            ), systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                        .disabled(installer.isBusy(game.id))
                        .help("Download an official release from this game's GitHub repository; verify its checksum and install it locally")
                    }
                    if !game.builtIn {
                        Button(role: .destructive) {
                            library.remove(game)
                            selection = "drift"
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .help("Remove cabinet, not the app itself")
                    }
                }
    }

}

private struct CabinetCard: View {
    let game: ArcadeGame
    let selected: Bool
    let managedInstalled: Bool
    let localLinked: Bool
    let updateAvailable: Bool
    let downloadAvailable: Bool
    let releaseLookup: GameReleaseLookupState?
    let checkingReleases: Bool
    let busy: Bool

    private var cabinetStatus: (title: String, symbol: String, color: Color) {
        if busy {
            return ("INSTALL / CHECK IN PROGRESS", "arrow.triangle.2.circlepath", .cyan)
        }
        // An actionable update always outranks ordinary playability.
        if updateAvailable {
            return ("UPDATE AVAILABLE", "arrow.up.circle.fill", .orange)
        }
        // Xcode-linked applications remain playable but are not a
        // verified managed Fun City installation.
        if managedInstalled {
            return ("READY TO LAUNCH", "checkmark.circle.fill", .green)
        }
        if downloadAvailable {
            return ("DOWNLOAD AVAILABLE", "arrow.down.circle.fill", .cyan)
        }
        if localLinked {
            return ("LOCAL BUILD LINKED", "link", .gray)
        }
        if checkingReleases && releaseLookup == nil {
            return ("CHECKING RELEASE", "arrow.triangle.2.circlepath", .gray)
        }
        switch releaseLookup {
        case .notPublished:
            return ("RELEASE PENDING", "clock", .orange)
        case .unavailable, .none:
            return ("CHECK RELEASE", "questionmark.circle", .gray)
        case .published:
            // Defensive fallback: a published game without a local app
            // should always offer an install, even after a state refresh.
            return ("DOWNLOAD AVAILABLE", "arrow.down.circle.fill", .cyan)
        }
    }

    var body: some View {
        let state = cabinetStatus
        VStack(alignment: .leading, spacing: 12) {
            CabinetArt(kind: game.artwork, accent: game.accent)
                .frame(height: 125)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(game.title)
                        .font(.system(size: 17, weight: .heavy, design: .monospaced))
                    Text(game.tagline)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? game.accent : .gray)
            }
            Label(state.title, systemImage: state.symbol)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(state.color)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.075, green: 0.088, blue: 0.15), in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15)
            .stroke(selected ? game.accent : .white.opacity(0.12), lineWidth: selected ? 2 : 1))
    }
}

private struct CabinetArt: View {
    let kind: String
    let accent: Color
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [accent.opacity(0.19), Color(red: 0.02, green: 0.03, blue: 0.08), .black]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            let cx = size.width / 2, cy = size.height / 2
            if kind == "keys" {
                let w = size.width * 0.105
                let h = size.height * 0.17
                for row in 0..<3 {
                    for col in 0..<6 {
                        let x = size.width * 0.13 + CGFloat(col) * w * 1.14 + CGFloat(row) * w * 0.13
                        let y = size.height * 0.14 + CGFloat(row) * h * 1.15
                        let key = Path(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerRadius:3)
                        let highlighted = row == 1 && col == 2
                        if highlighted { context.fill(key,with:.color(accent.opacity(0.32))) }
                        context.stroke(key,with:.color(accent.opacity(highlighted ? 1 : 0.55)),lineWidth:highlighted ? 2 : 1)
                    }
                }
                let space = Path(roundedRect:CGRect(x:size.width*0.31,y:size.height*0.76,width:size.width*0.38,height:h*0.65),cornerRadius:3)
                context.stroke(space,with:.color(accent),lineWidth:1.5)
            } else if kind == "aces" {
                // Original top-down fighter silhouettes; no licensed aircraft art.
                for i in 0..<5 {
                    let x = size.width * CGFloat(0.12 + Double(i) * 0.18)
                    var contour = Path()
                    contour.move(to: CGPoint(x: x, y: 0))
                    contour.addLine(to: CGPoint(x: x - 18, y: size.height))
                    context.stroke(contour, with: .color(.white.opacity(0.07)), lineWidth: 1)
                }
                let formations: [(CGFloat, CGFloat, CGFloat, Double)] = [
                    (0.50, 0.57, 1.0, 0),
                    (0.20, 0.24, 0.48, -0.28),
                    (0.78, 0.29, 0.43, 0.25)
                ]
                for (i, aircraft) in formations.enumerated() {
                    let (px, py, scale, angle) = aircraft
                    let x = size.width * px
                    let y = size.height * py
                    var outline = Path()
                    let points: [(CGFloat, CGFloat)] = [
                        (0, -37), (-6, -16), (-33, -7), (-33, 2),
                        (-6, 4), (-6, 22), (-14, 29), (-14, 34),
                        (0, 29), (14, 34), (14, 29), (6, 22),
                        (6, 4), (33, 2), (33, -7), (6, -16)
                    ]
                    for (j, point) in points.enumerated() {
                        let qx = point.0 * scale
                        let qy = point.1 * scale
                        let rotated = CGPoint(
                            x: x + qx * CGFloat(cos(angle)) - qy * CGFloat(sin(angle)),
                            y: y + qx * CGFloat(sin(angle)) + qy * CGFloat(cos(angle))
                        )
                        if j == 0 { outline.move(to: rotated) }
                        else { outline.addLine(to: rotated) }
                    }
                    outline.closeSubpath()
                    context.stroke(outline,
                                   with: .color(i == 0 ? accent : .orange.opacity(0.82)),
                                   lineWidth: i == 0 ? 2.4 : 1.6)
                    if i == 0 {
                        var guns = Path()
                        guns.move(to: CGPoint(x: x - 25, y: y - 12))
                        guns.addLine(to: CGPoint(x: x - 25, y: y - 42))
                        guns.move(to: CGPoint(x: x + 25, y: y - 12))
                        guns.addLine(to: CGPoint(x: x + 25, y: y - 42))
                        context.stroke(guns, with: .color(.yellow.opacity(0.85)), lineWidth: 1.5)
                    }
                }
            } else if kind == "soar" {
                for i in 0..<3 {
                    let px = size.width * CGFloat(0.15 + Double(i) * 0.27)
                    let py = size.height * CGFloat(0.24 + Double(i % 2) * 0.39)
                    var platform = Path()
                    platform.move(to: CGPoint(x: px, y: py))
                    platform.addLine(to: CGPoint(x: px + size.width * 0.21, y: py))
                    context.stroke(platform, with: .color(accent.opacity(0.5)), lineWidth: 2)
                }
                for i in 0..<3 {
                    let x = size.width * CGFloat(0.24 + Double(i) * 0.26)
                    let y = size.height * CGFloat(i == 1 ? 0.60 : 0.34)
                    let dir: CGFloat = i == 1 ? -1 : 1
                    var wing = Path()
                    wing.move(to: CGPoint(x: x - 27, y: y + 15))
                    wing.addLine(to: CGPoint(x: x - 9, y: y))
                    wing.addLine(to: CGPoint(x: x + 8, y: y))
                    wing.addLine(to: CGPoint(x: x + 27, y: y + 15))
                    context.stroke(wing, with: .color(i == 1 ? .orange : accent), lineWidth: 2.6)
                    var hull = Path()
                    hull.move(to: CGPoint(x: x - 9, y: y))
                    hull.addLine(to: CGPoint(x: x + 13 * dir, y: y - 6))
                    hull.addLine(to: CGPoint(x: x, y: y - 18))
                    hull.closeSubpath()
                    context.stroke(hull, with: .color(i == 1 ? .orange : .white), lineWidth: 2.2)
                }
            } else if kind == "barrage" {
                let ground = size.height * 0.81
                var line = Path()
                line.move(to: CGPoint(x: 0, y: ground))
                line.addLine(to: CGPoint(x: size.width, y: ground))
                context.stroke(line, with: .color(.cyan), lineWidth: 2)
                for i in 0..<6 {
                    let x = size.width * (0.14 + CGFloat(i) * 0.145)
                    context.stroke(Path(CGRect(x: x-9, y: ground-23, width: 18, height: 23)), with: .color(.cyan), lineWidth: 1.5)
                }
                for i in 0..<4 {
                    var trail = Path()
                    trail.move(to: CGPoint(x: size.width * CGFloat(0.08 + Double(i) * 0.27), y: 0))
                    trail.addLine(to: CGPoint(x: size.width * CGFloat(0.20 + Double(i) * 0.18), y: size.height * 0.46))
                    context.stroke(trail, with: .color(i.isMultiple(of: 2) ? .orange : .red), lineWidth: 1.7)
                }
                let radius = min(size.width, size.height) * 0.14
                context.stroke(Path(ellipseIn: CGRect(x: cx-radius, y: cy-radius, width: 2*radius, height: 2*radius)), with: .color(.white), lineWidth: 3)
            } else if kind == "swarm" {
                for row in 0..<3 {
                    for column in 0..<8 {
                        let x = size.width * (0.16 + CGFloat(column) * 0.095)
                        let y = size.height * (0.2 + CGFloat(row) * 0.18)
                        var invader = Path()
                        invader.move(to: CGPoint(x: x, y: y - 9))
                        invader.addLine(to: CGPoint(x: x - 11, y: y + 5))
                        invader.addLine(to: CGPoint(x: x - 4, y: y + 3))
                        invader.addLine(to: CGPoint(x: x + 4, y: y + 3))
                        invader.addLine(to: CGPoint(x: x + 11, y: y + 5))
                        invader.closeSubpath()
                        context.stroke(invader, with: .color(row == 0 ? .orange : accent), lineWidth: 1.8)
                    }
                }
                var fighter = Path()
                fighter.move(to: CGPoint(x: cx, y: size.height * 0.68))
                fighter.addLine(to: CGPoint(x: cx - 18, y: size.height * 0.84))
                fighter.addLine(to: CGPoint(x: cx, y: size.height * 0.78))
                fighter.addLine(to: CGPoint(x: cx + 18, y: size.height * 0.84))
                fighter.closeSubpath()
                context.stroke(fighter, with: .color(.cyan), lineWidth: 2.5)
            } else if kind == "space" {
                for i in 0..<50 {
                    let x = CGFloat((i * 137 + 31) % 983) / 983 * size.width
                    let y = CGFloat((i * 181 + 43) % 997) / 997 * size.height
                    let r: CGFloat = i.isMultiple(of: 7) ? 1.5 : 0.7
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2*r, height: 2*r)),
                                 with: .color(.white.opacity(0.5)))
                }
                var ship = Path()
                ship.move(to: CGPoint(x: cx, y: cy - 43))
                ship.addLine(to: CGPoint(x: cx - 26, y: cy + 28))
                ship.addLine(to: CGPoint(x: cx, y: cy + 14))
                ship.addLine(to: CGPoint(x: cx + 26, y: cy + 28))
                ship.closeSubpath()
                context.stroke(ship, with: .color(.white), lineWidth: 2.4)
                for (x, y, r) in [(0.2, 0.68, 23.0), (0.79, 0.28, 33.0), (0.72, 0.79, 13.0)] {
                    context.stroke(Path(ellipseIn: CGRect(x: size.width*x, y: size.height*y,
                                                          width: r, height: r)),
                                   with: .color(accent.opacity(0.8)), lineWidth: 2)
                }
            } else if kind == "tank" {
                let horizon = size.height * 0.48
                var grid = Path()
                for i in 0..<10 {
                    grid.move(to: CGPoint(x: cx, y: horizon))
                    grid.addLine(to: CGPoint(x: size.width * CGFloat(i) / 9, y: size.height))
                }
                for fraction in [0.1, 0.22, 0.43, 0.72, 1.0] {
                    let y = horizon + (size.height - horizon) * fraction
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(grid, with: .color(accent.opacity(0.35)), lineWidth: 1)
                var mountain = Path()
                mountain.move(to: CGPoint(x: 0, y: horizon))
                mountain.addLine(to: CGPoint(x: size.width * 0.22, y: horizon - 40))
                mountain.addLine(to: CGPoint(x: size.width * 0.4, y: horizon - 7))
                mountain.addLine(to: CGPoint(x: size.width * 0.65, y: horizon - 30))
                mountain.addLine(to: CGPoint(x: size.width, y: horizon - 9))
                context.stroke(mountain, with: .color(accent), lineWidth: 2)
                var tank = Path()
                tank.move(to: CGPoint(x: cx - 28, y: horizon + 23))
                tank.addLine(to: CGPoint(x: cx + 28, y: horizon + 23))
                tank.addLine(to: CGPoint(x: cx + 19, y: horizon + 6))
                tank.addLine(to: CGPoint(x: cx - 19, y: horizon + 6))
                tank.closeSubpath()
                tank.move(to: CGPoint(x: cx, y: horizon + 6))
                tank.addLine(to: CGPoint(x: cx, y: horizon - 35))
                context.stroke(tank, with: .color(accent), lineWidth: 2.5)
            } else if kind == "vortex" {
                let lanes = 14
                let outer = min(size.width * 0.40, size.height * 0.46)
                let inner = outer * 0.14
                let angle = { (i: Int) -> Double in
                    Double(i) * .pi * 2 / Double(lanes) - .pi / 2
                }
                let tubePoint = { (i: Int, depth: CGFloat) -> CGPoint in
                    let a = angle(i)
                    let r = inner + (outer - inner) * depth
                    return CGPoint(x: cx + CGFloat(cos(a)) * r,
                                   y: cy + CGFloat(sin(a)) * r)
                }
                for ring in 0..<6 {
                    let depth = CGFloat(ring) / 5
                    var wire = Path()
                    for i in 0..<lanes {
                        let p = tubePoint(i, depth)
                        if i == 0 { wire.move(to: p) } else { wire.addLine(to: p) }
                    }
                    wire.closeSubpath()
                    context.stroke(wire, with: .color(accent.opacity(0.28 + Double(ring) * 0.11)),
                                   lineWidth: ring == 5 ? 2.2 : 1)
                }
                for i in 0..<lanes {
                    var spoke = Path()
                    spoke.move(to: tubePoint(i, 0))
                    spoke.addLine(to: tubePoint(i, 1))
                    context.stroke(spoke, with: .color(Color.cyan.opacity(0.42)), lineWidth: 1)
                }
                let ship = [tubePoint(0, 0.92), tubePoint(0, 1.1),
                            tubePoint(1, 1.1), tubePoint(1, 0.92)]
                var hull = Path()
                hull.move(to: ship[0])
                for p in ship.dropFirst() { hull.addLine(to: p) }
                hull.closeSubpath()
                context.stroke(hull, with: .color(.white), lineWidth: 2.5)
                let enemy = tubePoint(6, 0.63)
                context.stroke(Path(ellipseIn: CGRect(x: enemy.x - 9, y: enemy.y - 9,
                                                       width: 18, height: 18)),
                               with: .color(.yellow), lineWidth: 2.5)
            } else {
                for i in 0..<5 {
                    let radius = CGFloat(18 + i * 20)
                    context.stroke(Path(roundedRect: CGRect(x: cx-radius, y: cy-radius,
                                                             width: radius*2, height: radius*2),
                                        cornerRadius: 8),
                                   with: .color(accent.opacity(0.9-Double(i)*0.15)), lineWidth: 2)
                }
                context.draw(Text("NEW GAME").font(.system(size: 18, weight: .black, design: .monospaced))
                    .foregroundColor(accent), at: CGPoint(x: cx, y: cy))
            }
        }
        .accessibilityHidden(true)
    }
}
