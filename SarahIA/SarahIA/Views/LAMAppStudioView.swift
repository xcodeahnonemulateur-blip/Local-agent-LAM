import Foundation
import SwiftUI
import UniformTypeIdentifiers
import UIKit

private struct StudioProject: Codable, Identifiable {
    var schema = "lam-studio-1"
    var id = UUID().uuidString
    var name = "Nouvelle app"
    var screens = [StudioScreen()]
}

private struct StudioScreen: Codable, Identifiable {
    var id = UUID().uuidString
    var name = "Accueil"
    var w = 390.0
    var h = 740.0
    var bg = "#f5effa"
    var elements: [StudioLayer] = []
}

private struct StudioLayer: Codable, Identifiable {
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

/// Éditeur natif : aucune WebView, requête réseau ou connexion requise.
@available(iOS 15.0, *)
struct LAMAppStudioView: View {
    @AppStorage("lam.app-studio.projects.v1") private var projectsData = Data()
    @State private var projects: [StudioProject] = []
    @State private var selectedProject: String?
    @State private var importOpen = false
    @State private var errorText: String?

    private var color: Color { Color(red: 0.79, green: 0.67, blue: 0.99) }

    var body: some View {
        Group {
            if let id = selectedProject, projects.contains(where: { $0.id == id }) {
                StudioNativeEditor(project: Binding(
                    get: { projects.first { $0.id == id } ?? StudioProject() },
                    set: { value in
                        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
                        projects[i] = value
                    }
                ), onBack: { selectedProject = nil })
                .id(id)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        Label("STUDIO MAQUETTES", systemImage: "square.on.square")
                            .font(.caption.bold()).foregroundStyle(color)
                        Text("Mes projets").font(.largeTitle.bold())
                        Text("Dessine les écrans de ta prochaine application.")
                            .foregroundStyle(.secondary)
                        if projects.isEmpty {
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
                                ForEach(projects) { project in
                                    Button { selectedProject = project.id } label: {
                                        VStack(alignment: .leading, spacing: 12) {
                                            Image(systemName: "rectangle.on.rectangle").foregroundStyle(color)
                                            Text(project.name).font(.headline).lineLimit(1)
                                            Text("\(project.screens.count) écran(s)").font(.footnote).foregroundStyle(.secondary)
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
        .onAppear {
            if projects.isEmpty, let saved = try? JSONDecoder().decode([StudioProject].self, from: projectsData) {
                projects = saved
            }
        }
        .onChange(of: projectsSnapshot) { value in projectsData = value }
        .fileImporter(isPresented: $importOpen, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 8_000_000, projects.count < 30 else { throw CocoaError(.fileReadTooLarge) }
                var item = try JSONDecoder().decode(StudioProject.self, from: Data(contentsOf: url))
                guard item.schema == "lam-studio-1", !item.screens.isEmpty, item.screens.count <= 40,
                      Set(item.screens.map(\.id)).count == item.screens.count,
                      item.screens.allSatisfy({ (200...1920).contains($0.w) && (260...2400).contains($0.h) &&
                        $0.elements.count <= 160 && Set($0.elements.map(\.id)).count == $0.elements.count &&
                        $0.elements.allSatisfy({ [ $0.x, $0.y, $0.w, $0.h, $0.font ].allSatisfy { $0.isFinite && (0...2400).contains($0) } && $0.w >= 8 && $0.h >= 8 && $0.font >= 8 }) }) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                item.id = UUID().uuidString
                projects.append(item)
                selectedProject = item.id
            } catch { errorText = "Ce fichier n’est pas un projet de maquette LAM valide." }
        }
        .alert("Import impossible", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK") { errorText = nil }
        } message: { Text(errorText ?? "") }
    }

    private var projectsSnapshot: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(projects)) ?? projectsData
    }

    private func create() {
        guard projects.count < 30 else { return }
        let p = StudioProject()
        projects.append(p)
        selectedProject = p.id
    }
}

@available(iOS 15.0, *)
private struct StudioNativeEditor: View {
    @Binding var project: StudioProject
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
