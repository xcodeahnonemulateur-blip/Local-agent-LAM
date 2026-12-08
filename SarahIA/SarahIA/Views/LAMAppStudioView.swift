import Foundation
import SwiftUI
import UniformTypeIdentifiers
import UIKit

private struct StudioProject: Codable, Identifiable, Equatable {
    var schema = "lam-studio-1"
    var id = UUID().uuidString
    var name = "Nouvelle app"
    var screens = [StudioScreen()]
}

private struct StudioScreen: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name = "Accueil"
    var w = 390.0
    var h = 740.0
    var bg = "#f5effa"
    var elements: [StudioLayer] = []
}

private struct StudioLayer: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case text, button, rect, circle
        var title: String {
            switch self {
            case .text: return "Texte"
            case .button: return "Bouton"
            case .rect: return "Bloc"
            case .circle: return "Cercle"
            }
        }
        var image: String {
            switch self {
            case .text: return "textformat"
            case .button: return "button.horizontal"
            case .rect: return "square"
            case .circle: return "circle"
            }
        }
    }

    var id = UUID().uuidString
    var kind: Kind
    var x = 28.0
    var y = 90.0
    var w: Double
    var h: Double
    var text: String
    var color: String
    var ink = "#ffffff"
    var font = 22.0
    var to = ""

    init(kind: Kind) {
        self.kind = kind
        switch kind {
        case .text: (w, h, text, color) = (280, 50, "Ton texte", "#2b223b")
        case .button: (w, h, text, color) = (210, 54, "Continuer", "#7e51c8")
        case .rect: (w, h, text, color) = (140, 92, "", "#e2d5fa")
        case .circle: (w, h, text, color) = (89, 89, "", "#f4c5d8")
        }
    }
}

private struct StudioJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Les sorties du modèle sont des données de maquette, jamais du code exécutable.
private enum StudioAgentEdits {
    struct Edit: Decodable {
        let op: String
        var s: Int?
        var i: Int?
        var dest: Int?
        var text: String?
        var kind: StudioLayer.Kind?
        var x, y, w, h, font: Double?
        var color, ink: String?
    }

    enum Invalid: LocalizedError {
        case response, target
        var errorDescription: String? {
            switch self {
            case .response: return "Raphaël n’a pas rendu de modifications utilisables. Essaie une consigne plus précise."
            case .target: return "La modification ne correspond pas à cette maquette. Rien n’a été changé."
            }
        }
    }

    static func plan(_ output: String) throws -> [Edit] {
        var value = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("```"), value.hasSuffix("```"), let line = value.firstIndex(of: "\n") {
            value = String(value[value.index(after: line)...].dropLast(3))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard value.utf8.count <= 16_000,
              let edits = try? JSONDecoder().decode([Edit].self, from: Data(value.utf8)),
              (1...8).contains(edits.count) else { throw Invalid.response }
        return edits
    }

    static func applying(_ edits: [Edit], to original: StudioProject, screenID: String) throws -> StudioProject {
        var project = original
        let currentID = screenID
        func index(_ n: Int, count: Int) throws -> Int {
            guard n > 0, n <= count else { throw Invalid.target }
            return n - 1
        }
        func title(_ text: String?) throws -> String {
            guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, text.count <= 100 else { throw Invalid.target }
            return text
        }
        func hex(_ color: String?) throws -> String? {
            guard let color else { return nil }
            guard color.utf8.count == 7, color.first == "#",
                  color.utf8.dropFirst().allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
            else { throw Invalid.target }
            return color
        }
        func bounded(_ value: Double?, _ range: ClosedRange<Double>, _ fallback: Double) throws -> Double {
            guard let value else { return fallback }
            guard value.isFinite, range.contains(value) else { throw Invalid.target }
            return value
        }

        for e in edits {
            if e.op == "project" {
                project.name = try title(e.text)
                continue
            }
            if e.op == "screen+" {
                guard project.screens.count < 40 else { throw Invalid.target }
                var board = StudioScreen()
                board.name = try title(e.text)
                board.w = try bounded(e.w, 200...1920, board.w)
                board.h = try bounded(e.h, 260...2400, board.h)
                board.bg = try hex(e.color) ?? board.bg
                project.screens.append(board)
                continue
            }
            let j: Int
            if let s = e.s { j = try index(s, count: project.screens.count) }
            else if let s = project.screens.firstIndex(where: { $0.id == currentID }) { j = s }
            else { throw Invalid.target }
            var board = project.screens[j]
            switch e.op {
            case "screen-":
                guard project.screens.count > 1 else { throw Invalid.target }
                project.screens.remove(at: j)
                for k in project.screens.indices {
                    for l in project.screens[k].elements.indices where project.screens[k].elements[l].to == board.id {
                        project.screens[k].elements[l].to = ""
                    }
                }
                continue
            case "screen":
                if e.text != nil { board.name = try title(e.text) }
                board.bg = try hex(e.color) ?? board.bg
                board.w = try bounded(e.w, 200...1920, board.w)
                board.h = try bounded(e.h, 260...2400, board.h)
                if e.w != nil || e.h != nil {
                    for k in board.elements.indices {
                        var layer = board.elements[k]
                        layer.w = min(layer.w, board.w)
                        layer.h = min(layer.h, board.h)
                        layer.x = min(layer.x, board.w - layer.w)
                        layer.y = min(layer.y, board.h - layer.h)
                        board.elements[k] = layer
                    }
                }
            case "layer-":
                board.elements.remove(at: try index(e.i ?? 0, count: board.elements.count))
            case "layer+", "layer":
                let isNew = e.op == "layer+"
                let k: Int
                var layer: StudioLayer
                if isNew {
                    guard let kind = e.kind, board.elements.count < 160 else { throw Invalid.target }
                    k = board.elements.count
                    layer = StudioLayer(kind: kind)
                    layer.y += Double(k) * 24
                } else {
                    k = try index(e.i ?? 0, count: board.elements.count)
                    layer = board.elements[k]
                    if let kind = e.kind {
                        layer.kind = kind
                        if kind != .button { layer.to = "" }
                    }
                }
                if let text = e.text {
                    guard text.count <= 240 else { throw Invalid.target }
                    layer.text = text
                }
                layer.color = try hex(e.color) ?? layer.color
                layer.ink = try hex(e.ink) ?? layer.ink
                layer.w = try bounded(e.w, 8...board.w, min(layer.w, board.w))
                layer.h = try bounded(e.h, 8...board.h, min(layer.h, board.h))
                layer.x = min(try bounded(e.x, 0...board.w, layer.x), board.w - layer.w)
                layer.y = min(try bounded(e.y, 0...board.h, layer.y), board.h - layer.h)
                layer.font = try bounded(e.font, 8...100, layer.font)
                if let dest = e.dest {
                    guard layer.kind == .button else { throw Invalid.target }
                    if dest == 0 { layer.to = "" }
                    else {
                        let target = try index(dest, count: project.screens.count)
                        guard target != j else { throw Invalid.target }
                        layer.to = project.screens[target].id
                    }
                }
                if isNew { board.elements.append(layer) }
                else { board.elements[k] = layer }
            default: throw Invalid.response
            }
            project.screens[j] = board
        }
        return project
    }
}

/// Three-way merge by stable IDs. Base is the snapshot Raphaël saw.
private final class StudioProjectMerge {
    private(set) var hasConflicts = false
    private var retainedScreenIDs = Set<String>()

    func apply(base: StudioProject, agent: StudioProject, user: StudioProject) -> StudioProject {
        hasConflicts = false
        retainedScreenIDs = []
        guard base != agent else { return user }
        var result = user
        result.name = field(base.name, agent.name, user.name)

        // A newly changed manual link also counts as editing its destination.
        let protected = Set(user.screens.flatMap { screen -> [String] in
            let previous = base.screens.first { $0.id == screen.id }
            return screen.elements.compactMap { layer in
                guard !layer.to.isEmpty,
                      previous?.elements.first(where: { $0.id == layer.id })?.to != layer.to
                else { return nil }
                return layer.to
            }
        })
        let agentScreenIDs = Set(agent.screens.map(\.id))
        retainedScreenIDs = Set(user.screens.compactMap { current -> String? in
            guard !agentScreenIDs.contains(current.id),
                  let before = base.screens.first(where: { $0.id == current.id }),
                  before != current || protected.contains(current.id) else { return nil }
            return current.id
        })
        result.screens = mergeList(base: base.screens, agent: agent.screens, user: user.screens,
                                   limit: 40, mayDelete: { !protected.contains($0.id) }, merge: mergeScreen)
        if result.screens.isEmpty {
            hasConflicts = true
            result.screens = user.screens
        }

        let screenIDs = Set(result.screens.map(\.id))
        for i in result.screens.indices {
            for j in result.screens[i].elements.indices {
                let layer = result.screens[i].elements[j]
                guard layer.kind != .button || (!layer.to.isEmpty && !screenIDs.contains(layer.to)) else { continue }
                if !layer.to.isEmpty {
                    let before = user.screens.first { $0.id == result.screens[i].id }?
                        .elements.first { $0.id == layer.id }
                    let alternative = before?.to ?? ""
                    result.screens[i].elements[j].to = layer.kind == .button && screenIDs.contains(alternative)
                        ? alternative : ""
                    if layer.kind == .button { hasConflicts = true }
                }
            }
        }
        return result
    }

    private func field<T: Equatable>(_ base: T, _ agent: T, _ user: T) -> T {
        if agent == base || agent == user { return user }
        if user == base { return agent }
        hasConflicts = true
        return user
    }

    private func mergeScreen(_ base: StudioScreen, _ agent: StudioScreen, _ user: StudioScreen) -> StudioScreen {
        var screen = user
        screen.name = field(base.name, agent.name, user.name)
        screen.w = field(base.w, agent.w, user.w)
        screen.h = field(base.h, agent.h, user.h)
        screen.bg = field(base.bg, agent.bg, user.bg)
        screen.elements = mergeList(base: base.elements, agent: agent.elements, user: user.elements,
                                    limit: 160, mayDelete: { _ in true }, merge: mergeLayer)
        return screen
    }

    private func mergeLayer(_ base: StudioLayer, _ agent: StudioLayer, _ user: StudioLayer) -> StudioLayer {
        var layer = user
        layer.kind = field(base.kind, agent.kind, user.kind)
        layer.x = field(base.x, agent.x, user.x)
        layer.y = field(base.y, agent.y, user.y)
        layer.w = field(base.w, agent.w, user.w)
        layer.h = field(base.h, agent.h, user.h)
        layer.text = field(base.text, agent.text, user.text)
        layer.color = field(base.color, agent.color, user.color)
        layer.ink = field(base.ink, agent.ink, user.ink)
        layer.font = field(base.font, agent.font, user.font)
        // Preserve the links that this rejected screen deletion would have cleared.
        let destination = agent.to.isEmpty && retainedScreenIDs.contains(base.to) ? base.to : agent.to
        layer.to = field(base.to, destination, user.to)
        return layer
    }

    private func mergeList<Item: Identifiable & Equatable>(
        base: [Item], agent: [Item], user: [Item], limit: Int,
        mayDelete: (Item) -> Bool, merge: (Item, Item, Item) -> Item
    ) -> [Item] {
        let baseline = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let proposed = Dictionary(agent.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let currentIDs = Set(user.map(\.id))
        var result = user.compactMap { current -> Item? in
            guard let before = baseline[current.id] else { return current }
            guard let after = proposed[current.id] else {
                if current == before && mayDelete(current) { return nil }
                hasConflicts = true
                return current
            }
            return merge(before, after, current)
        }
        for (i, after) in agent.enumerated() {
            if let before = baseline[after.id] {
                if !currentIDs.contains(after.id) && before != after { hasConflicts = true }
                continue // Never restore something the user removed while the agent was working.
            }
            if currentIDs.contains(after.id) { continue }
            guard result.count < limit else {
                hasConflicts = true
                continue
            }
            // Insert near the next surviving anchor. Undo can restore a removed layer
            // to its previous stacking order without reordering newer manual edits.
            let following = Set(agent.dropFirst(i + 1).map(\.id))
            if let anchor = result.firstIndex(where: { following.contains($0.id) }) {
                result.insert(after, at: anchor)
            } else {
                result.append(after)
            }
        }
        return result
    }
}

@MainActor
private final class StudioWorkspace: ObservableObject {
    static let shared = StudioWorkspace()
    private static let key = "lam.app-studio.projects.v1"
    private static let pendingKey = "lam.app-studio.pending-agent.v1"

    @Published var projects: [StudioProject] {
        didSet {
            if let data = try? JSONEncoder().encode(projects) {
                UserDefaults.standard.set(data, forKey: Self.key)
            }
        }
    }
    @Published private(set) var busyProject: String?
    @Published private(set) var statuses: [String: String] = [:]
    @Published private(set) var undo: [String: (before: StudioProject, after: StudioProject)] = [:]
    private var activeTicket: UUID?
    private var discardResult = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private init() {
        let data = UserDefaults.standard.data(forKey: Self.key) ?? Data()
        projects = (try? JSONDecoder().decode([StudioProject].self, from: data)) ?? []
        if let interrupted = UserDefaults.standard.string(forKey: Self.pendingKey) {
            statuses[interrupted] = "La dernière demande a été interrompue. Tu peux la relancer."
            UserDefaults.standard.removeObject(forKey: Self.pendingKey)
        }
    }

    func run(_ value: String, project original: StudioProject, screenID: String) {
        let instruction = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty, activeTicket == nil else { return }
        guard QwenLocalCodeRuntime.shared.isRuntimeLinked,
              let url = BackgroundModelDownloader.readyConversationModelURL else {
            statuses[original.id] = "Le moteur local n’est pas prêt. Vérifie Sarah Engine."
            return
        }
        let compact = url.lastPathComponent == LegacyBundledModel.basename + ".gguf"
        guard instruction.count <= (compact ? 220 : 1600) else {
            statuses[original.id] = compact
                ? "Avec le moteur léger, donne une consigne courte (220 caractères maximum)."
                : "Donne une consigne de 1 600 caractères maximum."
            return
        }
        let current = original.screens.firstIndex { $0.id == screenID } ?? 0
        let board = original.screens[current]
        let system = """
        Tu es Raphaël. Modifie la maquette. Réponds uniquement par un tableau JSON.         op: project,screen+,screen,screen-,layer+,layer,layer-.         s=écran (défaut actif), i=calque; indices dès 1.         Champs text,kind(text/button/rect/circle),x,y,w,h,color(#RRGGBB),ink,font,dest(écran,0=aucun).         Ex: [{"op":"layer+","kind":"button","text":"Continuer"}]
        """
        let screenList = original.screens.enumerated().map { "\($0.offset + 1):\($0.element.name)" }.joined(separator: ", ")
        let layerList = board.elements.enumerated().map { "\($0.offset + 1):\($0.element.kind.rawValue) \(String($0.element.text.prefix(26)))" }.joined(separator: ", ")
        let prompt = """
        Écrans: \(String(screenList.prefix(compact ? 100 : 640)))
        Actif: \(current + 1), \(Int(board.w))x\(Int(board.h)), \(board.bg). Calques: \(String(layerList.prefix(compact ? 85 : 700)))
        Demande: \(instruction)
        """
        let ticket = UUID()
        activeTicket = ticket
        discardResult = false
        busyProject = original.id
        UserDefaults.standard.set(original.id, forKey: Self.pendingKey)
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Studio Raphaël") { [weak self] in
            guard let self, self.activeTicket == ticket, !self.discardResult else { return }
            self.cancelResult(projectID: original.id,
                              message: "iOS a mis Sarah en pause. Aucun changement de Raphaël n’a été appliqué.")
        }
        statuses[original.id] = "Raphaël travaille sur la maquette…"
        QwenLocalCodeRuntime.shared.generate(modelURL: url, system: system, user: prompt,
                                             maxTokens: compact ? 112 : 500) { [weak self] result in
            Task { @MainActor in
                self?.finish(result, ticket: ticket, original: original, screenID: board.id)
            }
        }
    }

    private func finish(_ result: Result<String, Error>, ticket: UUID, original: StudioProject, screenID: String) {
        guard activeTicket == ticket else { return }
        activeTicket = nil
        busyProject = nil
        defer {
            UserDefaults.standard.removeObject(forKey: Self.pendingKey)
            endBackgroundTask()
        }
        guard !discardResult, let i = projects.firstIndex(where: { $0.id == original.id }) else { return }
        do {
            let edits = try StudioAgentEdits.plan(result.get())
            let proposed = try StudioAgentEdits.applying(edits, to: original, screenID: screenID)
            let current = projects[i]
            let merge = StudioProjectMerge()
            let changed = merge.apply(base: original, agent: proposed, user: current)
            guard changed != current else {
                statuses[original.id] = merge.hasConflicts
                    ? "Tes retouches ont la priorité. Aucun changement de Raphaël n’a été appliqué."
                    : "La maquette est déjà dans cet état."
                return
            }
            undo[original.id] = (current, changed)
            projects[i] = changed
            statuses[original.id] = merge.hasConflicts
                ? "Raphaël a appliqué ses autres changements. Tes retouches ont la priorité."
                : "Modifications de Raphaël appliquées."
        } catch {
            statuses[original.id] = "Aucun changement : " + error.localizedDescription
        }
    }

    func cancel(projectID: String) {
        cancelResult(projectID: projectID, message: "Demande annulée. Raphaël n’appliquera pas le résultat.")
    }

    private func cancelResult(projectID: String, message: String) {
        guard busyProject == projectID, !discardResult else { return }
        discardResult = true
        statuses[projectID] = message
        UserDefaults.standard.removeObject(forKey: Self.pendingKey)
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        let task = backgroundTask
        backgroundTask = .invalid
        if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
    }

    func isApplyingResult(to projectID: String) -> Bool {
        busyProject == projectID && !discardResult
    }

    func canUndo(_ project: StudioProject) -> Bool { undo[project.id] != nil }

    func undoAgent(_ project: StudioProject) {
        guard let change = undo[project.id],
              let i = projects.firstIndex(where: { $0.id == project.id }) else { return }
        let current = projects[i]
        let merge = StudioProjectMerge()
        let reverted = merge.apply(base: change.after, agent: change.before, user: current)
        if reverted != current { projects[i] = reverted }
        undo[project.id] = nil
        statuses[project.id] = merge.hasConflicts
            ? "Annulation terminée. Tes retouches ont été conservées."
            : "Modifications de Raphaël annulées." 
    }
}

/// Éditeur natif : aucune WebView, requête réseau ou connexion requise.
@available(iOS 15.0, *)
@MainActor
struct LAMAppStudioView: View {
    @ObservedObject private var workspace = StudioWorkspace.shared
    @State private var selectedProject: String?
    @State private var importOpen = false
    @State private var errorText: String?

    private var color: Color { Color(red: 0.79, green: 0.67, blue: 0.99) }

    var body: some View {
        Group {
            if let id = selectedProject, workspace.projects.contains(where: { $0.id == id }) {
                StudioNativeEditor(project: Binding(
                    get: { workspace.projects.first { $0.id == id } ?? StudioProject() },
                    set: { value in
                        guard let i = workspace.projects.firstIndex(where: { $0.id == id }) else { return }
                        workspace.projects[i] = value
                    }
                ), workspace: workspace, onBack: { selectedProject = nil })
                .id(id)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        Label("STUDIO MAQUETTES", systemImage: "square.on.square")
                            .font(.caption.bold()).foregroundStyle(color)
                        Text("Mes projets").font(.largeTitle.bold())
                        Text("Dessine les écrans de ta prochaine application.")
                            .foregroundStyle(.secondary)
                        if workspace.busyProject != nil {
                            Label("Moteur de Raphaël occupé", systemImage: "sparkles")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if workspace.projects.isEmpty {
                            Button(action: create) {
                                VStack(spacing: 12) {
                                    Image(systemName: "plus").font(.system(size: 30, weight: .semibold))
                                        .frame(width: 64, height: 64)
                                        .background(color, in: Circle()).foregroundStyle(.black)
                                    Text("Créer un projet").font(.headline)
                                    Text("Aucun projet pour l’instant").font(.footnote).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 230)
                                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("lam.app-studio.create-empty")
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                                ForEach(workspace.projects) { project in
                                    Button { selectedProject = project.id } label: {
                                        VStack(alignment: .leading, spacing: 12) {
                                            Image(systemName: "rectangle.on.rectangle").foregroundStyle(color)
                                            Text(project.name).font(.headline).lineLimit(1)
                                            Text("\(project.screens.count) écran(s)").font(.footnote).foregroundStyle(.secondary)
                                            if let status = workspace.statuses[project.id] {
                                                Text(status).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                            }
                                        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 15))
                                    }.buttonStyle(.plain)
                                }
                            }
                            Button(action: create) { Label("Nouveau projet", systemImage: "plus") }
                        }
                        Button("Importer un projet JSON") { importOpen = true }.font(.subheadline)
                    }.padding(20)
                }.navigationTitle("App")
            }
        }
        .fileImporter(isPresented: $importOpen, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 8_000_000, workspace.projects.count < 30 else { throw CocoaError(.fileReadTooLarge) }
                var item = try JSONDecoder().decode(StudioProject.self, from: Data(contentsOf: url))
                guard item.schema == "lam-studio-1", !item.screens.isEmpty, item.screens.count <= 40,
                      Set(item.screens.map(\.id)).count == item.screens.count,
                      item.screens.allSatisfy({ (200...1920).contains($0.w) && (260...2400).contains($0.h) &&
                        $0.elements.count <= 160 && Set($0.elements.map(\.id)).count == $0.elements.count &&
                        $0.elements.allSatisfy({ [ $0.x, $0.y, $0.w, $0.h, $0.font ].allSatisfy { $0.isFinite && (0...2400).contains($0) } && $0.w >= 8 && $0.h >= 8 && $0.font >= 8 }) }) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                item.id = UUID().uuidString
                workspace.projects.append(item)
                selectedProject = item.id
            } catch { errorText = "Ce fichier n’est pas un projet de maquette LAM valide." }
        }
        .alert("Import impossible", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK") { errorText = nil }
        } message: { Text(errorText ?? "") }
    }

    private func create() {
        guard workspace.projects.count < 30 else { return }
        let p = StudioProject()
        workspace.projects.append(p)
        selectedProject = p.id
    }
}

@available(iOS 15.0, *)
@MainActor
private struct StudioNativeEditor: View {
    @Binding var project: StudioProject
    @ObservedObject var workspace: StudioWorkspace
    @State private var agentPrompt = ""
    var onBack: () -> Void
    @State private var screenID = ""
    @State private var layerID: String?
    @State private var previewOpen = false
    @State private var previewScreenID = ""
    @State private var exportOpen = false
    @State private var exportDocument: StudioJSONDocument?
    @State private var dragOrigin: CGPoint?

    private var position: Int { project.screens.firstIndex { $0.id == screenID } ?? 0 }
    private var screen: StudioScreen { project.screens[position] }
    private var layerIndex: Int? { screen.elements.firstIndex { $0.id == layerID } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Button(action: onBack) { Label("Mes projets", systemImage: "chevron.left") }
                TextField("Nom du projet", text: $project.name).font(.title2.bold()).textFieldStyle(.roundedBorder)
                agentPanel
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(project.screens) { item in
                            Button(item.name) { screenID = item.id; layerID = nil }.buttonStyle(.bordered)
                                .tint(item.id == screen.id ? .purple : .secondary)
                        }
                        Button { addScreen() } label: { Image(systemName: "plus") }
                            .buttonStyle(.bordered).accessibilityLabel("Ajouter un écran")
                    }
                }
                HStack {
                    ForEach(StudioLayer.Kind.allCases, id: \.self) { kind in
                        Button { add(kind) } label: { Label(kind.title, systemImage: kind.image) }
                            .buttonStyle(.bordered).labelStyle(.iconOnly).accessibilityLabel(kind.title)
                    }
                    Spacer()
                    Button("Aperçu") { previewScreenID = screen.id; previewOpen = true }
                }
                artboard(screen, interactive: true)
                    .frame(maxWidth: 350).frame(maxWidth: .infinity)
                if let i = layerIndex {
                    let layer = $project.screens[position].elements[i]
                    if screen.elements[i].kind == .text || screen.elements[i].kind == .button {
                        TextField("Texte du calque", text: layer.text).textFieldStyle(.roundedBorder)
                        Stepper("Taille du texte : \(Int(screen.elements[i].font))", value: layer.font, in: 8...100, step: 1)
                    }
                    ColorPicker("Couleur du calque", selection: colorBinding(layer.color), supportsOpacity: false)
                    Stepper("Largeur : \(Int(screen.elements[i].w))", value: layer.w, in: 8...screen.w, step: 4)
                    Stepper("Hauteur : \(Int(screen.elements[i].h))", value: layer.h, in: 8...screen.h, step: 4)
                    if screen.elements[i].kind == .button {
                        Picker("Ouvrir", selection: layer.to) {
                            Text("Aucun écran").tag("")
                            ForEach(project.screens.filter { $0.id != screen.id }) { Text($0.name).tag($0.id) }
                        }
                    }
                    Button("Supprimer le calque", role: .destructive) {
                        project.screens[position].elements.remove(at: i); layerID = nil
                    }
                } else {
                    Text("Sélectionne un calque sur l’écran pour le modifier.").font(.footnote).foregroundStyle(.secondary)
                    TextField("Nom de l’écran", text: $project.screens[position].name).textFieldStyle(.roundedBorder)
                    ColorPicker("Fond de l’écran", selection: colorBinding($project.screens[position].bg), supportsOpacity: false)
                }
                Button("Exporter pour Figma") {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    if let data = try? encoder.encode(project) {
                        exportDocument = StudioJSONDocument(data)
                        exportOpen = true
                    }
                }.buttonStyle(.borderedProminent)
            }.padding(16)
        }
        .navigationTitle("Studio Maquettes")
        .sheet(isPresented: $previewOpen) {
            let item = project.screens.first { $0.id == previewScreenID } ?? screen
            ScrollView {
                VStack(spacing: 12) {
                    HStack { Text(item.name).font(.headline); Spacer(); Button("Fermer") { previewOpen = false } }
                    artboard(item, interactive: false).frame(maxWidth: 350)
                }.padding()
            }
        }
        .fileExporter(isPresented: $exportOpen, document: exportDocument, contentType: .json, defaultFilename: "maquette-lam") { _ in }
    }

    private var agentPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(AgentType.raphael.displayName, systemImage: "sparkles").font(.headline)
            Text("Donne une consigne et continue à dessiner pendant que Raphaël travaille.")
                .font(.footnote).foregroundStyle(.secondary)
            TextField("Ex. Ajoute un bouton « Continuer »", text: $agentPrompt)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("lam.app-studio.agent.prompt")
            HStack {
                Button("Demander à Raphaël") {
                    workspace.run(agentPrompt, project: project, screenID: screen.id)
                }
                .buttonStyle(.borderedProminent)
                .disabled(workspace.busyProject != nil || agentPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("lam.app-studio.agent.run")
                if workspace.isApplyingResult(to: project.id) {
                    ProgressView()
                    Button("Arrêter") { workspace.cancel(projectID: project.id) }
                }
            }
            if let status = workspace.statuses[project.id] {
                Text(status).font(.footnote)
                    .accessibilityIdentifier("lam.app-studio.agent.status")
            }
            if workspace.canUndo(project) {
                Button("Annuler les changements de Raphaël") { workspace.undoAgent(project) }
                    .font(.footnote)
            }
        }.padding(12)
         .frame(maxWidth: .infinity, alignment: .leading)
         .background(Color.purple.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
    }

    private func add(_ kind: StudioLayer.Kind) {
        let i = position
        guard project.screens[i].elements.count < 160 else { return }
        var element = StudioLayer(kind: kind)
        element.w = min(element.w, screen.w - 36)
        element.y = min(90 + Double(screen.elements.count) * 22, screen.h - element.h)
        project.screens[i].elements.append(element)
        layerID = element.id
    }

    private func addScreen() {
        guard project.screens.count < 40 else { return }
        var next = StudioScreen(); next.name = "Écran \(project.screens.count + 1)"
        project.screens.append(next); screenID = next.id; layerID = nil
    }

    private func artboard(_ board: StudioScreen, interactive: Bool) -> some View {
        GeometryReader { geo in
            let scale = Double(geo.size.width) / board.w
            ZStack(alignment: .topLeading) {
                fill(board.bg)
                    .onTapGesture { if interactive { layerID = nil } }
                ForEach(board.elements) { element in
                    layerView(element, scale: scale)
                        .overlay {
                            if interactive && layerID == element.id {
                                RoundedRectangle(cornerRadius: 5).stroke(.purple, lineWidth: 2)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if interactive { layerID = element.id }
                            else if element.kind == .button && !element.to.isEmpty { previewScreenID = element.to }
                        }
                        .gesture(DragGesture(minimumDistance: 4).onChanged { v in
                            guard interactive, let i = project.screens[position].elements.firstIndex(where: { $0.id == element.id }) else { return }
                            if dragOrigin == nil { dragOrigin = CGPoint(x: element.x, y: element.y) }
                            guard let origin = dragOrigin, scale > 0 else { return }
                            layerID = element.id
                            project.screens[position].elements[i].x = max(0, min(board.w - element.w, Double(origin.x) + Double(v.translation.width) / scale))
                            project.screens[position].elements[i].y = max(0, min(board.h - element.h, Double(origin.y) + Double(v.translation.height) / scale))
                        }.onEnded { _ in dragOrigin = nil }, including: interactive ? .all : .none)
                        .offset(x: CGFloat(element.x * scale), y: CGFloat(element.y * scale))
                        .accessibilityLabel(element.text.isEmpty ? element.kind.title : element.text)
                }
            }.clipped()
        }
        .aspectRatio(CGFloat(board.w / board.h), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func layerView(_ e: StudioLayer, scale: Double) -> some View {
        ZStack {
            if e.kind == .circle {
                Ellipse().fill(fill(e.color))
            } else if e.kind != .text {
                RoundedRectangle(cornerRadius: e.kind == .button ? 12 : 9).fill(fill(e.color))
            }
            if e.kind == .text || e.kind == .button {
                Text(e.text)
                    .font(.system(size: CGFloat(e.font * scale), weight: .semibold))
                    .foregroundStyle(fill(e.kind == .text ? e.color : e.ink))
                    .frame(maxWidth: .infinity, alignment: e.kind == .text ? .leading : .center)
            }
        }.frame(width: CGFloat(e.w * scale), height: CGFloat(e.h * scale)).clipped()
    }

    private func fill(_ hex: String) -> Color {
        let n = UInt32(hex.dropFirst(), radix: 16) ?? 0x261f34
        return Color(red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
    }

    private func colorBinding(_ value: Binding<String>) -> Binding<Color> {
        Binding(get: { fill(value.wrappedValue) }, set: { color in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
            value.wrappedValue = String(format: "#%02x%02x%02x", Int(r * 255), Int(g * 255), Int(b * 255))
        })
    }
}
