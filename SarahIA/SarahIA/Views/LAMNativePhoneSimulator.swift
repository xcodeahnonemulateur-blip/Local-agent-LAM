import Foundation
import SwiftUI
import AVFoundation

// State and deterministic operations for the Studio simulator. No device APIs here.
enum LAMSimApp: String, CaseIterable, Identifiable, Codable {
    case music, appstore, settings, camera, maps, galerie, wallet, intelligence
    case clock, phone, imessage, contacts, safari, shortcuts, youtube, instagram, game2048
    var id: String { rawValue }
    static let dock: [Self] = [.phone, .imessage, .contacts, .safari]
    static let extras: [Self] = [.youtube, .instagram, .game2048]
    static let stock = allCases.filter { !extras.contains($0) }
    var name: String {
        switch self {
        case .music: return "Musique"
        case .appstore: return "App Store"
        case .settings: return "Réglages"
        case .camera: return "Appareil photo"
        case .maps: return "Plans"
        case .galerie: return "Photos"
        case .wallet: return "Cartes"
        case .intelligence: return "Apple Intelligence"
        case .clock: return "Horloge"
        case .phone: return "Téléphone"
        case .imessage: return "Messages"
        case .contacts: return "Contacts"
        case .safari: return "Safari"
        case .shortcuts: return "Raccourcis"
        case .youtube: return "YouTube"
        case .instagram: return "Instagram"
        case .game2048: return "2048"
        }
    }
}

/// Port of the original site's bottom-bar release thresholds.
enum LAMSimHomeGesture: Equatable {
    case stay, home, recent
    static func release(upwardDistance: Double, appOpen: Bool, overlayOpen: Bool) -> Self {
        if overlayOpen { return upwardDistance > 30 ? .home : .stay }
        if appOpen { return upwardDistance >= 35 ? .home : .stay }
        return upwardDistance > 60 ? .recent : .stay
    }
}

struct LAMSimSnapshot: Codable, Equatable {
    var scene = 0
    var zoom = 1.0
    var flash = false
}

struct LAMSimContact: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var number: String
    static let demo = [
        Self(id: "camille", name: "Camille", number: "01 00 00 00 01"),
        Self(id: "alex", name: "Alex", number: "01 00 00 00 02"),
        Self(id: "noa", name: "Noa", number: "01 00 00 00 03")
    ]
}

struct LAMSimSettings: Codable, Equatable {
    var wifi = true
    var bluetooth = true
    var airplane = false
    var focus = false
    var flashlight = false
    var brightness = 0.8
    var volume = 0.5
    var wallpaper = 0
    var dark = false
    mutating func toggleAirplane() {
        airplane.toggle()
        wifi = !airplane
        bluetooth = !airplane
    }
}

struct LAMSimData: Codable, Equatable {
    var apps = LAMSimApp.stock
    var settings = LAMSimSettings()
    var contacts = LAMSimContact.demo
    var threads: [String: [String]] = [:]
    var recentCalls: [String] = []
    var photos: [LAMSimSnapshot] = []
    var bookmarks: [String] = []
    var activities: [String] = []
    var liked: Set<String> = []
    var savedPasses: Set<String> = []
    var alarms: [Date] = []
    var game = LAMSim2048()

    @discardableResult
    mutating func install(_ app: LAMSimApp) -> Bool {
        guard !apps.contains(app) else { return false }
        apps.append(app)
        note("\(app.name) est installé dans le simulateur.")
        return true
    }
    @discardableResult
    mutating func remove(_ app: LAMSimApp) -> Bool {
        guard LAMSimApp.extras.contains(app), apps.contains(app) else { return false }
        apps.removeAll { $0 == app }
        return true
    }
    mutating func note(_ text: String) {
        activities = Array(([text] + activities).prefix(18))
    }
    mutating func send(_ text: String, to id: String) {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, contacts.contains(where: { $0.id == id }) else { return }
        threads[id] = Array(((threads[id] ?? []) + [String(message.prefix(480))]).suffix(30))
        note("Message local ajouté.")
    }
    mutating func recordCall(_ value: String) {
        guard !value.isEmpty else { return }
        recentCalls = Array(([String(value.prefix(40))] + recentCalls).prefix(18))
        note("Appel simulé ajouté à Récents.")
    }
}

struct LAMSim2048: Codable, Equatable {
    enum Direction: CaseIterable { case left, right, up, down }
    var board = Array(repeating: 0, count: 16)
    var score = 0
    var won: Bool { board.contains(where: { $0 >= 2048 }) }
    var stuck: Bool {
        guard !board.contains(0) else { return false }
        return !Direction.allCases.contains(where: { shifted($0).board != board })
    }
    static func collapse(_ line: [Int]) -> (line: [Int], points: Int) {
        let packed = line.filter { $0 > 0 }
        var result: [Int] = [], points = 0, i = 0
        while i < packed.count {
            if i + 1 < packed.count && packed[i] == packed[i + 1] {
                let value = packed[i] + packed[i + 1]
                result.append(value); points += value; i += 2
            } else {
                result.append(packed[i]); i += 1
            }
        }
        return (result + Array(repeating: 0, count: line.count - result.count), points)
    }
    func shifted(_ direction: Direction) -> Self {
        guard board.count == 16 else { return Self() }
        var next = self
        for line in 0..<4 {
            var indices = (0..<4).map { offset -> Int in
                switch direction {
                case .left, .right: return 4 * line + offset
                case .up, .down: return 4 * offset + line
                }
            }
            if direction == .right || direction == .down { indices.reverse() }
            let result = Self.collapse(indices.map { board[$0] })
            for (index, value) in zip(indices, result.line) { next.board[index] = value }
            next.score += result.points
        }
        return next
    }
    mutating func move(_ direction: Direction) {
        let next = shifted(direction)
        guard next.board != board else { return }
        self = next
        spawn()
    }
    mutating func reset() { self = Self(); spawn(); spawn() }
    private mutating func spawn() {
        guard let index = board.indices.filter({ board[$0] == 0 }).randomElement() else { return }
        board[index] = Int.random(in: 0..<10) == 0 ? 4 : 2
    }
}

enum LAMSimLocalText {
    static func transform(_ input: String, mode: Int) -> String {
        let words = input.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return "" }
        switch mode {
        case 1:
            return input.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.prefix(8).map { "• " + $0 }.joined(separator: "\n")
        case 2:
            return "\(words.count) mot\(words.count == 1 ? "" : "s") · \(input.count) caractères"
        default:
            let cleaned = words.joined(separator: " ")
            let first = cleaned.prefix(1).uppercased() + String(cleaned.dropFirst())
            return first.last.map { ".!?…".contains($0) } == true ? first : first + "."
        }
    }
}


private extension LAMSimApp {
    var symbol: String {
        switch self {
        case .music: return "music.note"
        case .appstore: return "a.square"
        case .settings: return "gearshape.fill"
        case .camera: return "camera.fill"
        case .maps: return "map.fill"
        case .galerie: return "photo.on.rectangle"
        case .wallet: return "wallet.pass"
        case .intelligence: return "sparkles"
        case .clock: return "clock.fill"
        case .phone: return "phone.fill"
        case .imessage: return "bubble.left.fill"
        case .contacts: return "person.crop.circle.fill"
        case .safari: return "safari.fill"
        case .shortcuts: return "square.on.square"
        case .youtube: return "play.rectangle.fill"
        case .instagram: return "camera.aperture"
        case .game2048: return "square.grid.2x2.fill"
        }
    }
    var colors: [Color] {
        switch self {
        case .music, .youtube: return [.pink, .red]
        case .appstore, .safari: return [.cyan, .blue]
        case .settings, .contacts, .camera: return [.gray.opacity(0.7), .gray]
        case .maps: return [.green, .blue]
        case .galerie, .instagram: return [.pink, .orange]
        case .wallet, .clock: return [.gray, .black]
        case .intelligence, .shortcuts: return [.pink, .purple, .blue]
        case .phone, .imessage: return [.green.opacity(0.7), .green]
        case .game2048: return [.orange.opacity(0.7), .orange]
        }
    }
}

// Optional Studio content is an in-app prototype, not an installed iOS app.
struct LAMSimPrototype {
    let name: String
    let content: AnyView
}

@available(iOS 15.0, *)
struct LAMNativePhoneSimulator: View {
    var prototype: LAMSimPrototype? = nil
    var embedded = false
    var viewportZoom: CGFloat = 1
    var prototypeVisibility: Binding<Bool>? = nil
    private enum Pane: String { case home, control, activity, recent, lock }
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lam.studio.phone-simulator.v1") private var saved = Data()
    @State private var data = LAMSimData()
    @State private var pane = Pane.home
    @State private var app: LAMSimApp?
    @State private var standalonePrototypeOpen = false
    @State private var recent: [LAMSimApp] = []
    @GestureState private var homeDrag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editIcons = false
    @State private var loaded = false
    @State private var demoReset = false

    private var prototypeOpen: Bool {
        get { prototypeVisibility?.wrappedValue ?? standalonePrototypeOpen }
        nonmutating set {
            if let prototypeVisibility { prototypeVisibility.wrappedValue = newValue }
            else { standalonePrototypeOpen = newValue }
        }
    }

    var body: some View {
        Group {
            if embedded {
                fittedDevice
            } else {
                VStack(spacing: 0) {
                    simulatorToolbar
                    fittedDevice
                }
                .background(LAMInterfaceColors.background.ignoresSafeArea())
            }
        }
        .foregroundStyle(LAMInterfaceColors.ink)
        .onAppear {
            guard !loaded else { return }
            if let restored = try? JSONDecoder().decode(LAMSimData.self, from: saved) { data = restored }
            else { data.game.reset() }
            loaded = true
        }
        .onChange(of: data) { newValue in
            guard (try? JSONDecoder().decode(LAMSimData.self, from: saved)) != newValue else { return }
            if let encoded = try? JSONEncoder().encode(newValue) { saved = encoded }
        }
        .onChange(of: saved) { value in
            if let restored = try? JSONDecoder().decode(LAMSimData.self, from: value), restored != data {
                data = restored
            }
        }
        .onChange(of: prototypeOpen) { opened in
            guard opened else { return }
            app = nil
            pane = .home
            editIcons = false
        }
        .alert("Réinitialiser le simulateur ?", isPresented: $demoReset) {
            Button("Réinitialiser", role: .destructive) {
                data = LAMSimData(); data.game.reset(); recent = []; homeAction()
            }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Seules les données de démonstration seront effacées.") }
    }

    private var simulatorToolbar: some View {
        HStack(spacing: 12) {
                Button { dismiss() } label: { Label("Studio", systemImage: "chevron.left").font(.subheadline.bold()) }
                Spacer()
                VStack(spacing: 4) {
                    Text("Simulateur iPhone").font(.subheadline.bold())
                    Text("Données de démonstration").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button { open(.lock) } label: { Label("Verrouiller", systemImage: "lock") }
                    Button { demoReset = true } label: { Label("Réinitialiser la démo", systemImage: "arrow.counterclockwise") }
                } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                    .accessibilityLabel("Options du simulateur")
        }.padding(.horizontal, 16).padding(.vertical, 7)
    }

    private var fittedDevice: some View {
        GeometryReader { info in
            let ratio: CGFloat = 390 / 844
            let fitted = max(1, min(info.size.width - 22, (info.size.height - 15) * ratio))
            let width = fitted * min(max(viewportZoom, 0.65), 1)
            device(scale: width / 390).frame(width: 390, height: 844)
                .scaleEffect(width / 390)
                .frame(width: width, height: width / ratio)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("lam.sim.phone")
        }
    }

    private func device(scale: CGFloat) -> some View {
        VStack(spacing: 0) {
            statusBar
            if isAppVisible {
                ZStack {
                    if homeDrag > 0 && !reduceMotion {
                        home.allowsHitTesting(false).accessibilityHidden(true)
                    }
                    activeContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(uiColor: .systemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: homeDrag > 0 && !reduceMotion ? 38 : 0))
                        .scaleEffect(reduceMotion ? 1 : max(0.75, 1 - homeDrag * 0.0008), anchor: .bottom)
                        .offset(y: reduceMotion ? 0 : -homeDrag)
                }.clipped()
            } else {
                systemPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .offset(y: pane == .home && !reduceMotion ? -homeDrag * 0.4 : 0)
                    .clipped()
            }
            bottom(scale: scale)
        }
        .foregroundStyle(textColor)
        .background(wallpaper)
        .overlay {
            if data.settings.brightness < 0.8 {
                Color.black.opacity((0.8 - data.settings.brightness) * 0.5).allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 50))
        .padding(7).background(Color(red: 0.12, green: 0.10, blue: 0.15), in: RoundedRectangle(cornerRadius: 57))
        .frame(width: 390, height: 844)
        .shadow(color: .black.opacity(0.24), radius: 16, y: 7)
        .environment(\.colorScheme, data.settings.dark ? .dark : .light)
    }

    @ViewBuilder private var activeContent: some View {
        if prototypeOpen, let prototype {
            prototype.content
                .accessibilityIdentifier("lam.sim.prototype.content")
        } else if let app {
            LAMSimAppHost(app: app, data: $data, open: openApp).id(app)
        }
    }

    private var isAppVisible: Bool { app != nil || prototypeOpen }

    private var textColor: Color {
        isAppVisible ? Color(uiColor: .label) : .white
    }
    private var wallpaper: some View {
        let options: [[Color]] = [[.indigo, .purple, .pink], [.blue, .cyan, .indigo], [.pink, .orange, .purple]]
        let colors = options[min(max(0, data.settings.wallpaper), options.count - 1)]
        return ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color.white.opacity(0.15)).frame(width: 360).offset(x: 125, y: -160)
            Circle().fill(Color.black.opacity(0.17)).frame(width: 430).offset(x: -158, y: 200)
        }
    }

    private var statusBar: some View {
        HStack {
            Button { open(.activity) } label: {
                TimelineView(.periodic(from: .now, by: 30)) { tick in
                    Text(tick.date, style: .time).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                }.padding(.vertical, 6)
            }.accessibilityLabel("Centre de notifications").accessibilityIdentifier("lam.sim.notifications")
            Spacer()
            Button { open(.recent) } label: {
                Capsule().fill(Color.black).frame(width: 103, height: 29)
                    .overlay(alignment: .trailing) { Circle().fill(Color.white.opacity(0.12)).frame(width: 7).padding(7) }
            }.accessibilityLabel("Applications récentes")
            Spacer()
            Button { open(.control) } label: {
                HStack(spacing: 4) {
                    if data.settings.airplane { Image(systemName: "airplane") }
                    else { Image(systemName: "cellularbars") }
                    if data.settings.wifi { Image(systemName: "wifi") }
                    Image(systemName: "battery.100")
                }.font(.system(size: 13, weight: .semibold)).padding(.vertical, 7)
            }.accessibilityLabel("Centre de contrôle").accessibilityIdentifier("lam.sim.controls")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 23).padding(.top, 9).frame(height: 52)
        .background(isAppVisible ? Color(uiColor: .systemBackground) : Color.clear)
        .gesture(DragGesture(minimumDistance: 24).onEnded {
            if $0.translation.height > 15 { open($0.startLocation.x > 190 ? .control : .activity) }
        })
    }

    @ViewBuilder private var systemPane: some View {
        switch pane {
        case .home: home
        case .control: controls
        case .activity: notifications
        case .recent: switcher
        case .lock: lockScreen
        }
    }

    /// Match the confirmed Web simulator's home rhythm without running Web code.
    private var home: some View {
        VStack(spacing: 0) {
            homeClock
                .padding(.horizontal, 20)
                .padding(.top, 3)
                .padding(.bottom, 18)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(62), spacing: 18), count: 4), spacing: 22) {
                    if let prototype {
                        prototypeIcon(prototype)
                    }
                    ForEach(data.apps.filter { !LAMSimApp.dock.contains($0) }) { item in
                        VStack(spacing: 4) {
                            iconButton(item)
                            Text(item.name).font(.system(size: 10, weight: .medium))
                                .lineLimit(1).minimumScaleFactor(0.65)
                        }
                    }
                }.frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
            }
            homeDock.padding(.horizontal, 8).padding(.bottom, 8)
        }
        .background(homeGrid)
        .contextMenu {
            Button { editIcons.toggle() } label: {
                Label(editIcons ? "Terminer le rangement" : "Ranger les apps", systemImage: "square.grid.2x2")
            }
        }
    }

    private var homeClock: some View {
        TimelineView(.periodic(from: .now, by: 15)) { tick in
            Text(tick.date, style: .time)
                .font(.system(size: 40, weight: .semibold))
                .monospacedDigit()
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 80)
        .background(.white.opacity(0.20), in: RoundedRectangle(cornerRadius: 20))
        .accessibilityIdentifier("lam.sim.home.clock")
    }

    private var homeGrid: some View {
        Canvas { context, size in
            var grid = Path()
            for x in stride(from: CGFloat.zero, through: size.width, by: 24) {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: CGFloat.zero, through: size.height, by: 24) {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(.white.opacity(0.035)), lineWidth: 0.5)
        }.allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var homeDock: some View {
        HStack(spacing: 18) {
            ForEach(LAMSimApp.dock) { iconButton($0) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 95)
        .background(.white.opacity(0.25), in: RoundedRectangle(cornerRadius: 35))
        .overlay {
            RoundedRectangle(cornerRadius: 35).strokeBorder(.white.opacity(0.26), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .accessibilityIdentifier("lam.sim.home.dock")
    }

    private func prototypeIcon(_ prototype: LAMSimPrototype) -> some View {
        Button {
            app = nil
            prototypeOpen = true
            pane = .home
            editIcons = false
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "square.on.square")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 62, height: 62)
                    .background(LinearGradient(colors: [.purple, .indigo], startPoint: .topLeading,
                                               endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 14))
                Text(prototype.name)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
         .accessibilityLabel(prototype.name)
         .accessibilityIdentifier("lam.sim.prototype.icon")
    }

    private func iconButton(_ item: LAMSimApp) -> some View {
        Button {
            if editIcons, LAMSimApp.extras.contains(item) { data.remove(item) }
            else { openApp(item) }
        } label: {
            icon(item, edge: 62).overlay(alignment: .topLeading) {
                if editIcons && LAMSimApp.extras.contains(item) {
                    Image(systemName: "minus.circle.fill").font(.system(size: 15)).foregroundStyle(.white, .black)
                }
            }
        }.buttonStyle(.plain).accessibilityLabel(item.name).accessibilityIdentifier("lam.sim.app.\(item.rawValue)")
         .contextMenu {
             Button { openApp(item) } label: { Label("Ouvrir", systemImage: "arrow.up.right") }
             if LAMSimApp.extras.contains(item) {
                 Button(role: .destructive) { data.remove(item) } label: { Label("Supprimer du simulateur", systemImage: "trash") }
             }
         }
    }

    private func icon(_ item: LAMSimApp, edge: CGFloat) -> some View {
        Image(systemName: item.symbol).font(.system(size: edge * 0.45, weight: .semibold))
            .foregroundStyle(.white).frame(width: edge, height: edge)
            .background(LinearGradient(colors: item.colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: edge * 0.22))
    }

    private func bottom(scale: CGFloat) -> some View {
        Capsule().fill(textColor)
            .frame(width: 135, height: 5)
            .frame(width: 149, height: 30, alignment: .bottom)
            .padding(.bottom, 8)
            .contentShape(Rectangle())
            // The website measures physical viewport points, not the zoomed drawing.
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .updating($homeDrag) { value, distance, _ in
                    distance = max(0, -value.translation.height) / max(scale, 0.01)
                }
                .onEnded { value in
                    let action = LAMSimHomeGesture.release(
                        upwardDistance: Double(-value.translation.height),
                        appOpen: isAppVisible, overlayOpen: pane != .home
                    )
                    switch action {
                    case .stay: break
                    case .home: homeAction()
                    case .recent: open(.recent)
                    }
                })
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Accueil du simulateur")
            .accessibilityHint("Glisser vers le haut")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { homeAction() }
            .accessibilityIdentifier("lam.sim.home")
            .background(isAppVisible ? Color(uiColor: .systemBackground) : Color.clear)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 15) {
            systemTitle("Centre de contrôle", subtitle: "Ces commandes n’affectent que le simulateur.")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                control("Wi-Fi", "wifi", data.settings.wifi) { data.settings.wifi.toggle() }
                control("Bluetooth", "antenna.radiowaves.left.and.right", data.settings.bluetooth) { data.settings.bluetooth.toggle() }
                control("Avion", "airplane", data.settings.airplane) { data.settings.toggleAirplane() }
                control("Concentration", "moon.fill", data.settings.focus) { data.settings.focus.toggle() }
                control("Lampe", "flashlight.on.fill", data.settings.flashlight) { data.settings.flashlight.toggle() }
                control("Mode sombre", "circle.lefthalf.filled", data.settings.dark) { data.settings.dark.toggle() }
            }
            VStack(alignment: .leading, spacing: 4) {
                Label("Luminosité", systemImage: "sun.max.fill")
                Slider(value: $data.settings.brightness, in: 0.12...1).tint(.white).accessibilityLabel("Luminosité simulée")
                Label("Volume", systemImage: "speaker.wave.2.fill")
                Slider(value: $data.settings.volume).tint(.white).accessibilityLabel("Volume simulé")
            }.padding(13).background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 16))
            Spacer()
        }.padding(17)
    }

    private func control(_ title: String, _ symbol: String, _ active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.subheadline.bold())
                Text(active ? "Activé" : "Désactivé").font(.caption)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(active ? Color.blue.opacity(0.76) : .black.opacity(0.24), in: RoundedRectangle(cornerRadius: 13))
        }.buttonStyle(.plain)
    }

    private var notifications: some View {
        VStack(alignment: .leading, spacing: 12) {
            systemTitle("Notifications", subtitle: "Activité de démonstration")
            if data.settings.focus { Label("Concentration est activé", systemImage: "moon.fill").font(.caption.bold()) }
            if data.activities.isEmpty { Text("Aucune notification.").font(.subheadline) }
            ScrollView {
                ForEach(Array(data.activities.enumerated()), id: \.offset) { _, value in
                    Label(value, systemImage: "bell.fill").font(.subheadline)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            if !data.activities.isEmpty {
                Button("Tout effacer") { data.activities = [] }.buttonStyle(.bordered).tint(.white)
            }
        }.padding(17)
    }

    private var switcher: some View {
        VStack(alignment: .leading, spacing: 15) {
            systemTitle("Apps récentes", subtitle: "Reprends une application ou ferme-la.")
            if recent.isEmpty { Text("Aucune application ouverte.").font(.subheadline) }
            ScrollView {
                ForEach(recent) { item in
                    HStack(spacing: 12) {
                        Button { openApp(item) } label: {
                            HStack { icon(item, edge: 38); Text(item.name).font(.headline); Spacer() }
                        }.buttonStyle(.plain)
                        Button { recent.removeAll { $0 == item } } label: {
                            Image(systemName: "xmark.circle.fill").font(.title3)
                        }.accessibilityLabel("Fermer \(item.name)")
                    }.padding(10).background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 14))
                }
            }
            if let app = pausedApp {
                Button("Revenir à \(app.name)") { openApp(app) }.buttonStyle(.bordered).tint(.white)
            }
        }.padding(17)
    }
    private var pausedApp: LAMSimApp? { recent.first }

    private var lockScreen: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.fill").padding(.top, 22)
            Text(Date(), style: .date).font(.headline)
            Text(Date(), style: .time).font(.system(size: 67, weight: .light)).lineLimit(1)
            Spacer()
            Button("Déverrouiller"){ homeAction() }.buttonStyle(.borderedProminent).tint(.indigo)
            Text("Verrouillage simulé").font(.caption2)
        }.padding(.bottom, 25)
    }

    private func systemTitle(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.72)
            Text(subtitle).font(.footnote)
        }
    }

    private func openApp(_ next: LAMSimApp) {
        guard data.apps.contains(next) else { return }
        recent.removeAll { $0 == next }; recent.insert(next, at: 0)
        prototypeOpen = false
        app = next; pane = .home; editIcons = false
    }
    private func open(_ next: Pane) {
        app = nil; prototypeOpen = false; pane = next; editIcons = false
    }
    private func homeAction() { open(.home) }
}

@available(iOS 15.0, *)
private struct LAMSimAppHost: View {
    let app: LAMSimApp
    @Binding var data: LAMSimData
    var open: (LAMSimApp) -> Void
    @State private var area = 0
    @State private var marketItem: LAMSimApp?
    @State private var selectedContact: LAMSimContact?
    @State private var entry = ""
    @State private var secondary = ""
    @State private var result = ""
    @State private var activeCall: String?
    @State private var selection = 0
    @State private var cameraScene = LAMSimSnapshot()
    @State private var selectedPhoto: Int?
    @State private var recording = false
    @State private var playing = false
    @State private var alarm = Date()
    @State private var started: Date?
    @State private var accumulated = 0.0
    @State private var timerDuration = 60.0
    @State private var deadline: Date?
    @State private var music = LAMSimMusic()
    @State private var visited = "Studio"
    @State private var history = ["Studio"]
    @State private var historyIndex = 0
    @State private var mediaPosition = 0.0
    @State private var mediaStarted: Date?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(app.name).font(.system(size: 24, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer()
                Text("SIMULATION").font(.system(size: 8, weight: .heavy)).tracking(1)
                    .padding(5).background(Color.indigo.opacity(0.10), in: Capsule())
            }.padding(.horizontal, 15).padding(.bottom, 8)
            Divider()
            content
        }.foregroundStyle(Color(red: 0.14, green: 0.10, blue: 0.16))
            .background(Color(uiColor: .systemBackground))
            .onDisappear { music.stop() }
            .animation(.easeInOut(duration: 0.18), value: area)
    }

    @ViewBuilder private var content: some View {
        switch app {
        case .settings: settings
        case .appstore: market
        case .imessage: messages
        case .contacts: contacts
        case .phone: phone
        case .clock: clock
        case .safari: safari
        case .maps: maps
        case .camera: camera
        case .galerie: photos
        case .wallet: wallet
        case .intelligence: intelligence
        case .shortcuts: shortcuts
        case .music: musicApp
        case .youtube: youtube
        case .instagram: instagram
        case .game2048: game
        }
    }

    private func bodyScroll<Content: View>(@ViewBuilder _ view: () -> Content) -> some View {
        ScrollView { VStack(alignment: .leading, spacing: 12, content: view).padding(14).frame(maxWidth: .infinity, alignment: .leading) }
    }
    private func note(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(.secondary) }
    private func title(_ text: String) -> some View { Text(text).font(.headline).frame(maxWidth: .infinity, alignment: .leading) }
    private func action(_ text: String, _ symbol: String, work: @escaping () -> Void) -> some View {
        Button(action: work) {
            Label(text, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading)
                .font(.subheadline.weight(.semibold)).padding(11)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
    }
    private func tabs(_ labels: [String]) -> some View {
        Picker("Section", selection: $area) {
            ForEach(Array(labels.enumerated()), id: \.offset) { i, label in Text(label).tag(i) }
        }.pickerStyle(.segmented)
    }

    private var settings: some View {
        bodyScroll {
            tabs(["Réseau", "Écran", "À propos"])
            if area == 0 {
                Toggle("Mode avion", isOn: Binding(get: { data.settings.airplane }, set: {
                    if $0 != data.settings.airplane { data.settings.toggleAirplane() }
                }))
                Toggle("Wi-Fi", isOn: $data.settings.wifi)
                Toggle("Bluetooth", isOn: $data.settings.bluetooth)
                Toggle("Concentration", isOn: $data.settings.focus)
            } else if area == 1 {
                Toggle("Mode sombre", isOn: $data.settings.dark)
                Label("Luminosité", systemImage: "sun.max")
                Slider(value: $data.settings.brightness, in: 0.12...1).accessibilityLabel("Luminosité visuelle")
                Picker("Fond d’écran", selection: $data.settings.wallpaper) {
                    Text("Crépuscule").tag(0); Text("Océan").tag(1); Text("Aurore").tag(2)
                }
                Slider(value: $data.settings.volume).accessibilityLabel("Volume du simulateur")
            } else {
                title("iPhone de démonstration")
                note("Interface SwiftUI, stockée localement dans Studio Maquettes. Les réglages de ton vrai iPhone ne changent pas.")
                Text("Applications disponibles : \(data.apps.count)").font(.subheadline)
            }
        }
    }

    private var market: some View {
        bodyScroll {
            if let item = marketItem {
                action("Catalogue", "chevron.left") { marketItem = nil }
                Image(systemName: item.symbol).font(.largeTitle).foregroundStyle(.indigo)
                title(item.name)
                note(item == .game2048 ? "Assemble les tuiles dans un jeu hors ligne." : "Démonstration locale, sans compte ni contenu en ligne.")
                if data.apps.contains(item) {
                    action("Ouvrir", "arrow.up.right") { open(item) }
                    if LAMSimApp.extras.contains(item) {
                        Button("Retirer du simulateur", role: .destructive) { data.remove(item) }
                    }
                } else {
                    action("Obtenir", "arrow.down.circle") { data.install(item) }
                }
            } else {
                tabs(["Aujourd’hui", "Jeux", "Apps", "Recherche"])
                if area == 3 { TextField("Rechercher dans le catalogue local", text: $entry).textFieldStyle(.roundedBorder) }
                if area == 0 {
                    ZStack(alignment: .bottomLeading) {
                        LinearGradient(colors: [.indigo, .purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
                        VStack(alignment: .leading) {
                            Text("LA SÉLECTION STUDIO").font(.caption2.bold()).tracking(1)
                            Text("À essayer aujourd’hui").font(.title2.bold())
                        }.padding(14).foregroundStyle(.white)
                    }.frame(height: 130).clipShape(RoundedRectangle(cornerRadius: 15))
                }
                ForEach(marketResults) { item in
                    HStack {
                        Button { marketItem = item } label: {
                            Label(item.name, systemImage: item.symbol).font(.subheadline.bold()).lineLimit(1)
                        }.buttonStyle(.plain)
                        Spacer()
                        Button(data.apps.contains(item) ? "Ouvrir" : "Obtenir") {
                            if data.apps.contains(item) { open(item) } else { data.install(item) }
                        }.buttonStyle(.bordered).accessibilityIdentifier("lam.sim.store.\(item.rawValue)")
                    }.padding(9).background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }
    private var marketResults: [LAMSimApp] {
        switch area {
        case 0: return [.youtube, .instagram, .game2048]
        case 1: return [.game2048]
        case 2: return [.youtube, .instagram] + LAMSimApp.stock.filter { $0 != .appstore }
        default:
            return LAMSimApp.allCases.filter { $0 != .appstore && (entry.isEmpty || $0.name.localizedCaseInsensitiveContains(entry)) }
        }
    }

    private var messages: some View {
        VStack(spacing: 0) {
            if let contact = selectedContact {
                bodyScroll {
                    action("Conversations", "chevron.left") { selectedContact = nil; entry = "" }
                    title(contact.name)
                    note("Conversation locale. Aucun message n’est envoyé.")
                    ForEach(Array((data.threads[contact.id] ?? []).enumerated()), id: \.offset) { _, value in
                        Text(value).font(.subheadline).padding(9)
                            .background(Color.blue.opacity(0.16), in: RoundedRectangle(cornerRadius: 13))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                HStack {
                    TextField("Message", text: $entry).textFieldStyle(.roundedBorder)
                    Button { data.send(entry, to: contact.id); entry = "" } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }.accessibilityLabel("Ajouter le message local").disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.padding(12)
            } else {
                bodyScroll {
                    note("Choisis un contact fictif pour écrire dans une discussion locale.")
                    ForEach(data.contacts) { contact in
                        Button { selectedContact = contact } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(contact.name, systemImage: "person.crop.circle.fill").font(.headline)
                                if let last = data.threads[contact.id]?.last {
                                    Text(last).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                                }
                            }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 13))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var contacts: some View {
        bodyScroll {
            if let contact = selectedContact {
                action("Tous les contacts", "chevron.left") { selectedContact = nil }
                title(contact.name)
                Label(contact.number, systemImage: "phone")
                note("Contact de démonstration. Pas d’accès au carnet d’adresses de l’iPhone.")
                action("Appel simulé", "phone.fill") { data.recordCall(contact.name); result = "Appel simulé vers \(contact.name)" }
                if !result.isEmpty { note(result) }
            } else {
                tabs(["Liste", "Nouveau"])
                if area == 0 {
                    TextField("Rechercher un prénom", text: $entry).textFieldStyle(.roundedBorder)
                    ForEach(data.contacts.filter { entry.isEmpty || $0.name.localizedCaseInsensitiveContains(entry) }) { contact in
                        action(contact.name, "person.circle") { selectedContact = contact; result = "" }
                    }
                } else {
                    note("Crée un contact fictif, enregistré uniquement ici.")
                    TextField("Prénom fictif", text: $entry).textFieldStyle(.roundedBorder)
                    TextField("Numéro fictif", text: $secondary).keyboardType(.phonePad).textFieldStyle(.roundedBorder)
                    action("Enregistrer", "checkmark") {
                        let name = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                        let number = secondary.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty, !number.isEmpty, data.contacts.count < 50 else { return }
                        data.contacts.append(LAMSimContact(id: UUID().uuidString, name: String(name.prefix(36)), number: String(number.prefix(25))))
                        entry = ""; secondary = ""; area = 0
                    }
                }
            }
        }
    }

    private var phone: some View {
        bodyScroll {
            if let call = activeCall {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 70)).foregroundStyle(.indigo)
                title(call)
                note("Appel simulé. Aucun appel n’est passé.")
                Button("Raccrocher", role: .destructive) { activeCall = nil }.buttonStyle(.borderedProminent).tint(.red)
            } else {
                tabs(["Clavier", "Récents", "Contacts"])
                if area == 0 {
                    Text(entry.isEmpty ? "Compose un numéro" : entry).font(.title2.monospacedDigit()).frame(maxWidth: .infinity).padding(.vertical, 8)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 7) {
                        ForEach(["1","2","3","4","5","6","7","8","9","*","0","#"], id: \.self) { digit in
                            Button(digit) { if entry.count < 26 { entry += digit } }
                                .font(.title2).frame(maxWidth: .infinity, minHeight: 40)
                                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    HStack {
                        Button { makeCall(entry) } label: {
                            Label("Appel simulé", systemImage: "phone.fill")
                        }.buttonStyle(.borderedProminent).tint(.green).disabled(entry.isEmpty)
                        Spacer()
                        Button { if !entry.isEmpty { entry.removeLast() } } label: {
                            Image(systemName: "delete.left")
                        }.accessibilityLabel("Effacer le dernier chiffre")
                    }.padding(.top, 8)
                } else if area == 1 {
                    if data.recentCalls.isEmpty { note("Aucun appel enregistré.") }
                    ForEach(Array(data.recentCalls.enumerated()), id: \.offset) { _, value in
                        action(value, "clock.arrow.circlepath") { makeCall(value) }
                    }
                } else {
                    ForEach(data.contacts) { item in action(item.name, "phone") { makeCall(item.name) } }
                }
            }
        }
    }
    private func makeCall(_ value: String) {
        guard !value.isEmpty else { return }; data.recordCall(value); activeCall = value
    }

    private var clock: some View {
        bodyScroll {
            tabs(["Monde", "Alarmes", "Chrono", "Minuteur"])
            if area == 0 {
                ForEach(Array([("Paris","Europe/Paris"),("Jérusalem","Asia/Jerusalem"),("New York","America/New_York"),("Tokyo","Asia/Tokyo")].enumerated()), id: \.offset) { _, location in
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        HStack {
                            Text(location.0).font(.headline); Spacer()
                            Text(worldTime(context.date, zone: location.1)).font(.title3.monospacedDigit())
                        }.padding(12).background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            } else if area == 1 {
                DatePicker("Heure", selection: $alarm, displayedComponents: .hourAndMinute)
                action("Ajouter une alarme", "plus.circle") { if data.alarms.count < 20 { data.alarms.append(alarm) } }
                note("Les alarmes ne sonnent pas en dehors du simulateur.")
                ForEach(Array(data.alarms.enumerated()), id: \.offset) { i, date in
                    HStack {
                        Text(date, style: .time).font(.headline); Spacer()
                        Button(role: .destructive) { data.alarms.remove(at: i) } label: { Image(systemName: "trash") }
                            .accessibilityLabel("Supprimer l’alarme")
                    }.padding(9)
                }
            } else if area == 2 {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    Text(elapsed(accumulated + (started.map { context.date.timeIntervalSince($0) } ?? 0))).font(.largeTitle.monospacedDigit())
                }
                HStack {
                    Button(started == nil ? "Démarrer" : "Pause") {
                        if let moment = started { accumulated += Date().timeIntervalSince(moment); started = nil }
                        else { started = Date() }
                    }.buttonStyle(.borderedProminent)
                    Button("Réinitialiser") { started = nil; accumulated = 0 }.buttonStyle(.bordered)
                }
            } else {
                Stepper("Durée : \(Int(timerDuration)) s", value: $timerDuration, in: 5...3600, step: 5)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let deadline {
                        let remaining = max(0, deadline.timeIntervalSince(context.date))
                        Text(remaining == 0 ? "Terminé" : elapsed(remaining)).font(.largeTitle.monospacedDigit())
                    } else { Text(elapsed(timerDuration)).font(.largeTitle.monospacedDigit()) }
                }
                Button(deadline == nil ? "Lancer" : "Annuler") {
                    deadline = deadline == nil ? Date().addingTimeInterval(timerDuration) : nil
                }.buttonStyle(.borderedProminent)
            }
        }
    }
    private func elapsed(_ seconds: Double) -> String {
        let n = max(0, Int(seconds))
        return String(format: "%02d:%02d", n / 60, n % 60)
    }
    private func worldTime(_ date: Date, zone: String) -> String {
        let formatter = DateFormatter(); formatter.timeZone = TimeZone(identifier: zone); formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private var safari: some View {
        bodyScroll {
            tabs(["Pages", "Favoris", "Historique"])
            if area == 0 {
                HStack {
                    TextField("Rechercher un sujet", text: $entry).textFieldStyle(.roundedBorder)
                        .onSubmit { visit(entry) }
                    Button("Aller") { visit(entry) }.buttonStyle(.bordered)
                }
                HStack {
                    Button { backPage(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Page précédente").disabled(historyIndex == 0)
                    Button { backPage(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Page suivante").disabled(historyIndex + 1 >= history.count)
                    Spacer()
                    Button { if !data.bookmarks.contains(visited), data.bookmarks.count < 25 { data.bookmarks.append(visited) } } label: {
                        Image(systemName: data.bookmarks.contains(visited) ? "bookmark.fill" : "bookmark")
                    }.accessibilityLabel("Ajouter aux favoris")
                }.padding(.horizontal, 4)
                title(visited)
                if visited == "Studio" {
                    note("Pages internes à la maquette. Aucun site tiers n’est chargé.")
                    action("Guide du Studio", "book") { visit("Guide du Studio") }
                    action("Voyages", "airplane") { visit("Voyages") }
                    action("Musée", "building.columns") { visit("Musée") }
                } else if visited == "Guide du Studio" {
                    Text("Ouvre le Centre de contrôle par la batterie, les notifications par l’heure ou les apps récentes par l’îlot.").font(.body)
                    action("Revenir à Studio", "house") { visit("Studio") }
                } else if visited == "Voyages" || visited == "Musée" {
                    LAMSimScene(snapshot: LAMSimSnapshot(scene: visited == "Voyages" ? 0 : 1)).frame(height: 130)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                    Text(visited == "Voyages" ? "Découvre les trois lieux fictifs de notre plan interactif." : "Une petite collection d’illustrations originales de la démo.").font(.body)
                    action(visited == "Voyages" ? "Ouvrir Plans" : "Ouvrir Photos", "arrow.up.right") { open(visited == "Voyages" ? .maps : .galerie) }
                } else {
                    note("Aucune page locale pour cette recherche. Le simulateur ne navigue pas sur Internet.")
                }
            } else {
                let pages = area == 1 ? data.bookmarks : Array(history.reversed())
                if pages.isEmpty { note("Aucun favori pour l’instant.") }
                ForEach(Array(pages.enumerated()), id: \.offset) { _, value in
                    action(value, area == 1 ? "bookmark" : "clock") { visit(value); area = 0 }
                }
            }
        }
    }
    private func visit(_ value: String) {
        let clean = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !clean.isEmpty else { return }
        if historyIndex + 1 < history.count { history = Array(history.prefix(historyIndex + 1)) }
        history = Array((history + [clean]).suffix(30))
        historyIndex = history.count - 1
        visited = clean; entry = ""
    }
    private func backPage(_ delta: Int) {
        let next = historyIndex + delta
        if history.indices.contains(next) { historyIndex = next; visited = history[next] }
    }

    private var maps: some View {
        bodyScroll {
            note("Plan fictif, sans GPS ni itinéraire réel.")
            TextField("Chercher un lieu de la démo", text: $entry).textFieldStyle(.roundedBorder)
            Picker("Lieu", selection: $selection) {
                ForEach(Array(placeNames.enumerated()), id: \.offset) { i, name in Text(name).tag(i) }
            }.pickerStyle(.segmented)
            GeometryReader { info in
                let pins = [CGPoint(x: 0.22, y: 0.67), CGPoint(x: 0.53, y: 0.34), CGPoint(x: 0.79, y: 0.72)]
                ZStack {
                    Canvas { ctx, size in
                        var water = Path()
                        water.move(to: CGPoint(x: 0, y: size.height * 0.35))
                        water.addCurve(to: CGPoint(x: size.width, y: size.height * 0.50),
                                       control1: CGPoint(x: size.width * 0.30, y: size.height * 0.85),
                                       control2: CGPoint(x: size.width * 0.65, y: size.height * 0.05))
                        ctx.stroke(water, with: .color(.cyan.opacity(0.7)), style: StrokeStyle(lineWidth: 22, lineCap: .round))
                        for angle in [24.0, 60.0, 120.0, 150.0] {
                            var road = Path(); road.move(to: CGPoint(x: angle, y: 0))
                            road.addLine(to: CGPoint(x: size.width - angle, y: size.height))
                            ctx.stroke(road, with: .color(.white), lineWidth: 5)
                        }
                        if !result.isEmpty {
                            var route = Path(); route.move(to: CGPoint(x: size.width * 0.15, y: size.height * 0.89))
                            route.addLine(to: CGPoint(x: size.width * 0.40, y: size.height * 0.74))
                            route.addLine(to: CGPoint(x: size.width * pins[selection].x, y: size.height * pins[selection].y))
                            ctx.stroke(route, with: .color(.blue), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        }
                    }
                    ForEach(pins.indices, id: \.self) { i in
                        Button {
                            selection = i
                        } label: { Image(systemName: "mappin.circle.fill").font(.title2).foregroundStyle(i == selection ? .red : .indigo) }
                            .position(x: pins[i].x * info.size.width, y: pins[i].y * info.size.height)
                            .accessibilityLabel(placeNames[i])
                    }
                }
            }.frame(height: 207).background(Color.green.opacity(0.19), in: RoundedRectangle(cornerRadius: 13))
             .clipShape(RoundedRectangle(cornerRadius: 13))
            if !entry.isEmpty {
                ForEach(Array(placeNames.enumerated()).filter { $0.element.localizedCaseInsensitiveContains(entry) }, id: \.offset) { i, name in
                    action(name, "mappin") { selection = i; entry = "" }
                }
            }
            title(placeNames[selection])
            action(result.isEmpty ? "Tracer un trajet fictif" : "Effacer le trajet", "point.topleft.down.curvedto.point.bottomright.up") {
                result = result.isEmpty ? "Route" : ""
            }
        }
    }
    private let placeNames = ["Jardin", "Musée", "Gare"]

    private var camera: some View {
        bodyScroll {
            note("Appareil photo simulé : aucune autorisation caméra.")
            LAMSimScene(snapshot: cameraScene).frame(height: 250).clipShape(RoundedRectangle(cornerRadius: 14))
            Picker("Décor", selection: $cameraScene.scene) {
                Text("Montagne").tag(0); Text("Ville").tag(1); Text("Mer").tag(2)
            }.pickerStyle(.segmented)
            HStack {
                Text("\(cameraScene.zoom, specifier: "%.1f")×").monospacedDigit()
                Slider(value: $cameraScene.zoom, in: 1...3).accessibilityLabel("Zoom simulé")
            }
            Toggle("Flash simulé", isOn: $cameraScene.flash)
            action("Prendre la photo simulée", "camera.circle.fill") {
                data.photos.insert(cameraScene, at: 0)
                data.photos = Array(data.photos.prefix(30))
                data.note("Nouvelle photo dans la galerie de démonstration.")
                result = "Photo enregistrée dans Photos."
            }
            action("Ouvrir Photos", "photo.on.rectangle") { open(.galerie) }
            if !result.isEmpty { note(result) }
        }
    }

    private var photos: some View {
        bodyScroll {
            if let i = selectedPhoto, data.photos.indices.contains(i) {
                action("Galerie", "chevron.left") { selectedPhoto = nil }
                LAMSimScene(snapshot: data.photos[i]).frame(height: 255).clipShape(RoundedRectangle(cornerRadius: 12))
                Button("Retirer de la galerie", role: .destructive) {
                    if data.photos.indices.contains(i) { data.photos.remove(at: i) }; selectedPhoto = nil
                }
            } else {
                if data.photos.isEmpty {
                    title("Aucune photo de démonstration")
                    action("Créer une photo", "camera") { open(.camera) }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                    ForEach(data.photos.indices, id: \.self) { i in
                        Button { selectedPhoto = i } label: {
                            LAMSimScene(snapshot: data.photos[i]).frame(height: 85)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain).accessibilityLabel("Photo \(i + 1)")
                    }
                }
            }
        }
    }

    private var wallet: some View {
        bodyScroll {
            note("Ajoute des cartes fictives. Aucun paiement, aucune donnée bancaire.")
            ForEach(["Billet de musée","Carte de bibliothèque","Billet de train"], id: \.self) { pass in
                if data.savedPasses.contains(pass) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(pass, systemImage: "wallet.pass").font(.headline)
                        Text("SPÉCIMEN · STUDIO").font(.caption2.weight(.bold)).tracking(1)
                        if result == pass {
                            Text("Carte d’exemple, non valide").font(.callout)
                            Button("Retirer") { data.savedPasses.remove(pass); result = "" }.buttonStyle(.bordered).tint(.white)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                        .foregroundStyle(.white).background(.indigo, in: RoundedRectangle(cornerRadius: 13))
                        .onTapGesture { result = result == pass ? "" : pass }
                } else {
                    action("Ajouter : \(pass)", "plus.circle") { data.savedPasses.insert(pass) }
                }
            }
        }
    }

    private var intelligence: some View {
        bodyScroll {
            note("Menu de démonstration, pas Apple Intelligence. Outils de texte déterministes, hors ligne.")
            tabs(["Corriger", "Liste", "Compter"])
            TextEditor(text: $entry).frame(height: 115).padding(5)
                .clipShape(RoundedRectangle(cornerRadius: 12)).accessibilityLabel("Texte à traiter")
            action(["Nettoyer la présentation","Convertir les lignes en liste","Compter les mots"][area], "sparkles") {
                result = LAMSimLocalText.transform(String(entry.prefix(3000)), mode: area)
            }
            if !result.isEmpty {
                title("Résultat")
                Text(result).textSelection(.enabled).padding(11).background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private var shortcuts: some View {
        bodyScroll {
            tabs(["Mes raccourcis", "Galerie"])
            note("Ces actions ne touchent qu’au téléphone simulé.")
            if area == 0 {
                action("Concentration", "moon.fill") {
                    data.settings.focus.toggle(); result = "Concentration \(data.settings.focus ? "activée" : "désactivée")."
                    data.note(result)
                }
                action("Ouvrir l’appareil photo", "camera") { open(.camera) }
                action("Capturer le paysage et ouvrir Photos", "photo") {
                    data.photos = Array(([LAMSimSnapshot()] + data.photos).prefix(30))
                    data.note("Raccourci Photos exécuté."); open(.galerie)
                }
                action("Changer de fond d’écran", "rectangle.on.rectangle") {
                    data.settings.wallpaper = (data.settings.wallpaper + 1) % 3
                    result = "Fond d’écran modifié."; data.note(result)
                }
                if !result.isEmpty { note(result) }
            } else {
                title("Actions disponibles")
                note("Concentration, Appareil photo, Photos et fond d’écran sont prêts dans Mes raccourcis.")
                action("Voir mes raccourcis", "arrow.left") { area = 0 }
            }
        }
    }

    private var musicApp: some View {
        bodyScroll {
            tabs(["Bibliothèque", "Lecture"])
            note("Boucles sonores de démonstration générées localement.")
            if area == 0 {
                ForEach(Array(trackTitles.enumerated()), id: \.offset) { i, track in
                    action(track, "music.note") {
                        selection = i; area = 1; playing = music.play(i, volume: data.settings.volume)
                    }
                }
            } else {
                LAMSimScene(snapshot: LAMSimSnapshot(scene: selection)).frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                title(trackTitles[selection])
                HStack {
                    Button { nextTrack(-1) } label: { Image(systemName: "backward.fill").font(.title2) }.accessibilityLabel("Piste précédente")
                    Spacer()
                    Button {
                        if playing { music.pause(); playing = false }
                        else { playing = music.resume(selection, volume: data.settings.volume) }
                    } label: { Image(systemName: playing ? "pause.fill" : "play.fill").font(.title) }
                        .accessibilityLabel(playing ? "Pause" : "Lecture")
                    Spacer()
                    Button { nextTrack(1) } label: { Image(systemName: "forward.fill").font(.title2) }.accessibilityLabel("Piste suivante")
                }.padding(17)
                TimelineView(.periodic(from: .now, by: 0.4)) { _ in
                    ProgressView(value: music.position).accessibilityLabel("Lecture de la boucle")
                }
            }
        }.onChange(of: data.settings.volume) { music.setVolume($0) }
    }
    private let trackTitles = ["Aube", "Ruelles", "Marée"]
    private func nextTrack(_ direction: Int) {
        selection = (selection + direction + trackTitles.count) % trackTitles.count
        playing = music.play(selection, volume: data.settings.volume)
    }

    private var youtube: some View {
        bodyScroll {
            tabs(["Accueil", "Recherche", "Aimés"])
            note("Lecteur d’animations de démonstration. Pas de connexion à YouTube.")
            if area == 1 { TextField("Rechercher une animation locale", text: $entry).textFieldStyle(.roundedBorder) }
            TimelineView(.periodic(from: .now, by: 0.18)) { context in
                let time = videoTime(context.date)
                LAMSimScene(snapshot: LAMSimSnapshot(scene: selection, zoom: 1.0 + sin(time * 0.55) * 0.12 + 0.12))
                    .frame(height: 175).clipShape(RoundedRectangle(cornerRadius: 14))
            }
            HStack {
                Button(mediaStarted == nil ? "Lire" : "Pause") {
                    if let moment = mediaStarted { mediaPosition = videoTime(Date()); mediaStarted = nil; _ = moment }
                    else { mediaStarted = Date() }
                }.buttonStyle(.borderedProminent)
                Button("Recommencer") { mediaPosition = 0; if mediaStarted != nil { mediaStarted = Date() } }.buttonStyle(.bordered)
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                ProgressView(value: videoTime(context.date), total: 14)
            }
            ForEach(mediaList(prefix: "vidéo"), id: \.offset) { i, name in
                HStack {
                    action(name, "play.rectangle") { selection = i; mediaPosition = 0; mediaStarted = Date() }
                    likeButton("vidéo\(i)")
                }
            }
        }
    }
    private var instagram: some View {
        bodyScroll {
            tabs(["Flux", "Recherche", "Aimés"])
            note("Photos originales de la démo. Aucun compte Instagram.")
            if area == 1 { TextField("Rechercher une publication locale", text: $entry).textFieldStyle(.roundedBorder) }
            ForEach(mediaList(prefix: "photo"), id: \.offset) { i, name in
                VStack(alignment: .leading, spacing: 5) {
                    Label("studio.maquettes", systemImage: "person.crop.circle").font(.caption.bold())
                    LAMSimScene(snapshot: LAMSimSnapshot(scene: i)).frame(height: 130).clipShape(RoundedRectangle(cornerRadius: 10))
                    HStack { Text(name).font(.subheadline.bold()); Spacer(); likeButton("photo\(i)") }
                }.padding(8).background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }
    private let mediaNames = ["Montagnes au lever du jour", "Ville graphique", "Couleurs de la mer"]
    private func mediaList(prefix: String) -> [(offset: Int, element: String)] {
        Array(mediaNames.enumerated()).filter { i, name in
            if area == 1 && !entry.isEmpty { return name.localizedCaseInsensitiveContains(entry) }
            if area == 2 { return data.liked.contains(prefix + String(i)) }
            return true
        }
    }
    private func likeButton(_ id: String) -> some View {
        Button {
            if data.liked.contains(id) { data.liked.remove(id) } else { data.liked.insert(id) }
        } label: { Image(systemName: data.liked.contains(id) ? "heart.fill" : "heart").foregroundStyle(.red).padding(6) }
            .accessibilityLabel(data.liked.contains(id) ? "Ne plus aimer" : "Aimer")
    }
    private func videoTime(_ now: Date) -> Double {
        max(0, mediaPosition + (mediaStarted.map { now.timeIntervalSince($0) } ?? 0)).truncatingRemainder(dividingBy: 14)
    }

    private var game: some View {
        bodyScroll {
            HStack {
                title("Score : \(data.game.score)")
                Button("Nouvelle partie") { data.game.reset() }.buttonStyle(.bordered)
            }
            if data.game.won { Label("Tu as atteint 2048 !", systemImage: "star.fill").foregroundStyle(.orange) }
            if data.game.stuck { note("Plus de mouvement possible.") }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(data.game.board.indices, id: \.self) { i in
                    let tile = data.game.board[i]
                    Text(tile == 0 ? "" : String(tile)).font(.title2.bold().monospacedDigit())
                        .frame(maxWidth: .infinity, minHeight: 55)
                        .background(tile == 0 ? Color.gray.opacity(0.20) : Color.orange.opacity(min(0.85, 0.25 + Double(tile) / 400)),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel(tile == 0 ? "Case vide" : "Tuile \(tile)")
                }
            }.contentShape(Rectangle())
             .highPriorityGesture(DragGesture(minimumDistance: 17).onEnded {
                let x = $0.translation.width, y = $0.translation.height
                data.game.move(abs(x) >= abs(y) ? (x > 0 ? .right : .left) : (y > 0 ? .down : .up))
             })
            HStack {
                Button { data.game.move(.left) } label: { Image(systemName: "arrow.left").padding(4) }.accessibilityLabel("Gauche")
                Button { data.game.move(.up) } label: { Image(systemName: "arrow.up").padding(4) }.accessibilityLabel("Haut")
                Button { data.game.move(.down) } label: { Image(systemName: "arrow.down").padding(4) }.accessibilityLabel("Bas")
                Button { data.game.move(.right) } label: { Image(systemName: "arrow.right").padding(4) }.accessibilityLabel("Droite")
            }.buttonStyle(.bordered)
            note("Glisse sur la grille ou utilise les flèches. Deux tuiles égales se combinent.")
        }.onAppear { if data.game.board.allSatisfy({ $0 == 0 }) { data.game.reset() } }
    }
}

@available(iOS 15.0, *)
private struct LAMSimScene: View {
    let snapshot: LAMSimSnapshot
    var body: some View {
        GeometryReader { info in
            Canvas { ctx, size in
                let w = size.width, h = size.height
                let bounds = CGRect(origin: .zero, size: size)
                let palette: [[Color]] = [[.orange, .indigo], [.pink, .purple], [.mint, .blue]]
                let scene = min(max(snapshot.scene, 0), 2)
                let colors = palette[scene]
                ctx.fill(Path(bounds), with: .linearGradient(Gradient(colors: [colors[0].opacity(0.55), colors[1].opacity(0.66)]),
                                                              startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
                let sun = CGRect(x: w * 0.63, y: h * 0.17, width: h * 0.20, height: h * 0.20)
                ctx.fill(Path(ellipseIn: sun), with: .color(.white.opacity(0.72)))
                if scene == 1 {
                    for i in 0..<9 {
                        let top = h * (0.32 + CGFloat((i * 13) % 29) / 100)
                        let x = w * CGFloat(i) / 9
                        let block = CGRect(x: x, y: top, width: w / 10, height: h - top)
                        ctx.fill(Path(roundedRect: block, cornerRadius: 2), with: .color(.indigo.opacity(0.58 + Double(i % 3) * 0.13)))
                        for row in 0..<3 {
                            let window = CGRect(x: x + w * 0.03, y: top + CGFloat(row + 1) * h * 0.08,
                                                width: w * 0.029, height: h * 0.036)
                            ctx.fill(Path(window), with: .color(.white.opacity(0.63)))
                        }
                    }
                } else {
                    for i in 0..<3 {
                        let y = h * (0.46 + CGFloat(i) * 0.13)
                        var shape = Path()
                        shape.move(to: CGPoint(x: 0, y: y))
                        if scene == 0 {
                            shape.addLines([CGPoint(x: w * 0.24, y: y - h * 0.20), CGPoint(x: w * 0.48, y: y + h * 0.08),
                                            CGPoint(x: w * 0.75, y: y - h * 0.16), CGPoint(x: w, y: y + h * 0.08)])
                        } else {
                            shape.addQuadCurve(to: CGPoint(x: w * 0.53, y: y), control: CGPoint(x: w * 0.30, y: y - h * 0.16))
                            shape.addQuadCurve(to: CGPoint(x: w, y: y), control: CGPoint(x: w * 0.76, y: y + h * 0.14))
                        }
                        shape.addLines([CGPoint(x: w, y: h), CGPoint(x: 0, y: h)])
                        shape.closeSubpath()
                        ctx.fill(shape, with: .color(colors[1].opacity(0.47 + Double(i) * 0.17)))
                    }
                }
                if snapshot.flash { ctx.fill(Path(bounds), with: .color(.white.opacity(0.14))) }
            }.frame(width: info.size.width, height: info.size.height)
                .scaleEffect(CGFloat(min(max(snapshot.zoom, 1), 3))).clipped()
        }.accessibilityLabel("Illustration de démonstration")
    }
}

private final class LAMSimMusic {
    private var player: AVAudioPlayer?
    var position: Double {
        guard let player, player.duration > 0 else { return 0 }
        return max(0, min(1, player.currentTime / player.duration))
    }
    func play(_ index: Int, volume: Double) -> Bool {
        stop()
        guard let next = try? AVAudioPlayer(data: Self.wave(index)) else { return false }
        next.volume = Float(volume)
        next.numberOfLoops = -1
        player = next
        return next.play()
    }
    func resume(_ index: Int, volume: Double) -> Bool {
        guard let player else { return play(index, volume: volume) }
        return player.play()
    }
    func setVolume(_ value: Double) { player?.volume = Float(value) }
    func pause() { player?.pause() }
    func stop() { player?.stop(); player = nil }
    deinit { player?.stop() }

    // Short, original procedural sample. No store assets, no network or tracking.
    private static func wave(_ index: Int) -> Data {
        let sequences = [[261.6, 329.6, 392.0, 523.3], [293.7, 349.2, 440.0, 587.3], [246.9, 311.1, 370.0, 493.9]]
        let notes = sequences[min(max(index, 0), sequences.count - 1)]
        let rate = 16_000, beat = 4_000, samples = 32_000
        var output = Data(capacity: 44 + samples * 2)
        func word(_ input: Data, _ destination: inout Data) { destination.append(input) }
        func number<T: FixedWidthInteger>(_ n: T, _ destination: inout Data) {
            var value = n.littleEndian; withUnsafeBytes(of: &value) { destination.append(contentsOf: $0) }
        }
        word(Data("RIFF".utf8), &output); number(UInt32(36 + samples * 2), &output)
        word(Data("WAVEfmt ".utf8), &output); number(UInt32(16), &output)
        number(UInt16(1), &output); number(UInt16(1), &output); number(UInt32(rate), &output)
        number(UInt32(rate * 2), &output); number(UInt16(2), &output); number(UInt16(16), &output)
        word(Data("data".utf8), &output); number(UInt32(samples * 2), &output)
        for i in 0..<samples {
            let time = Double(i % beat) / Double(rate)
            let pitch = notes[(i / beat) % notes.count]
            let envelope = min(1.0, time * 42.0) * max(0.0, 1.0 - time * 4.0)
            let sample = sin(time * pitch * 2 * .pi) * envelope * 8_000
            number(Int16(sample), &output)
        }
        return output
    }
}
