import Foundation
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import ImageIO
import WebKit

private struct StudioProject: Codable, Identifiable, Equatable, Sendable {
    var schema = "lam-studio-1"
    var id = UUID().uuidString
    var name = "Nouvelle app"
    var screens = [StudioScreen()]
}

private struct StudioScreen: Codable, Identifiable, Equatable, Sendable {
    var id = UUID().uuidString
    var name = "Accueil"
    var w = 390.0
    var h = 844.0
    var bg = "#f5effa"
    var elements: [StudioLayer] = []
}

private struct StudioLayer: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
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
    var imageJPEG: Data?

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
    static var readableContentTypes: [UTType] { [.json, LAMStudioImportType.project, LAMStudioImportType.svg] }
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
                        if kind != .rect { layer.imageJPEG = nil }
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
        layer.imageJPEG = field(base.imageJPEG, agent.imageJPEG, user.imageJPEG)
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

private struct StudioAgentMessage: Codable, Identifiable, Sendable {
    var id = UUID()
    var fromUser: Bool
    var text: String
}

@MainActor
private final class StudioWorkspace: ObservableObject {
    static let shared = StudioWorkspace()
    private static let key = "lam.app-studio.projects.v1"
    private static let pendingKey = "lam.app-studio.pending-agent.v1"

    private static let store: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        .first?.appendingPathComponent("LAMAppStudio", isDirectory: true)
    private let storageQueue = DispatchQueue(label: "lam.studio.persistence", qos: .utility)

    @Published var projects: [StudioProject] {
        didSet { persist(projects, file: "projects.json") }
    }
    @Published private(set) var threads: [String: [StudioAgentMessage]] = [:] {
        didSet { persist(threads, file: "threads.json") }
    }
    @Published private(set) var storageError: String?
    private func persist<T: Encodable & Sendable>(_ value: T, file: String) {
        guard let root = Self.store else {
            storageError = "Le dossier des projets n’est pas accessible."
            return
        }
        storageQueue.async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                try JSONEncoder().encode(value).write(to: root.appendingPathComponent(file), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {
                Task { @MainActor in self?.storageError = "Enregistrement impossible. Vérifie l’espace libre sur ton iPhone." }
            }
        }
    }
    private func record(_ text: String, in id: String, fromUser: Bool = false) {
        guard projects.contains(where: { $0.id == id }) else { return }
        var messages = threads[id] ?? []
        messages.append(StudioAgentMessage(fromUser: fromUser, text: text))
        threads[id] = Array(messages.suffix(60))
    }
    func remove(_ id: String) {
        cancel(projectID: id)
        projects.removeAll { $0.id == id }
        threads[id] = nil
        statuses[id] = nil
        undo[id] = nil
    }
    @Published private(set) var busyProject: String?
    @Published private(set) var statuses: [String: String] = [:]
    @Published private(set) var undo: [String: (before: StudioProject, after: StudioProject)] = [:]
    private var activeTicket: UUID?
    private var discardResult = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private init() {
        let migrated = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([StudioProject].self, from: $0) } ?? []
        if let root = Self.store {
            let projectURL = root.appendingPathComponent("projects.json")
            projects = (try? Data(contentsOf: projectURL)).flatMap {
                try? JSONDecoder().decode([StudioProject].self, from: $0)
            } ?? migrated
            threads = (try? Data(contentsOf: root.appendingPathComponent("threads.json"))).flatMap {
                try? JSONDecoder().decode([String: [StudioAgentMessage]].self, from: $0)
            } ?? [:]
            if !FileManager.default.fileExists(atPath: projectURL.path), !migrated.isEmpty {
                persist(projects, file: "projects.json")
            }
        } else {
            projects = migrated
        }
        if let interrupted = UserDefaults.standard.string(forKey: Self.pendingKey) {
            let message = "La dernière demande a été interrompue. Tu peux la relancer."
            statuses[interrupted] = message
            record(message, in: interrupted)
            UserDefaults.standard.removeObject(forKey: Self.pendingKey)
        }
    }

    func run(_ value: String, project original: StudioProject, screenID: String) {
        let instruction = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty, activeTicket == nil, projects.contains(where: { $0.id == original.id }) else { return }
        let history = (threads[original.id] ?? []).suffix(4)
        record(String(instruction.prefix(1600)), in: original.id, fromUser: true)
        guard QwenLocalCodeRuntime.shared.isRuntimeLinked,
              let url = BackgroundModelDownloader.readyConversationModelURL else {
            updateStatus("Le moteur local n’est pas prêt. Vérifie Sarah Engine.", id: original.id)
            return
        }
        let compact = url.lastPathComponent == LegacyBundledModel.basename + ".gguf"
        guard instruction.count <= (compact ? 220 : 1600) else {
            updateStatus(compact
                ? "Avec le moteur léger, donne une consigne courte (220 caractères maximum)."
                : "Donne une consigne de 1 600 caractères maximum.", id: original.id)
            return
        }
        let current = original.screens.firstIndex { $0.id == screenID } ?? 0
        let board = original.screens[current]
        let system = """
        Tu es Raphaël. Modifie la maquette. Réponds uniquement par un tableau JSON.         op: project,screen+,screen,screen-,layer+,layer,layer-.         s=écran (défaut actif), i=calque; indices dès 1.         Champs text,kind(text/button/rect/circle),x,y,w,h,color(#RRGGBB),ink,font,dest(écran,0=aucun).         Ex: [{"op":"layer+","kind":"button","text":"Continuer"}]
        """
        let prompt = StudioAgentContext.prompt(project: original, active: current, instruction: instruction,
                                              recent: history.map { ($0.fromUser ? "Toi: " : "Agent: ") + $0.text },
                                              compact: compact)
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
                updateStatus(merge.hasConflicts
                    ? "Tes retouches ont la priorité. Aucun changement de Raphaël n’a été appliqué."
                    : "La maquette est déjà dans cet état.", id: original.id)
                return
            }
            undo[original.id] = (current, changed)
            projects[i] = changed
            let detail = StudioAgentContext.summary(before: current, after: changed)
            updateStatus(merge.hasConflicts
                ? "\(detail) Tes retouches ont la priorité."
                : detail, id: original.id)
        } catch {
            updateStatus("Aucun changement : " + error.localizedDescription, id: original.id)
        }
    }

    private func updateStatus(_ value: String, id: String) {
        statuses[id] = value
        record(value, in: id)
    }

    func cancel(projectID: String) {
        cancelResult(projectID: projectID, message: "Demande annulée. Raphaël n’appliquera pas le résultat.")
    }

    private func cancelResult(projectID: String, message: String) {
        guard busyProject == projectID, !discardResult else { return }
        discardResult = true
        updateStatus(message, id: projectID)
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

/// Le contexte est reconstruit à chaque demande depuis le document actuel, pas depuis une photo ni une copie périmée.
private enum StudioAgentContext {
    static func prompt(project: StudioProject, active: Int, instruction: String, recent: [String], compact: Bool) -> String {
        let board = project.screens[active]
        let index = Dictionary(project.screens.enumerated().map { ($0.element.id, $0.offset + 1) },
                               uniquingKeysWith: { first, _ in first })
        let directory = project.screens.enumerated().map { i, screen in
            "\(i + 1):\(screen.name.prefix(28))"
        }.joined(separator: ", ")
        let important = project.screens.indices.sorted { lhs, rhs in
            func score(_ position: Int) -> Int {
                let name = project.screens[position].name
                if !name.isEmpty, instruction.localizedCaseInsensitiveContains(name) { return 0 }
                return position == active ? 1 : 2
            }
            let left = score(lhs), right = score(rhs)
            return left == right ? lhs < rhs : left < right
        }
        let detail = important.map { s -> String in
            let page = project.screens[s]
            let layers = page.elements.enumerated().map { i, layer -> String in
                let base = "\(i + 1):\(layer.imageJPEG == nil ? layer.kind.rawValue : "image") \(layer.text.prefix(compact ? 12 : 44))"
                guard !compact else { return base }
                return base + " @\(Int(layer.x)),\(Int(layer.y)) \(Int(layer.w))x\(Int(layer.h)) \(layer.color)/\(layer.ink) f\(Int(layer.font)) >\(index[layer.to] ?? 0)"
            }.joined(separator: "; ")
            return "s\(s + 1) \(page.name.prefix(28)) \(Int(page.w))x\(Int(page.h)) \(page.bg): \(layers)"
        }.joined(separator: "\n")
        return """
        Projet : \(project.name.prefix(compact ? 22 : 80)). Écrans : \(directory.prefix(compact ? 75 : 320))
        Actif : \(active + 1) (\(Int(board.w))×\(Int(board.h))).\(StudioDuoPose.agentHint(for: board))
        \(detail.prefix(compact ? 110 : 1300))
        \(compact ? "" : String(recent.joined(separator: " | ").suffix(340)))
        Demande : \(instruction)
        """
    }

    static func summary(before: StudioProject, after: StudioProject) -> String {
        let changed = after.screens.filter { screen in !before.screens.contains(screen) }.map(\.name)
        let removed = before.screens.filter { screen in !after.screens.contains(where: { $0.id == screen.id }) }.map(\.name)
        var lines: [String] = []
        if before.name != after.name { lines.append("Projet renommé en « \(after.name) ».") }
        if !changed.isEmpty { lines.append("Écrans mis à jour : \(changed.joined(separator: ", ")).") }
        if !removed.isEmpty { lines.append("Écrans supprimés : \(removed.joined(separator: ", ")).") }
        return lines.isEmpty ? "Maquette mise à jour." : lines.joined(separator: " ")
    }
}


private enum StudioProjectCode {
    enum Invalid: LocalizedError {
        case format, limits, layer, link
        var errorDescription: String? {
            switch self {
            case .format: return "JSON invalide. Vérifie les guillemets, virgules et le format lam-studio-1."
            case .limits: return "Il faut un projet nommé, de 1 à 40 écrans, avec des dimensions et identifiants valides."
            case .layer: return "Un élément est hors de son écran, a une couleur invalide ou un identifiant répété."
            case .link: return "La destination d’un bouton doit être l’identifiant d’un autre écran."
            }
        }
    }

    static func display(_ project: StudioProject) throws -> String {
        var visible = project
        for i in visible.screens.indices {
            for j in visible.screens[i].elements.indices { visible.screens[i].elements[j].imageJPEG = nil }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(visible), as: UTF8.self)
    }

    static func apply(_ value: String, to previous: StudioProject) throws -> StudioProject {
        guard value.utf8.count <= 4_000_000,
              var decoded = try? JSONDecoder().decode(StudioProject.self, from: Data(value.utf8)),
              decoded.schema == "lam-studio-1" else { throw Invalid.format }
        func validName(_ s: String) -> Bool { !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && s.count <= 160 }
        func validID(_ s: String) -> Bool { !s.isEmpty && s.count <= 120 }
        func color(_ s: String) -> Bool {
            s.utf8.count == 7 && s.first == "#" && s.utf8.dropFirst().allSatisfy {
                (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
            }
        }
        decoded.id = previous.id
        guard validName(decoded.name), (1...40).contains(decoded.screens.count) else { throw Invalid.limits }
        let ids = Set(decoded.screens.map(\.id))
        guard ids.count == decoded.screens.count else { throw Invalid.limits }
        let originals = Dictionary(previous.screens.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for i in decoded.screens.indices {
            let screen = decoded.screens[i]
            guard validID(screen.id), validName(screen.name), color(screen.bg),
                  (200...1920).contains(screen.w), (260...2400).contains(screen.h),
                  screen.elements.count <= 160 else { throw Invalid.limits }
            guard Set(screen.elements.map(\.id)).count == screen.elements.count else { throw Invalid.layer }
            let old = Dictionary((originals[screen.id]?.elements ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for j in screen.elements.indices {
                let layer = screen.elements[j]
                guard validID(layer.id), color(layer.color), color(layer.ink), layer.text.count <= 3000,
                      (8...screen.w).contains(layer.w), (8...screen.h).contains(layer.h),
                      (0...max(0, screen.w - layer.w)).contains(layer.x),
                      (0...max(0, screen.h - layer.h)).contains(layer.y), (8...100).contains(layer.font),
                      layer.imageJPEG == nil else { throw Invalid.layer }
                guard layer.to.isEmpty || (layer.kind == .button && layer.to != screen.id && ids.contains(layer.to))
                else { throw Invalid.link }
                if layer.kind == .rect { decoded.screens[i].elements[j].imageJPEG = old[layer.id]?.imageJPEG }
            }
        }
        return decoded
    }
}

private enum StudioTheme {
    static let base = LAMInterfaceColors.background
    static let paper = LAMInterfaceColors.card
    static let ink = LAMInterfaceColors.ink
    static let rose = LAMInterfaceColors.accent
    static let pink = LAMInterfaceColors.rose
    static let grid = LAMInterfaceColors.surface
    static func fill(_ hex: String) -> Color {
        let n = UInt32(hex.dropFirst(), radix: 16) ?? 0x261f34
        return Color(red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
    }
    static func color(_ value: Binding<String>) -> Binding<Color> {
        Binding(get: { fill(value.wrappedValue) }, set: { color in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
            value.wrappedValue = String(format: "#%02x%02x%02x", Int(r * 255), Int(g * 255), Int(b * 255))
        })
    }
}

/// Éditeur natif, stockage et inférence locaux. Le format existant conserve ses quatre types de base.
@available(iOS 15.0, *)
@MainActor
struct LAMAppStudioView: View {
    private enum Route: Equatable { case editor, agent }
    @ObservedObject private var workspace = StudioWorkspace.shared
    @State private var selectedProject: String?
    @State private var actionProject: StudioProject?
    @State private var deletion: StudioProject?
    @State private var route: Route = .editor
    @State private var agentScreenID: String?
    @State private var importOpen = false
    private struct SimulatorLaunch: Identifiable {
        let id = UUID()
        let projectID: String?
        let screenID: String?
    }
    @State private var simulatorLaunch: SimulatorLaunch?
    @State private var errorText: String?

    init(incomingProjectID: String? = nil) {
        _selectedProject = State(initialValue: incomingProjectID)
    }

    var body: some View {
        Group {
            if let id = selectedProject, let project = workspace.projects.first(where: { $0.id == id }) {
                if route == .editor {
                    StudioNativeEditor(project: binding(project), workspace: workspace, initialScreen: agentScreenID,
                                       onAgent: { agentScreenID = $0; route = .agent },
                                       onSimulator: { openProjectSimulator(project.id, screenID: $0) })
                        .id(id).navigationTitle(project.name)
                } else {
                    StudioAgentThread(project: project, workspace: workspace, screenID: agentScreenID,
                                      onEditor: { route = .editor })
                        .id(id).navigationTitle("Raphaël")
                }
            } else {
                projectList.navigationTitle("Create App")
            }
        }
        .background(StudioTheme.base.ignoresSafeArea())
        .foregroundStyle(StudioTheme.ink)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                if selectedProject != nil {
                    Button { selectedProject = nil; agentScreenID = nil } label: {
                        Label("Mes projets", systemImage: "chevron.left")
                    }.font(.subheadline)
                }
            }
        }
        .navigationBarBackButtonHidden(selectedProject != nil)
        .confirmationDialog(actionProject?.name ?? "Projet", isPresented: Binding(
            get: { actionProject != nil }, set: { if !$0 { actionProject = nil } }
        ), titleVisibility: .visible, presenting: actionProject) { project in
            Button("Modifier") { open(project, route: .editor) }
            Button("Modifier avec l’agent") { open(project, route: .agent) }
            Button("Supprimer", role: .destructive) {
                DispatchQueue.main.async { deletion = project }
            }
        } message: { project in Text("\(project.screens.count) écran(s)") }
        .alert("Supprimer le projet entier ?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), presenting: deletion) { project in
            Button("Supprimer le projet", role: .destructive) { workspace.remove(project.id); deletion = nil }
            Button("Annuler", role: .cancel) { deletion = nil }
        } message: { project in
            Text("« \(project.name) », ses écrans et sa discussion liée seront supprimés définitivement.")
        }
        .fullScreenCover(item: $simulatorLaunch) { launch in simulatorContent(launch) }
        .fileImporter(isPresented: $importOpen, allowedContentTypes: [.json, LAMStudioImportType.project]) { result in
            guard case .success(let url) = result else { return }
            Task {
                let payload = await Task.detached(priority: .userInitiated) { LAMStudioIncomingFiles.read(url) }.value
                guard workspace.projects.count < 30 else {
                    errorText = "La limite est de 30 projets sur cet iPhone."
                    return
                }
                switch payload {
                case .project(var item):
                    item.id = UUID().uuidString
                    workspace.projects.append(item)
                    self.open(item, route: .editor)
                case .failure(let why): errorText = why
                case .html: errorText = "Les pages HTML s’ouvrent depuis Fichiers dans l’aperçu sécurisé."
                }
            }
        }
        .alert("Studio Maquettes", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK") { errorText = nil }
        } message: { Text(errorText ?? "") }
    }

    fileprivate nonisolated static func isValidImport(_ project: StudioProject) -> Bool {
        guard project.schema == "lam-studio-1", !project.screens.isEmpty,
              project.screens.count <= 40,
              Set(project.screens.map(\.id)).count == project.screens.count else { return false }
        return project.screens.allSatisfy(isValidImportedScreen)
    }

    private nonisolated static func isValidImportedScreen(_ screen: StudioScreen) -> Bool {
        guard (200.0...1920.0).contains(screen.w), (260.0...2400.0).contains(screen.h),
              screen.elements.count <= 160,
              Set(screen.elements.map(\.id)).count == screen.elements.count else { return false }
        return screen.elements.allSatisfy(isValidImportedLayer)
    }

    private nonisolated static func isValidImportedLayer(_ layer: StudioLayer) -> Bool {
        let geometry: [Double] = [layer.x, layer.y, layer.w, layer.h, layer.font]
        guard geometry.allSatisfy({ $0.isFinite && (0.0...2400.0).contains($0) }),
              layer.w >= 8, layer.h >= 8, layer.font >= 8 else { return false }
        guard let jpeg = layer.imageJPEG else { return true }
        return StudioImage.validJPEG(jpeg)
    }

    private func openProjectSimulator(_ projectID: String, screenID: String) {
        simulatorLaunch = SimulatorLaunch(projectID: projectID, screenID: screenID)
    }

    private func openDemoSimulator() {
        simulatorLaunch = SimulatorLaunch(projectID: nil, screenID: nil)
    }

    private func simulatorContent(_ launch: SimulatorLaunch) -> some View {
        let project = workspace.projects.first { $0.id == launch.projectID }
        return StudioHTMLSimulatorCover(project: project, screenID: launch.screenID).id(launch.id)
    }

    private var projectList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text("CREATE APP").font(.caption.bold()).tracking(1.7).foregroundStyle(StudioTheme.rose)
                Text("Mes projets").font(.largeTitle.bold())
                Text("Retrouve et modifie tes maquettes.").foregroundStyle(.secondary)
                if let error = workspace.storageError {
                    Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.orange)
                }
                if workspace.projects.isEmpty {
                    Button(action: create) {
                        VStack(spacing: 12) {
                            Image(systemName: "plus").font(.system(size: 28, weight: .semibold))
                                .frame(width: 68, height: 68).background(StudioTheme.pink, in: RoundedRectangle(cornerRadius: 19))
                            Text("Crée ton premier projet").font(.title3.bold())
                        }.frame(maxWidth: .infinity, minHeight: 285)
                    }.buttonStyle(.plain).accessibilityIdentifier("lam.app-studio.create-empty")
                } else {
                    HStack {
                        Text("\(workspace.projects.count) projet(s)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(action: create) { Label("Nouveau", systemImage: "plus").font(.subheadline.bold()) }.buttonStyle(.bordered)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                        ForEach(workspace.projects) { project in
                            Button { actionProject = project } label: {
                                VStack(alignment: .leading, spacing: 0) {
                                    ZStack {
                                        StudioTheme.pink
                                        if let cover = project.screens.first {
                                            StudioCanvas(board: cover).frame(width: 54, height: 87)
                                                .background(StudioTheme.paper)
                                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                                .rotationEffect(.degrees(-8))
                                                .shadow(color: .black.opacity(0.16), radius: 5, y: 3)
                                                .allowsHitTesting(false)
                                        }
                                    }.frame(height: 106)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(project.name).font(.subheadline.bold()).lineLimit(1)
                                        Text("\(project.screens.count) écran(s)").font(.caption).foregroundStyle(.secondary)
                                    }.padding(10)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                 .background(StudioTheme.paper, in: RoundedRectangle(cornerRadius: 15))
                                 .clipShape(RoundedRectangle(cornerRadius: 15))
                            }.buttonStyle(.plain).accessibilityIdentifier("lam.app-studio.project")
                        }
                    }
                }
                Button(action: openDemoSimulator) {
                    Label("Simulateur iPhone", systemImage: "iphone")
                }.buttonStyle(.bordered).accessibilityIdentifier("lam.app-studio.simulator")
                Button("Importer un projet (.lamstudio ou JSON)") { importOpen = true }.font(.subheadline)
            }.padding(20)
        }
    }

    private func binding(_ project: StudioProject) -> Binding<StudioProject> {
        Binding(get: { workspace.projects.first { $0.id == project.id } ?? project }, set: { value in
            guard let i = workspace.projects.firstIndex(where: { $0.id == project.id }) else { return }
            workspace.projects[i] = value
        })
    }

    private func open(_ project: StudioProject, route: Route) {
        agentScreenID = nil
        self.route = route
        selectedProject = project.id
    }

    private func create() {
        guard workspace.projects.count < 30 else { errorText = "La limite est de 30 projets sur cet iPhone."; return }
        let p = StudioProject()
        workspace.projects.append(p)
        open(p, route: .editor)
    }
}

@available(iOS 15.0, *)
@MainActor
private struct StudioAgentThread: View {
    let project: StudioProject
    @ObservedObject var workspace: StudioWorkspace
    let screenID: String?
    var onEditor: () -> Void
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "square.on.square")
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name).font(.subheadline.bold())
                    Text("\(project.screens.count) écran(s) · Projet lié").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Éditeur", action: onEditor).buttonStyle(.bordered)
            }.padding(14).foregroundStyle(StudioTheme.rose)
             .background(StudioTheme.pink)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if (workspace.threads[project.id] ?? []).isEmpty {
                            Text("Demande une amélioration à Raphaël. Chaque consigne repart de l’état actuel de ta maquette.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(workspace.threads[project.id] ?? []) { line in
                            VStack(alignment: .leading, spacing: 4) {
                                if !line.fromUser { Text("Raphaël").font(.caption.bold()) }
                                Text(line.text).font(.subheadline).textSelection(.enabled)
                            }.padding(11)
                             .background(line.fromUser ? StudioTheme.pink : StudioTheme.paper, in: RoundedRectangle(cornerRadius: 13))
                             .frame(maxWidth: .infinity, alignment: line.fromUser ? .trailing : .leading)
                        }
                        if workspace.isApplyingResult(to: project.id) {
                            HStack {
                                ProgressView()
                                Text("Raphaël travaille…").font(.footnote)
                                Spacer()
                                Button("Arrêter") { workspace.cancel(projectID: project.id) }.font(.footnote)
                            }
                        }
                        if workspace.canUndo(project) {
                            Button("Annuler le dernier changement de Raphaël") { workspace.undoAgent(project) }
                                .font(.footnote)
                        }
                        Color.clear.frame(height: 1).id("studio-thread-end")
                    }.padding(14)
                }
                .onAppear { reader.scrollTo("studio-thread-end", anchor: .bottom) }
                .onChange(of: workspace.threads[project.id]?.last?.id) { _ in
                    withAnimation { reader.scrollTo("studio-thread-end", anchor: .bottom) }
                }
            }
            HStack(spacing: 8) {
                TextField("Demande une amélioration…", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
                    .accessibilityIdentifier("lam.app-studio.agent.prompt")
                Button(action: send) { Label("Envoyer", systemImage: "arrow.up").labelStyle(.iconOnly) }
                    .buttonStyle(.borderedProminent).tint(StudioTheme.rose)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || workspace.busyProject != nil)
                    .accessibilityIdentifier("lam.app-studio.agent.run")
            }.padding(12)
        }
    }

    private func send() {
        guard workspace.busyProject == nil, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        workspace.run(draft, project: project, screenID: screenID ?? project.screens[0].id)
        draft = ""
    }
}

private enum StudioImage {
    static let maxBytes = 180_000
    static func source(_ data: Data) -> CGImageSource? {
        CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
    }
    static func validJPEG(_ data: Data) -> Bool {
        guard data.count <= maxBytes, data.starts(with: [0xff, 0xd8]), let source = source(data),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? NSNumber, let h = props[kCGImagePropertyPixelHeight] as? NSNumber
        else { return false }
        return (1...1024).contains(w.intValue) && (1...1024).contains(h.intValue)
    }

    static func read(url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let count = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard count > 0, count <= 20_000_000,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw CocoaError(.fileReadTooLarge)
        }
        for pixels in [1024, 800, 640] {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: pixels] as [CFString: Any]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { continue }
            let target = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(target as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
            if CGImageDestinationFinalize(destination), target.length <= maxBytes { return target as Data }
        }
        throw CocoaError(.fileReadCorruptFile)
    }
}

/// Studio design viewports, not simulator points, safe areas, or App Store image sizes.
private enum StudioDuoPose: String, CaseIterable, Identifiable {
    case folded, unfolded

    var id: String { rawValue }
    var title: LocalizedStringKey { self == .folded ? "Plié" : "Déplié" }

    // https://www.apple.com/iphone-duo/specs/
    // The inside display is presented in its natural open landscape posture.
    var displayPixels: CGSize {
        self == .folded ? CGSize(width: 1398, height: 2034) : CGSize(width: 2670, height: 1878)
    }

    /// Integer board units at one-third of the physical resolution; not UIKit points.
    var boardSize: CGSize {
        CGSize(width: displayPixels.width / 3, height: displayPixels.height / 3)
    }

    static func agentHint(for board: StudioScreen) -> String {
        guard let pose = allCases.first(where: {
            Double($0.boardSize.width) == board.w && Double($0.boardSize.height) == board.h
        }) else { return "" }
        let name = pose == .folded ? "plié" : "déplié (paysage)"
        return " iPhone Duo \(name). Garde ce format sauf demande explicite ; adapte les commandes à cet espace."
    }

    static func aspectFit(_ content: CGSize, in bounds: CGSize) -> CGSize {
        guard content.width > 0, content.height > 0,
              bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(bounds.width / content.width, bounds.height / content.height)
        return CGSize(width: content.width * scale, height: content.height * scale)
    }
}

@available(iOS 15.0, *)
@MainActor
private struct StudioNativeEditor: View {
    private enum Inspector: String, Identifiable {
        case layer, layers, screen
        var id: String { rawValue }
    }
    @Binding var project: StudioProject
    @ObservedObject var workspace: StudioWorkspace
    let initialScreen: String?
    var onAgent: (String) -> Void
    var onSimulator: (String) -> Void
    @State private var screenID: String?
    @State private var layerID: String?
    @State private var testingPrototype = false
    @State private var phoneShowsPrototype = true
    @State private var previewScreenID: String?
    @State private var showsDuoPreview = false
    @State private var duoPose: StudioDuoPose = .folded
    @State private var exportOpen = false
    @State private var exportDocument: StudioJSONDocument?
    @State private var exportType: UTType = .json
    @State private var exportName = "maquette-lam"
    @State private var imageOpen = false
    @State private var imageError = false
    @State private var importerScreen: String?
    @State private var inspector: Inspector?
    @State private var confirmScreenDeletion = false
    @State private var zoom: CGFloat = 1
    @State private var codeMode = false
    @State private var codeDraft = ""
    @State private var codeBase: StudioProject?
    @State private var codeNotice: String?
    @State private var cleanCode = ""
    @State private var codeRequest = ""

    private var position: Int { project.screens.firstIndex { $0.id == (screenID ?? initialScreen) } ?? 0 }
    private var screen: StudioScreen { project.screens[position] }
    private var layer: StudioLayer? { screen.elements.first { $0.id == layerID } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                modeButton("View", symbol: "rectangle.on.rectangle", code: false)
                modeButton("Code", symbol: "chevron.left.forwardslash.chevron.right", code: true)
            }.padding(4).background(StudioTheme.grid, in: RoundedRectangle(cornerRadius: 10))
             .padding(.horizontal, 12).padding(.bottom, 5)
            ZStack {
                // Keep the virtual phone and its simulated app state alive while editing Code.
                visualPane
                    .opacity(codeMode ? 0 : 1)
                    .allowsHitTesting(!codeMode)
                    .accessibilityHidden(codeMode)
                if codeMode { codePane }
            }
        }
        .background(StudioTheme.base)
        .onAppear { if screenID == nil { screenID = initialScreen } }
        .onChange(of: project) { updated in
            guard let baseline = codeBase, updated != baseline else { return }
            if codeDraft == cleanCode { refreshCode() }
            else { codeNotice = "Le projet a changé. Ton brouillon est conservé ; recharge la dernière version pour l’appliquer." }
        }
    }

    private func modeButton(_ label: LocalizedStringKey, symbol: String, code: Bool) -> some View {
        Button {
            if code && !codeMode && codeBase == nil { refreshCode() }
            codeMode = code
        } label: {
            Label(label, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(codeMode == code ? StudioTheme.paper : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
         .accessibilityAddTraits(codeMode == code ? .isSelected : [])
         .accessibilityIdentifier(code ? "lam.app-studio.code-tab" : "lam.app-studio.view-tab")
    }

    private var codePane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Code de la maquette").font(.headline)
                Spacer(minLength: 4)
                Menu {
                    ForEach(project.screens) { item in
                        Button {
                            screenID = item.id
                            layerID = nil
                        } label: {
                            if item.id == screen.id { Label(item.name, systemImage: "checkmark") }
                            else { Text(item.name) }
                        }
                    }
                } label: {
                    Label(screen.name, systemImage: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .accessibilityLabel("Page active : " + screen.name)
                .accessibilityIdentifier("lam.app-studio.code-page")
            }
            Text("Modifie le document LAM JSON. Appliquer met à jour le dessin. Ce code décrit les écrans et leurs liens ; il n’exécute pas de Swift.")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $codeDraft)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never).disableAutocorrection(true)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityIdentifier("lam.app-studio.code-editor")
            if let codeNotice { Text(codeNotice).font(.footnote).foregroundStyle(StudioTheme.rose) }
            HStack {
                TextField("Consigne pour Raphaël…", text: $codeRequest)
                    .textFieldStyle(.roundedBorder).font(.caption)
                    .accessibilityIdentifier("lam.app-studio.code-agent-prompt")
                if workspace.isApplyingResult(to: project.id) {
                    ProgressView().accessibilityLabel("Raphaël travaille")
                    Button("Arrêter") { workspace.cancel(projectID: project.id) }.font(.caption)
                } else {
                    Button(action: askAgentInCode) {
                        Label("Demander à Raphaël", systemImage: "sparkles").labelStyle(.iconOnly)
                    }.buttonStyle(.bordered)
                     .disabled(codeRequest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || workspace.busyProject != nil)
                     .accessibilityIdentifier("lam.app-studio.code-agent-send")
                }
            }
            if let status = workspace.statuses[project.id] {
                Label(status, systemImage: workspace.isApplyingResult(to: project.id) ? "sparkles" : "checkmark.bubble")
                    .font(.caption).lineLimit(2).foregroundStyle(StudioTheme.rose)
                    .accessibilityIdentifier("lam.app-studio.code-agent-status")
            }
            HStack {
                Button("Recharger depuis View") { refreshCode() }.buttonStyle(.bordered)
                Spacer()
                Button("Appliquer", action: applyCode).buttonStyle(.borderedProminent).tint(StudioTheme.rose)
                    .accessibilityIdentifier("lam.app-studio.apply-code")
            }
        }.padding(12)
    }

    private func refreshCode() {
        do {
            codeDraft = try StudioProjectCode.display(project)
            cleanCode = codeDraft
            codeBase = project
            codeNotice = nil
        } catch { codeNotice = "Impossible d’afficher le code de ce projet." }
    }

    private func askAgentInCode() {
        let request = codeRequest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, workspace.busyProject == nil else { return }
        workspace.run(request, project: project, screenID: screen.id)
        codeRequest = ""
    }

    private func applyCode() {
        guard project == codeBase else {
            codeNotice = "Le projet a changé depuis l’ouverture de ce code. Recharge la version actuelle avant d’appliquer."
            return
        }
        do {
            project = try StudioProjectCode.apply(codeDraft, to: project)
            refreshCode()
            codeMode = false
        } catch { codeNotice = error.localizedDescription }
    }

    private var visualPane: some View {
        VStack(spacing: 0) {
            visualPaneHeader
            phoneWorkspace
            visualPaneScreens
            Divider()
            visualPaneInspectorButton
            Divider()
            visualPaneToolbar
        }
        .background(StudioTheme.base)
        .onAppear { if screenID == nil { screenID = initialScreen } }
        .fullScreenCover(item: $inspector) { kind in
            NavigationView { inspectorContents(kind)
                .navigationTitle(LocalizedStringKey(kind == .layers ? "Calques" : "Propriétés")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { inspector = nil } } }
            }.navigationViewStyle(.stack)
        }
        .fileExporter(isPresented: $exportOpen, document: exportDocument, contentType: exportType, defaultFilename: exportName) { _ in }
        .fileImporter(isPresented: $imageOpen, allowedContentTypes: [.image]) { result in
            importStudioImage(result)
        }
        .alert("Image non importée", isPresented: $imageError) {
            Button("OK") {}
        } message: { Text("Choisis un fichier image valide de 20 Mo maximum. Les images du projet ne peuvent pas dépasser 4 Mo une fois optimisées.") }
    }

    private var visualPaneHeader: some View {
        HStack {
            Text(phoneShowsPrototype ? phoneScreen.name : "iPhone").lineLimit(1).font(.caption.bold())
            Spacer()
            if phoneShowsPrototype {
                Text("\(Int(phoneScreen.w)) × \(Int(phoneScreen.h))").font(.caption.monospacedDigit())
            }
            Button {
                showInlinePrototype(testing: phoneShowsPrototype && !testingPrototype)
            } label: {
                Text(!phoneShowsPrototype ? "Maquette" : testingPrototype ? "Modifier" : "Tester")
                    .font(.caption.bold())
            }.buttonStyle(.bordered).tint(StudioTheme.rose)
             .accessibilityIdentifier("lam.app-studio.inline-mode")
            Menu {
                Button { showInlinePrototype(testing: true) } label: {
                    Label("Tester la maquette", systemImage: "play.fill")
                }
                .accessibilityIdentifier("lam.app-studio.preview")
                Button {
                    if showsDuoPreview {
                        showsDuoPreview = false
                    } else {
                        showsDuoPreview = true
                    }
                } label: {
                    Label(showsDuoPreview ? "Revenir à l’aperçu standard" : "Aperçu iPhone Duo",
                          systemImage: showsDuoPreview ? "iphone" : "rectangle.on.rectangle")
                }
                .accessibilityIdentifier("lam.app-studio.duo-preview")
                Button { onSimulator(phoneScreen.id) } label: {
                    Label("Simulateur iPhone", systemImage: "iphone")
                }
                .accessibilityIdentifier("lam.app-studio.project-simulator")
            } label: {
                Label("Aperçu", systemImage: "play.fill").font(.caption.bold())
            }.buttonStyle(.bordered).tint(StudioTheme.rose)
        }.padding(.horizontal, 12).padding(.vertical, 6)
         .background(StudioTheme.paper)
    }

    private var visualPaneScreens: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Text("Écrans").font(.caption.bold()).foregroundStyle(.secondary)
                ForEach(project.screens) { item in
                    Button(item.name) {
                        screenID = item.id
                        layerID = nil
                        showInlinePrototype(testing: false)
                    }.font(.caption)
                        .padding(6).background(item.id == screen.id ? StudioTheme.pink : StudioTheme.grid,
                                                in: RoundedRectangle(cornerRadius: 7))
                }
                Button {
                    addScreen()
                    showInlinePrototype(testing: false)
                } label: {
                    Image(systemName: "plus").padding(5)
                }.accessibilityLabel("Ajouter un écran")
            }.padding(.horizontal, 10).padding(.vertical, 7)
        }
    }

    private var visualPaneInspectorButton: some View {
        Button {
            inspector = layer == nil ? .screen : .layer
        } label: {
            HStack(spacing: 8) {
                Image(systemName: layer?.imageJPEG == nil ? layer?.kind.image ?? "iphone" : "photo")
                VStack(alignment: .leading, spacing: 3) {
                    Text(layer?.imageJPEG != nil ? "Image" : layer?.kind.title ?? "Réglages de l’écran").font(.subheadline.bold())
                    if let layer, !layer.text.isEmpty { Text(layer.text).font(.caption).lineLimit(1).foregroundStyle(.secondary) }
                }
                Spacer()
                if let layer, layer.kind == .button, let target = project.screens.first(where: { $0.id == layer.to }) {
                    Text("Ouvre : \(target.name)").font(.caption).lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.caption)
            }.padding(.horizontal, 12).padding(.vertical, 9)
        }.buttonStyle(.plain)
         .disabled(!canEditPrototype)
         .background(StudioTheme.paper)
    }

    private var visualPaneToolbar: some View {
        HStack(spacing: 2) {
            tool("Texte", "textformat") { add(.text) }
            tool("Image", "photo") { importerScreen = screen.id; imageOpen = true }
            tool("Bouton", "button.horizontal") { add(.button) }.accessibilityIdentifier("lam.app-studio.add-button")
            Menu {
                Button("Rectangle") { add(.rect) }
                Button("Cercle") { add(.circle) }
            } label: { toolLabel("Forme", "square.on.circle") }
            tool("Calques", "square.3.layers.3d") { inspector = .layers }
            tool("Agent", "sparkles") { onAgent(screen.id) }.accessibilityIdentifier("lam.app-studio.open-agent")
        }.foregroundStyle(StudioTheme.rose).padding(.horizontal, 6).padding(.vertical, 6)
         .disabled(!canEditPrototype)
    }

    private func importStudioImage(_ result: Result<URL, Error>) {
        guard case .success(let url) = result, let target = importerScreen else { return }
        Task {
            let read = await Task.detached(priority: .userInitiated) { try? StudioImage.read(url: url) }.value
            guard let read,
                  let i = project.screens.firstIndex(where: { $0.id == target }),
                  project.screens[i].elements.count < 160,
                  projectImageBytes + read.count <= 4_000_000
            else { imageError = true; return }
            add(.rect, image: read, screenIndex: i)
        }
    }

    private var projectImageBytes: Int {
        var bytes = 0
        for screen in project.screens {
            for element in screen.elements {
                bytes += element.imageJPEG?.count ?? 0
            }
        }
        return bytes
    }

    private var canEditPrototype: Bool { phoneShowsPrototype && !testingPrototype }
    private var phoneScreen: StudioScreen {
        guard testingPrototype else { return screen }
        return project.screens.first(where: { $0.id == previewScreenID }) ?? project.screens.first ?? screen
    }

    private func showInlinePrototype(testing: Bool) {
        previewScreenID = testing ? screen.id : nil
        testingPrototype = testing
        phoneShowsPrototype = true
    }

    @ViewBuilder private var phoneWorkspace: some View {
        if showsDuoPreview {
            StudioDuoPreview(project: project, board: phoneScreen, screenID: $previewScreenID,
                             pose: $duoPose, selectedID: layerID, editing: canEditPrototype,
                             onSelect: { layerID = $0 }, onDrag: move)
        } else {
            standardPhoneWorkspace
        }
    }

    private var standardPhoneWorkspace: some View {
        ZStack(alignment: .bottomTrailing) {
            StudioTheme.grid
            if let file = StudioHTMLPhone.bundledFile {
                StudioInstantPhone(file: file, project: project, screenID: phoneScreen.id,
                                editing: !testingPrototype, selectedID: layerID,
                                show: phoneShowsPrototype, receive: handlePhoneEvent)
                    .scaleEffect(zoom)
                    .accessibilityIdentifier("lam.app-studio.phone-canvas")
            } else {
                LAMNativePhoneSimulator(
                    prototype: LAMSimPrototype(name: project.name, content: AnyView(phoneProject)),
                    embedded: true, viewportZoom: zoom, prototypeVisibility: $phoneShowsPrototype
                ).accessibilityIdentifier("lam.app-studio.phone-canvas")
            }
            HStack(spacing: 5) {
                Button { zoom = max(0.65, zoom - 0.1) } label: { Image(systemName: "minus") }
                    .accessibilityLabel("Réduire le zoom")
                Text("\(Int(zoom * 100)) %").font(.caption2.monospacedDigit())
                Button { zoom = min(1.0, zoom + 0.1) } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Agrandir")
            }
            .font(.caption).padding(5)
            .background(StudioTheme.paper, in: RoundedRectangle(cornerRadius: 5))
            .padding(9)
        }
        .clipped()
        .frame(minHeight: 155)
    }

    private func handlePhoneEvent(_ event: StudioHTMLPhone.Event) {
        switch event {
        case .visibility(let visible):
            if phoneShowsPrototype != visible { phoneShowsPrototype = visible }
        case .page(let id):
            guard testingPrototype, project.screens.contains(where: { $0.id == id }) else { return }
            previewScreenID = id
        case .select(let id):
            guard canEditPrototype, screen.elements.contains(where: { $0.id == id }) else { return }
            layerID = id
        case .clear:
            if canEditPrototype { layerID = nil }
        case .move(let id, let x, let y):
            guard canEditPrototype, x.isFinite, y.isFinite,
                  screen.elements.contains(where: { $0.id == id }) else { return }
            move(id, x, y)
            layerID = id
        }
    }

    @ViewBuilder private var phoneProject: some View {
        if testingPrototype {
            StudioSimulatorProjectPreview(project: project, screenID: $previewScreenID)
        } else {
            StudioCanvas(board: screen, selectedID: layerID, onSelect: { layerID = $0 }, onDrag: move)
                .id(screen.id)
        }
    }

    private func toolLabel(_ title: LocalizedStringKey, _ symbol: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 17))
            Text(title).font(.system(size: 9, weight: .semibold)).lineLimit(1)
        }.frame(maxWidth: .infinity, minHeight: 37)
    }
    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { toolLabel(LocalizedStringKey(title), symbol) }.buttonStyle(.plain)
    }

    @ViewBuilder private func inspectorContents(_ kind: Inspector) -> some View {
        Form {
            if kind == .layers {
                if screen.elements.isEmpty { Text("Aucun calque.").foregroundStyle(.secondary) }
                ForEach(Array(screen.elements.reversed())) { layer in
                    Button {
                        layerID = layer.id
                        inspector = nil
                    } label: {
                        Label(layer.text.isEmpty ? (layer.imageJPEG == nil ? layer.kind.title : "Image") : layer.text,
                              systemImage: layer.imageJPEG == nil ? layer.kind.image : "photo")
                    }
                }
            } else if kind == .layer, let current = layer {
                Section("Calque") {
                    if current.kind == .text || current.kind == .button {
                        TextField("Texte du calque", text: binding(current, \.text))
                        Stepper("Taille du texte : \(Int(current.font))", value: binding(current, \.font), in: 8...100, step: 1)
                    }
                    if current.imageJPEG == nil {
                        ColorPicker("Couleur", selection: StudioTheme.color(binding(current, \.color)), supportsOpacity: false)
                    }
                    if current.kind == .button {
                        ColorPicker("Couleur du texte", selection: StudioTheme.color(binding(current, \.ink)), supportsOpacity: false)
                        Picker("Ouvrir", selection: binding(current, \.to)) {
                            Text("Aucun écran").tag("")
                            ForEach(project.screens.filter { $0.id != screen.id }) { Text($0.name).tag($0.id) }
                        }
                    }
                    Stepper("X : \(Int(current.x))", value: binding(current, \.x), in: 0...max(0, screen.w - current.w), step: 4)
                    Stepper("Y : \(Int(current.y))", value: binding(current, \.y), in: 0...max(0, screen.h - current.h), step: 4)
                    Stepper("Largeur : \(Int(current.w))", value: binding(current, \.w), in: 8...screen.w, step: 4)
                    Stepper("Hauteur : \(Int(current.h))", value: binding(current, \.h), in: 8...screen.h, step: 4)
                }
                Section("Ordre") {
                    Button("Monter d’un niveau") { reorder(current.id, by: 1) }
                    Button("Descendre d’un niveau") { reorder(current.id, by: -1) }
                    Button("Dupliquer") { duplicate(current) }
                }
                Button("Supprimer le calque", role: .destructive) {
                    project.screens[position].elements.removeAll { $0.id == current.id }; layerID = nil; inspector = nil
                }
            } else {
                Section("Projet") {
                    TextField("Nom du projet", text: $project.name)
                    Button("Exporter le projet LAM") { export(.lam) }
                    Button("Exporter le JSON compatible") { export(.json) }
                    Button("Exporter l’écran pour Figma (SVG)") { export(.svg) }
                    Text("Le SVG contient les formes, textes et images de cet écran. Les liens entre écrans et interactions ne sont pas inclus.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if project.screens.contains(where: { $0.elements.contains(where: { $0.imageJPEG != nil }) }) {
                        Text("Le projet et le SVG conservent les images. Dans l’ancien importeur JSON pour Figma, elles apparaissent comme des blocs.").font(.footnote)
                    }
                }
                Section("Écran") {
                    TextField("Nom de l’écran", text: $project.screens[position].name)
                    ColorPicker("Fond de l’écran", selection: StudioTheme.color($project.screens[position].bg), supportsOpacity: false)
                    Menu("Format de l’écran") {
                        Button("iPhone compact · 375 × 667") { resize(375, 667) }
                        Button("iPhone standard · 390 × 844") { resize(390, 844) }
                        Button("iPhone grand · 430 × 932") { resize(430, 932) }
                        Button("iPhone Duo plié · 466 × 678") { resizeForDuo(.folded) }
                        Button("iPhone Duo déplié · 890 × 626") { resizeForDuo(.unfolded) }
                    }
                    Button("Dupliquer l’écran", action: duplicateScreen)
                    Button("Supprimer l’écran", role: .destructive) { confirmScreenDeletion = true }.disabled(project.screens.count <= 1)
                }
            }
        }
        .alert("Supprimer cet écran ?", isPresented: $confirmScreenDeletion) {
            Button("Supprimer", role: .destructive, action: deleteScreen)
            Button("Annuler", role: .cancel) {}
        } message: { Text("Les boutons qui ouvrent cet écran seront déconnectés.") }
    }

    private func binding<T>(_ model: StudioLayer, _ key: WritableKeyPath<StudioLayer, T>) -> Binding<T> {
        let board = screen.id
        return Binding(get: {
            project.screens.first(where: { $0.id == board })?.elements
                .first(where: { $0.id == model.id }).map { $0[keyPath: key] } ?? model[keyPath: key]
        }, set: { value in
            guard let i = project.screens.firstIndex(where: { $0.id == board }),
                  let j = project.screens[i].elements.firstIndex(where: { $0.id == model.id }) else { return }
            var changed = project.screens[i].elements[j]
            changed[keyPath: key] = value
            changed.x = max(0, min(changed.x, project.screens[i].w - changed.w))
            changed.y = max(0, min(changed.y, project.screens[i].h - changed.h))
            project.screens[i].elements[j] = changed
        })
    }

    private func move(_ id: String, _ x: Double, _ y: Double) {
        guard let j = screen.elements.firstIndex(where: { $0.id == id }) else { return }
        var element = screen.elements[j]; element.x = x; element.y = y
        project.screens[position].elements[j] = element
        layerID = id
    }
    private func add(_ kind: StudioLayer.Kind, image: Data? = nil, screenIndex: Int? = nil) {
        let i = screenIndex ?? position
        let board = project.screens[i]
        guard board.elements.count < 160 else { return }
        var node = StudioLayer(kind: kind); node.imageJPEG = image
        if image != nil { node.w = 210; node.h = 145 }
        node.w = min(node.w, board.w - 36)
        node.y = min(70 + Double(board.elements.count) * 22, board.h - node.h)
        project.screens[i].elements.append(node)
        screenID = board.id; layerID = node.id
    }
    private func reorder(_ id: String, by direction: Int) {
        guard let j = screen.elements.firstIndex(where: { $0.id == id }),
              screen.elements.indices.contains(j + direction) else { return }
        project.screens[position].elements.swapAt(j, j + direction)
    }
    private func duplicate(_ layer: StudioLayer) {
        guard screen.elements.count < 160, layer.imageJPEG == nil else { return }
        var next = layer; next.id = UUID().uuidString
        next.x = max(0, min(next.x + 12, screen.w - next.w))
        next.y = max(0, min(next.y + 12, screen.h - next.h))
        project.screens[position].elements.append(next); layerID = next.id; inspector = nil
    }
    private func addScreen() {
        guard project.screens.count < 40 else { return }
        var next = StudioScreen(); next.name = "Écran \(project.screens.count + 1)"
        project.screens.append(next); screenID = next.id; layerID = nil
    }
    private func resizeForDuo(_ pose: StudioDuoPose) {
        // Explicit editor action only. Folding the preview does not edit or save the board.
        resize(Double(pose.boardSize.width), Double(pose.boardSize.height))
    }

    private func resize(_ width: Double, _ height: Double) {
        var next = screen
        next.w = width; next.h = height
        for i in next.elements.indices {
            next.elements[i].w = min(next.elements[i].w, width)
            next.elements[i].h = min(next.elements[i].h, height)
            next.elements[i].x = max(0, min(next.elements[i].x, width - next.elements[i].w))
            next.elements[i].y = max(0, min(next.elements[i].y, height - next.elements[i].h))
        }
        project.screens[position] = next
    }
    private func duplicateScreen() {
        guard project.screens.count < 40, !screen.elements.contains(where: { $0.imageJPEG != nil }) else { return }
        var next = screen; next.id = UUID().uuidString; next.name += " · Copie"
        for i in next.elements.indices { next.elements[i].id = UUID().uuidString }
        project.screens.append(next); screenID = next.id; layerID = nil; inspector = nil
    }
    private func deleteScreen() {
        guard project.screens.count > 1 else { return }
        let removed = screen.id
        var draft = project
        draft.screens.removeAll { $0.id == removed }
        for i in draft.screens.indices {
            for j in draft.screens[i].elements.indices where draft.screens[i].elements[j].to == removed {
                draft.screens[i].elements[j].to = ""
            }
        }
        project = draft; screenID = draft.screens[0].id; layerID = nil; inspector = nil
    }
    private enum Export: Equatable { case lam, json, svg }

    private func export(_ format: Export) {
        let data: Data
        switch format {
        case .svg:
            exportType = LAMStudioImportType.svg
            exportName = "ecran-lam"
            data = StudioSVG.encode(screen)
        case .lam, .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let encoded = try? encoder.encode(project) else { return }
            exportType = format == .lam ? LAMStudioImportType.project : .json
            exportName = "maquette-lam"
            data = encoded
        }
        inspector = nil
        exportDocument = StudioJSONDocument(data)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { exportOpen = true }
    }
}

/// The same live project canvas used by the editor, scaled to the simulated phone.
@available(iOS 15.0, *)
private struct StudioDuoPreview: View {
    let project: StudioProject
    let board: StudioScreen
    @Binding var screenID: String?
    @Binding var pose: StudioDuoPose
    let selectedID: String?
    let editing: Bool
    var onSelect: (String?) -> Void
    var onDrag: (String, Double, Double) -> Void

    var body: some View {
        VStack(spacing: 4) {
            Picker("Position de l’iPhone Duo", selection: $pose) {
                ForEach(StudioDuoPose.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("lam.app-studio.duo-pose")
            GeometryReader { geo in
                let display = StudioDuoPose.aspectFit(pose.displayPixels, in: CGSize(
                    width: max(0, geo.size.width - 16), height: max(0, geo.size.height - 16)
                ))
                let artwork = StudioDuoPose.aspectFit(
                    CGSize(width: CGFloat(board.w), height: CGFloat(board.h)), in: display
                )
                StudioCanvas(board: board,
                             selectedID: editing ? selectedID : nil,
                             onSelect: editing ? onSelect : nil,
                             onDrag: editing ? onDrag : nil,
                             onLink: editing ? nil : openLinkedScreen)
                .frame(width: artwork.width, height: artwork.height)
                .frame(width: display.width, height: display.height)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(.white.opacity(0.35), lineWidth: 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .padding(3)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 15))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("lam.app-studio.duo-display")
            }
            Text("Cadre iPhone Duo · aperçu de la maquette")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(StudioTheme.grid)
        .frame(minHeight: 155)
    }

    private func openLinkedScreen(_ destination: String) {
        guard project.screens.contains(where: { $0.id == destination }) else { return }
        screenID = destination
    }
}

@available(iOS 15.0, *)
private struct StudioSimulatorProjectPreview: View {
    let project: StudioProject
    @Binding var screenID: String?

    var body: some View {
        if let item = project.screens.first(where: { $0.id == screenID }) ?? project.screens.first {
            StudioCanvas(board: item, onLink: { destination in
                guard project.screens.contains(where: { $0.id == destination }) else { return }
                screenID = destination
            })
        }
    }
}

@available(iOS 15.0, *)
private struct StudioCanvas: View {
    let board: StudioScreen
    var selectedID: String?
    var onSelect: ((String?) -> Void)?
    var onDrag: ((String, Double, Double) -> Void)?
    var onLink: ((String) -> Void)?
    @GestureState private var drag: Drag?
    private struct Drag { let id: String; let offset: CGSize }

    var body: some View {
        GeometryReader { geo in
            let unit = CGSize(width: geo.size.width / max(1, CGFloat(board.w)),
                              height: geo.size.height / max(1, CGFloat(board.h)))
            ZStack(alignment: .topLeading) {
                StudioTheme.fill(board.bg).onTapGesture { onSelect?(nil) }
                ForEach(board.elements) { element in
                    layer(element, unit: unit)
                        .overlay {
                            if selectedID == element.id {
                                RoundedRectangle(cornerRadius: 4).stroke(Color.purple, lineWidth: 1.5)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onSelect?(element.id)
                            if element.kind == .button, !element.to.isEmpty { onLink?(element.to) }
                        }
                        .gesture(DragGesture(minimumDistance: 4).updating($drag) { state, value, _ in
                            value = Drag(id: element.id, offset: state.translation)
                        }.onEnded { v in
                            guard let onDrag, unit.width > 0, unit.height > 0 else { return }
                            let final = origin(element, translation: v.translation, unit: unit)
                            onDrag(element.id, final.x, final.y)
                        }, including: onDrag == nil ? .none : .all)
                        .offset(x: CGFloat(origin(element, translation: drag?.id == element.id ? drag?.offset : nil, unit: unit).x) * unit.width,
                                y: CGFloat(origin(element, translation: drag?.id == element.id ? drag?.offset : nil, unit: unit).y) * unit.height)
                        .accessibilityLabel(element.text.isEmpty ? element.kind.title : element.text)
                        .accessibilityAddTraits(element.kind == .button && onLink != nil && !element.to.isEmpty ? .isButton : [])
                }
            }.frame(width: geo.size.width, height: geo.size.height)
             .clipped().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func origin(_ layer: StudioLayer, translation: CGSize?, unit: CGSize) -> (x: Double, y: Double) {
        guard let translation, unit.width > 0, unit.height > 0 else { return (layer.x, layer.y) }
        return (max(0, min(board.w - layer.w, layer.x + Double(translation.width / unit.width))),
                max(0, min(board.h - layer.h, layer.y + Double(translation.height / unit.height))))
    }

    private func layer(_ e: StudioLayer, unit: CGSize) -> some View {
        let scale = min(unit.width, unit.height)
        return ZStack {
            if let data = e.imageJPEG, let bitmap = UIImage(data: data) {
                Image(uiImage: bitmap).resizable().scaledToFill()
            } else if e.kind == .circle {
                Ellipse().fill(StudioTheme.fill(e.color))
            } else if e.kind != .text {
                RoundedRectangle(cornerRadius: e.kind == .button ? 12 * scale : 9 * scale)
                    .fill(StudioTheme.fill(e.color))
            }
            if e.kind == .text || e.kind == .button {
                Text(e.text)
                    .font(.system(size: CGFloat(e.font) * scale, weight: .semibold))
                    .foregroundStyle(StudioTheme.fill(e.kind == .text ? e.color : e.ink))
                    .frame(maxWidth: .infinity, alignment: e.kind == .text ? .leading : .center)
            }
        }.frame(width: CGFloat(e.w) * unit.width, height: CGFloat(e.h) * unit.height).clipped()
    }
}

@available(iOS 15.0, *)
private struct StudioHTMLSimulatorCover: View {
    @Environment(\.dismiss) private var dismiss
    let project: StudioProject?
    let screenID: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: { Label("Studio", systemImage: "chevron.left") }
                Spacer()
                Text("Simulateur iPhone").fontWeight(.semibold)
                Spacer()
                Text("Démo").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            if let file = StudioHTMLPhone.bundledFile {
                StudioInstantPhone(file: file, project: project, screenID: screenID)
                    .accessibilityIdentifier("lam.sim.phone")
            } else {
                Text("Le simulateur n’est pas inclus dans cette version.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(StudioTheme.base.ignoresSafeArea())
    }
}

@available(iOS 15.0, *)
private struct StudioInstantPhone: View {
    let file: URL
    let project: StudioProject?
    let screenID: String?
    var editing = false
    var selectedID: String? = nil
    var show = true
    var receive: ((StudioHTMLPhone.Event) -> Void)? = nil
    @State private var ready = false

    var body: some View {
        ZStack {
            StudioHTMLPhone(file: file, project: project, screenID: screenID,
                            editing: editing, selectedID: selectedID, show: show,
                            receive: receive, onFirstFrame: { ready = true })
                .allowsHitTesting(ready)
            if !ready {
                GeometryReader { geo in
                    let scale = min(max(1, geo.size.width - 16) / 390,
                                    max(1, geo.size.height - 16) / 844)
                    ZStack {
                        RoundedRectangle(cornerRadius: 42 * scale)
                            .fill(show && project != nil ? Color(red: 0.08, green: 0.06, blue: 0.10)
                                                         : Color(red: 0.35, green: 0.20, blue: 0.47))
                        if show, let project,
                           let board = project.screens.first(where: { $0.id == screenID }) ?? project.screens.first {
                            StudioCanvas(board: board, selectedID: selectedID)
                                .padding(.top, 49 * scale)
                                .padding(.bottom, 25 * scale)
                        }
                        VStack {
                            Capsule().fill(Color.black).frame(width: 108 * scale, height: 29 * scale)
                            Spacer()
                            Capsule().fill(Color.white).frame(width: 120 * scale, height: 4 * scale)
                        }.padding(.top, 12 * scale).padding(.bottom, 8 * scale)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 42 * scale))
                    .overlay(RoundedRectangle(cornerRadius: 42 * scale).strokeBorder(Color.black, lineWidth: 5 * scale))
                    .frame(width: 390 * scale, height: 844 * scale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .animation(nil, value: ready)
    }
}

/// Holds at most one empty, local phone ahead of the first Studio visit.
@available(iOS 15.0, *)
@MainActor
enum LAMStudioPhoneWarmup {
    private static var started = false
    private static var spare: (WKWebView, StudioHTMLPhone.Runtime)?

    static func start() {
        guard !started else { return }
        guard let file = StudioHTMLPhone.bundledFile else { return }
        started = true
        let runtime = StudioHTMLPhone.Runtime(file: file)
        spare = (StudioHTMLPhone.makeWebView(file: file, runtime: runtime, initial: nil), runtime)
    }

    fileprivate static func take(file: URL) -> (WKWebView, StudioHTMLPhone.Runtime)? {
        started = true // Do not start a second phone if the Studio already opened.
        guard let spare, spare.1.matches(file) else { return nil }
        self.spare = nil
        return spare
    }

    static func discardSpare() {
        guard let spare else { return }
        self.spare = nil
        spare.1.detach(spare.0)
    }
}

@available(iOS 15.0, *)
private struct StudioHTMLPhone: UIViewRepresentable {
    private struct Payload: Encodable {
        let project: StudioProject
        let screenID: String?
        let editing: Bool
        let selectedID: String?
        let show: Bool
    }

    enum Event {
        case visibility(Bool), page(String), select(String), clear, move(String, Double, Double)
    }

    static var bundledFile: URL? {
        Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "StudioPhone")
    }

    let file: URL
    let project: StudioProject?
    let screenID: String?
    var editing = false
    var selectedID: String? = nil
    var show = true
    var receive: ((Event) -> Void)? = nil
    let onFirstFrame: () -> Void

    private var payload: Data? {
        guard let project else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(Payload(project: project, screenID: screenID, editing: editing, selectedID: selectedID, show: show))
    }

    final class Coordinator {
        var runtime: Runtime?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let initial = payload
        let view: WKWebView
        let runtime: Runtime
        if let warmed = LAMStudioPhoneWarmup.take(file: file) {
            (view, runtime) = warmed
        } else {
            runtime = Runtime(file: file)
            view = Self.makeWebView(file: file, runtime: runtime, initial: initial)
            runtime.applied = initial
        }
        context.coordinator.runtime = runtime
        runtime.receive = receive
        runtime.onFirstFrame = onFirstFrame
        runtime.requested = initial
        runtime.synchronize(view)
        return view
    }

    static func makeWebView(file: URL, runtime: Runtime, initial: Data?) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(runtime, name: "lamStudio")
        if let source = initial?.base64EncodedString() {
            configuration.userContentController.addUserScript(WKUserScript(
                source: "window.__lamStudioInitialBase64 = '" + source + "';",
                injectionTime: .atDocumentStart, forMainFrameOnly: true
            ))
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.bounces = false
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.allowsBackForwardNavigationGestures = false
        view.navigationDelegate = runtime
        view.uiDelegate = runtime
        view.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard let runtime = context.coordinator.runtime else { return }
        runtime.receive = receive
        runtime.onFirstFrame = onFirstFrame
        runtime.requested = payload
        runtime.synchronize(view)
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.runtime?.detach(view)
        coordinator.runtime = nil
    }

    final class Runtime: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private let file: URL
        private var loaded = false
        private var updating = false
        private var firstFrameDelivered = false
        var applied: Data?
        var requested: Data?
        var receive: ((Event) -> Void)?
        var onFirstFrame: (() -> Void)?

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.name == "lamStudio", message.frameInfo.isMainFrame,
                  message.webView?.url?.standardizedFileURL == file,
                  let fields = message.body as? [String: Any], let type = fields["type"] as? String else { return }
            if type == "ready", let view = message.webView, !loaded {
                loaded = true
                synchronize(view)
                return
            }
            guard firstFrameDelivered else { return }
            let event: Event
            switch type {
            case "visibility":
                guard let visible = fields["visible"] as? Bool else { return }
                event = .visibility(visible)
            case "page":
                guard let id = fields["id"] as? String else { return }
                event = .page(id)
            case "select":
                guard let id = fields["id"] as? String else { return }
                event = .select(id)
            case "clear": event = .clear
            case "move":
                guard let id = fields["id"] as? String, let x = fields["x"] as? Double,
                      let y = fields["y"] as? Double, x.isFinite, y.isFinite else { return }
                event = .move(id, x, y)
            default: return
            }
            receive?(event)
        }

        init(file: URL) { self.file = file.standardizedFileURL }

        func matches(_ candidate: URL) -> Bool { file == candidate.standardizedFileURL }

        func detach(_ view: WKWebView) {
            receive = nil
            onFirstFrame = nil
            view.navigationDelegate = nil
            view.uiDelegate = nil
            view.configuration.userContentController.removeScriptMessageHandler(forName: "lamStudio")
            view.stopLoading()
        }

        func synchronize(_ view: WKWebView) {
            guard loaded, !updating else { return }
            guard let next = requested, next != applied,
                  let json = String(data: next, encoding: .utf8) else {
                if !firstFrameDelivered, onFirstFrame != nil {
                    firstFrameDelivered = true
                    DispatchQueue.main.async { [weak self] in self?.onFirstFrame?() }
                }
                return
            }
            updating = true
            view.callAsyncJavaScript(
                "window.lamStudioPhone.apply(JSON.parse(json)); return true;",
                arguments: ["json": json], in: nil, in: .page
            ) { [weak self, weak view] result in
                guard let self else { return }
                self.updating = false
                if case .success = result {
                    self.applied = next
                    if let view { self.synchronize(view) }
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            let local = url?.isFileURL == true && url?.standardizedFileURL == file
            let blankChild = action.targetFrame?.isMainFrame == false && url?.absoluteString == "about:blank"
            decisionHandler(local || blankChild ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(.deny)
        }
    }
}


private enum LAMStudioFileRules {
    static let projectLimit = 8_000_000
    static let htmlLimit = 1_000_000
    static let attachmentLimit = 8 * 1024

    static func command(_ value: String) -> String? {
        var cleaned = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr"))
        for letter in ["’", "'", "«", "»", "\"", ".", "!", "?"] { cleaned = cleaned.replacingOccurrences(of: letter, with: " ") }
        switch cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ") {
        case "ouvrir dans l apercu", "ouvrir dans apercu": return "preview"
        case "ouvrir dans le chat": return "chat"
        default: return nil
        }
    }

    static func excerpt(_ value: String) -> (String, Bool) {
        guard value.utf8.count > attachmentLimit else { return (value, false) }
        var result = "", bytes = 0
        for scalar in value.unicodeScalars {
            let count = String(scalar).utf8.count
            if bytes + count > attachmentLimit { break }
            result.unicodeScalars.append(scalar)
            bytes += count
        }
        return (result, true)
    }

    // Markup is never handed to a renderer, renderer initializer, or URL loader.
    // These expressions are for extracting readable text, not an XSS allowlist.
    static func textFromHTML(_ source: String) -> String {
        func replace(_ value: String, _ pattern: String, with template: String) -> String {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
            return regex.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..<value.endIndex, in: value), withTemplate: template)
        }
        var text = replace(source, "(?is)<!--.*?(?:-->|$)", with: "")
        text = replace(text, #"(?is)<(script|style|template|iframe|object|svg|math|head)\b[^>]*>.*?(?:</\1\s*>|$)"#, with: "")
        text = replace(text, #"(?is)<h[1-6]\b[^>]*>"#, with: "\n\n# ")
        text = replace(text, #"(?is)<li\b[^>]*>"#, with: "\n• ")
        text = replace(text, #"(?is)</(?:p|div|h[1-6]|li|article|section|tr)\s*>|<br\b[^>]*>"#, with: "\n")
        text = replace(text, #"(?s)<[^>]{0,4096}>"#, with: "")
        text = decodeEntities(text)
        var lines: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let cleaned = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !cleaned.isEmpty { lines.append(cleaned) }
        }
        return lines.joined(separator: "\n")
    }

    private static func decodeEntities(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"&(?:#[xX][0-9A-Fa-f]{1,6}|#\d{1,7}|[A-Za-z]{2,6});"#) else { return text }
        let named = ["amp":"&","lt":"<","gt":">","quot":"\"","apos":"'","nbsp":" ","copy":"©","eacute":"é"]
        var cursor = text.startIndex, result = ""
        for match in regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            result.append(contentsOf: text[cursor..<range.lowerBound])
            let tag = String(text[range].dropFirst().dropLast())
            if tag.hasPrefix("#") {
                let digits = tag.dropFirst()
                let hexadecimal = digits.first == "x" || digits.first == "X"
                if let number = UInt32(hexadecimal ? digits.dropFirst() : digits, radix: hexadecimal ? 16 : 10),
                   let scalar = UnicodeScalar(number), number >= 32, number != 0x7f {
                    result.unicodeScalars.append(scalar)
                }
            } else { result += named[tag] ?? String(text[range]) }
            cursor = range.upperBound
        }
        result.append(contentsOf: text[cursor...])
        return result
    }

    static func safeFileName(_ value: String) -> String {
        let cleaned = value.unicodeScalars.filter {
            $0.value >= 32 && !CharacterSet.controlCharacters.contains($0) &&
            ![0x202a, 0x202b, 0x202d, 0x202e, 0x202c, 0x2066, 0x2067, 0x2068, 0x2069].contains($0.value)
        }
        return String(String.UnicodeScalarView(cleaned).prefix(120))
    }
}

private enum StudioSVG {
    static func encode(_ board: StudioScreen) -> Data {
        let w = number(board.w), h = number(board.h)
        var svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="\(w)" height="\(h)" viewBox="0 0 \(w) \(h)">
          <title>\(escape(board.name))</title>
          <rect x="0" y="0" width="\(w)" height="\(h)" fill="\(color(board.bg))"/>
        """
        for layer in board.elements {
            let x = number(layer.x), y = number(layer.y), lw = number(layer.w), lh = number(layer.h)
            if let data = layer.imageJPEG, data.count <= 180_000, data.starts(with: [0xff, 0xd8]) {
                // A fixed raster data MIME is the only address permitted in the entire export.
                svg += "\n  <image x=\"\(x)\" y=\"\(y)\" width=\"\(lw)\" height=\"\(lh)\" href=\"data:image/jpeg;base64,\(data.base64EncodedString())\" preserveAspectRatio=\"xMidYMid slice\"/>"
                continue
            }
            switch layer.kind {
            case .button, .rect:
                svg += "\n  <rect x=\"\(x)\" y=\"\(y)\" width=\"\(lw)\" height=\"\(lh)\" rx=\"\(layer.kind == .button ? "12" : "9")\" fill=\"\(color(layer.color))\"/>"
            case .circle:
                svg += "\n  <ellipse cx=\"\(number(layer.x + layer.w / 2))\" cy=\"\(number(layer.y + layer.h / 2))\" rx=\"\(number(layer.w / 2))\" ry=\"\(number(layer.h / 2))\" fill=\"\(color(layer.color))\"/>"
            case .text: break
            }
            if layer.kind == .text || layer.kind == .button {
                let centered = layer.kind == .button
                let tx = number(layer.x + (centered ? layer.w / 2 : 0))
                let ty = number(centered ? layer.y + layer.h / 2 + layer.font * 0.34 : layer.y + layer.font)
                let anchor = centered ? "middle" : "start"
                let lines = layer.text.components(separatedBy: .newlines)
                svg += "\n  <text x=\"\(tx)\" y=\"\(ty)\" text-anchor=\"\(anchor)\" font-family=\"Arial, sans-serif\" font-size=\"\(number(layer.font))\" fill=\"\(color(centered ? layer.ink : layer.color))\" xml:space=\"preserve\">"
                for (i, line) in lines.enumerated() {
                    let offset = i == 0 ? "0" : number(layer.font * 1.2)
                    svg += "<tspan x=\"\(tx)\" dy=\"\(offset)\">\(escape(line))</tspan>"
                }
                svg += "</text>"
            }
        }
        svg += "\n</svg>\n"
        return Data(svg.utf8)
    }

    private static func number(_ number: Double) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), number.isFinite ? number : 0)
    }
    private static func color(_ string: String) -> String {
        let digits = string.utf8.dropFirst()
        if string.hasPrefix("#"), digits.count == 6, digits.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) { return string }
        return "#261f34"
    }
    private static func escape(_ value: String) -> String {
        let valid = value.unicodeScalars.filter {
            let n = $0.value
            return n == 9 || n == 10 || n == 13 || (32...0xd7ff).contains(n) ||
                (0xe000...0xfffd).contains(n) || (0x10000...0x10ffff).contains(n)
        }
        return String(String.UnicodeScalarView(valid)).replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
    }
}


struct LAMStudioChatAttachment: Identifiable {
    enum Kind: String { case project, html }
    var id = UUID()
    let fileName: String
    let kind: Kind
    let projectID: String?
    let excerpt: String
    let isExcerpt: Bool
}

extension Notification.Name {
    static let lamStudioChatAttachmentQueued = Notification.Name("lam.studio.chat-attachment-queued")
}

private enum LAMStudioImportType {
    static let project = UTType(exportedAs: "com.localagentllm.studio.project", conformingTo: .json)
    static let svg = UTType(filenameExtension: "svg") ?? .xml
}

private enum LAMStudioIncomingPayload: Sendable {
    case project(StudioProject)
    case html(text: String, sourceExcerpt: String, isExcerpt: Bool)
    case failure(String)
}

private struct LAMStudioIncomingItem: Identifiable {
    let id = UUID()
    let fileName: String
    let payload: LAMStudioIncomingPayload
}

@MainActor
final class LAMStudioIncomingFiles: ObservableObject {
    static let shared = LAMStudioIncomingFiles()
    @Published fileprivate var current: LAMStudioIncomingItem?
    @Published fileprivate var preview = false
    @Published fileprivate var routeError: String?
    private var presentedID: UUID?
    private var waiting: [LAMStudioIncomingItem] = []
    private var outgoing: [LAMStudioChatAttachment] = []
    private var shouldNotifyChat = false
    private var isDismissing = false

    private init() {}

    nonisolated static func accepts(_ url: URL) -> Bool {
        url.isFileURL && ["lamstudio", "json", "html", "htm"].contains(url.pathExtension.lowercased())
    }

    /// The original URL is scoped only while bytes are copied; never retained or loaded as a page.
    @discardableResult
    func offer(_ url: URL, allowJSON: Bool = false) -> Bool {
        guard Self.accepts(url), allowJSON || url.pathExtension.lowercased() != "json" else { return false }
        let name = LAMStudioFileRules.safeFileName(url.lastPathComponent)
        Task { [weak self] in
            let payload = await Task.detached(priority: .userInitiated) { Self.read(url) }.value
            self?.enqueue(fileName: name.isEmpty ? "Document" : name, payload: payload)
        }
        return true
    }

    fileprivate func enqueue(fileName: String, payload: LAMStudioIncomingPayload) {
        let item = LAMStudioIncomingItem(fileName: fileName, payload: payload)
        if current == nil && !isDismissing {
            preview = false
            routeError = nil
            current = item
        } else if waiting.count < 2 { waiting.append(item) }
    }

    fileprivate nonisolated static func read(_ url: URL) -> LAMStudioIncomingPayload {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let isHTML = ["html", "htm"].contains(url.pathExtension.lowercased())
        let limit = isHTML ? LAMStudioFileRules.htmlLimit : LAMStudioFileRules.projectLimit
        var reading: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordinationError: NSError?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { ready in
            reading = Result {
                let info = try ready.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard info.isRegularFile == true else { throw CocoaError(.fileReadUnknown) }
                if let size = info.fileSize, size > limit { throw CocoaError(.fileReadTooLarge) }
                let reader = try FileHandle(forReadingFrom: ready)
                defer { try? reader.close() }
                let bytes = try reader.read(upToCount: limit + 1) ?? Data()
                guard bytes.count <= limit else { throw CocoaError(.fileReadTooLarge) }
                return bytes
            }
        }
        do {
            if let coordinationError { throw coordinationError }
            let bytes = try reading.get()
            if isHTML {
                let utf8 = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .utf16)
                guard let utf8 else { return .failure("Le HTML doit être enregistré en UTF-8 ou UTF-16.") }
                let text = LAMStudioFileRules.textFromHTML(utf8)
                let (source, truncated) = LAMStudioFileRules.excerpt(utf8)
                return .html(text: text, sourceExcerpt: source, isExcerpt: truncated)
            }
            let project = try JSONDecoder().decode(StudioProject.self, from: bytes)
            guard LAMAppStudioView.isValidImport(project) else { throw CocoaError(.fileReadCorruptFile) }
            return .project(project)
        } catch {
            if (error as NSError).code == CocoaError.Code.fileReadTooLarge.rawValue {
                return .failure(isHTML ? "La limite d’un fichier HTML est de 1 Mo." : "La limite d’un projet LAM est de 8 Mo.")
            }
            return .failure(isHTML ? "Le fichier HTML n’a pas pu être lu." : "Ce fichier n’est pas un projet de maquette LAM valide.")
        }
    }

    func takeChatAttachment() -> LAMStudioChatAttachment? {
        guard !outgoing.isEmpty else { return nil }
        return outgoing.removeFirst()
    }

    /// Exact routing only; no file means this is an ordinary chat message.
    @discardableResult
    func routeCommand(_ text: String) -> Bool {
        guard let item = current, let command = LAMStudioFileRules.command(text) else { return false }
        if case .failure = item.payload { return false }
        if command == "preview" { preview = true } else { routeToChat(item) }
        return true
    }

    fileprivate func routeToChat(_ item: LAMStudioIncomingItem) {
        guard current?.id == item.id else { return }
        let attachment: LAMStudioChatAttachment
        switch item.payload {
        case .html(_, let excerpt, let isExcerpt):
            attachment = LAMStudioChatAttachment(fileName: item.fileName, kind: .html,
                                                 projectID: nil, excerpt: excerpt, isExcerpt: isExcerpt)
        case .project(var project):
            guard StudioWorkspace.shared.projects.count < 30 else {
                routeError = "La limite est de 30 projets sur cet iPhone."
                return
            }
            project.id = UUID().uuidString
            StudioWorkspace.shared.projects.append(project)
            let screens = project.screens.map { screen in
                let names = screen.elements.prefix(12).map { layer in
                    "\(layer.kind.title): \(layer.text.prefix(65))"
                }.joined(separator: ", ")
                return "• \(screen.name.prefix(100)) (\(screen.elements.count) éléments)" + (names.isEmpty ? "" : " : " + names)
            }.joined(separator: "\n")
            let gist = "Projet : \(project.name.prefix(100)) · \(project.screens.count) écran(s)\n" + screens
            let (excerpt, _) = LAMStudioFileRules.excerpt(gist)
            attachment = LAMStudioChatAttachment(fileName: item.fileName, kind: .project,
                                                 projectID: project.id, excerpt: excerpt, isExcerpt: true)
        case .failure: return
        }
        outgoing.append(attachment)
        shouldNotifyChat = true
        close()
    }

    fileprivate func didPresent(_ id: UUID) {
        if current?.id == id { presentedID = id }
    }

    fileprivate func close() {
        guard let item = current else { return }
        isDismissing = true
        current = nil
        if presentedID != item.id { DispatchQueue.main.async { [weak self] in self?.didDismiss() } }
    }
    fileprivate func didDismiss() {
        guard isDismissing else { return }
        isDismissing = false
        presentedID = nil
        if shouldNotifyChat {
            shouldNotifyChat = false
            NotificationCenter.default.post(name: .lamStudioChatAttachmentQueued, object: nil)
        }
        if current == nil, !waiting.isEmpty {
            let item = waiting.removeFirst()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.current == nil else { return }
                self.preview = false
                self.routeError = nil
                self.current = item
            }
        }
    }
}

@available(iOS 15.0, *)
@MainActor
struct LAMStudioIncomingHost<Content: View>: View {
    let content: Content
    @ObservedObject private var incoming = LAMStudioIncomingFiles.shared

    var body: some View {
        content.fullScreenCover(item: Binding(get: { incoming.current }, set: {
            if $0 == nil { incoming.close() }
        }), onDismiss: { incoming.didDismiss() }) { item in
            LAMStudioIncomingReview(item: item, incoming: incoming)
                .onAppear { incoming.didPresent(item.id) }
        }
    }
}

@available(iOS 15.0, *)
@MainActor
private struct LAMStudioIncomingReview: View {
    let item: LAMStudioIncomingItem
    @ObservedObject var incoming: LAMStudioIncomingFiles
    @State private var screenID: String?
    @State private var openedProject: StudioProject?
    @State private var message: String?

    var body: some View {
        NavigationView {
            Group {
                if let openedProject {
                    LAMAppStudioView(incomingProjectID: openedProject.id)
                } else if case .failure = item.payload {
                    options
                } else if let message {
                    Text(verbatim: message).padding()
                } else if incoming.preview {
                    preview
                } else {
                    options
                }
            }.navigationBarTitleDisplayMode(.inline).navigationTitle(incoming.preview ? "Aperçu" : "Document reçu")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { incoming.close() } } }
        }.navigationViewStyle(.stack)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Document reçu", systemImage: "doc").font(.title2.bold())
            Text(verbatim: item.fileName).font(.headline)
            if let error = incoming.routeError { Text(verbatim: error).foregroundStyle(.secondary) }
            switch item.payload {
            case .failure(let why):
                Text(verbatim: why).foregroundStyle(.secondary)
            case .html, .project:
                Button("Ouvrir dans l’aperçu") { incoming.routeCommand("Ouvrir dans l’aperçu") }
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("lam.studio.incoming.preview")
                Button("Ouvrir dans le chat") { incoming.routeToChat(item) }.buttonStyle(.bordered)
                    .accessibilityIdentifier("lam.studio.incoming.chat")
            }
            Spacer()
        }.frame(maxWidth: 520, alignment: .leading).padding(20)
    }

    @ViewBuilder private var preview: some View {
        switch item.payload {
        case .project(let project):
            VStack(spacing: 10) {
                Text(verbatim: project.name).font(.headline)
                StudioSimulatorProjectPreview(project: project, screenID: $screenID)
                Button("Importer une copie dans le Studio") {
                    guard StudioWorkspace.shared.projects.count < 30 else {
                        message = "La limite est de 30 projets sur cet iPhone."
                        return
                    }
                    var copy = project
                    copy.id = UUID().uuidString
                    StudioWorkspace.shared.projects.append(copy)
                    openedProject = copy
                }.buttonStyle(.borderedProminent)
            }.padding()
        case .html(let text, _, _):
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Aperçu HTML sécurisé (texte)", systemImage: "lock.shield").font(.headline)
                    Text("Scripts, images, styles et liens externes ne sont pas chargés.").font(.footnote).foregroundStyle(.secondary)
                    if text.isEmpty {
                        Text("Ce document ne contient pas de texte lisible sans exécuter son code.").foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: text).textSelection(.enabled).font(.body).accessibilityIdentifier("lam.studio.incoming.safe-html")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding()
            }
        case .failure(let why): Text(verbatim: why)
        }
    }
}
