import SceneKit
import SwiftUI
import UIKit

@main
struct LAMLiteApp: App {
    var body: some Scene {
        WindowGroup { LiteHomeView() }
    }
}

private struct LiteHomeView: View {
    private enum Tab { case studio, chat }
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: Tab = .studio
    @State private var chatOpened = false
    @State private var agent: LiteOfficeAgent = .sarah

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                studio
                    .opacity(tab == .studio ? 1 : 0)
                    .allowsHitTesting(tab == .studio)
                    .accessibilityHidden(tab != .studio)
                // Create the chat the first time it is opened, then preserve its state.
                if chatOpened {
                    LiteChatView()
                        .opacity(tab == .chat ? 1 : 0)
                        .allowsHitTesting(tab == .chat)
                        .accessibilityHidden(tab != .chat)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 12) {
                tabButton("Studio", icon: "cube", tab: .studio)
                tabButton("Chat", icon: "bubble.left.fill", tab: .chat)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color(UIColor.systemBackground))
        }
        .background(Color(UIColor.systemBackground).ignoresSafeArea())
    }

    private var studio: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Studio").font(.title2.bold())
                Text("Le bureau de Sarah").font(.subheadline).foregroundColor(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            LiteOfficeScene(selection: $agent, active: tab == .studio && scenePhase == .active)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .accessibilityHidden(true)
                .padding(.horizontal, 14)
                .frame(maxHeight: .infinity)

            HStack(spacing: 5) {
                ForEach(LiteOfficeAgent.allCases) { item in
                    Button { agent = item } label: {
                        Text(item.label)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                item == agent ? Color.accentColor.opacity(0.18) : Color(UIColor.secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item == agent ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
            VStack(alignment: .leading, spacing: 3) {
                Text(agent.role).font(.footnote.weight(.semibold))
                Text("Touchez un bureau pour choisir un agent.")
                    .font(.caption).foregroundColor(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
    }

    private func tabButton(_ title: String, icon: String, tab target: Tab) -> some View {
        Button {
            if target == .chat { chatOpened = true }
            tab = target
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundColor(target == tab ? .accentColor : .secondary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(target == tab ? .isSelected : [])
    }
}

private enum LiteOfficeAgent: String, CaseIterable, Identifiable {
    case sarah, yohan, raphael, ethel
    var id: String { rawValue }
    var label: String {
        switch self {
        case .sarah: return "Sarah"
        case .yohan: return "Yoann"
        case .raphael: return "Raphaël"
        case .ethel: return "Ethel"
        }
    }
    var role: String {
        switch self {
        case .sarah: return "Sarah · Assistante"
        case .yohan: return "Yoann · Traduction"
        case .raphael: return "Raphaël · Code"
        case .ethel: return "Ethel · Création"
        }
    }
    var x: Float {
        switch self {
        case .sarah: return 0
        case .yohan: return -2.05
        case .raphael: return 2.05
        case .ethel: return -2.05
        }
    }
    var z: Float { self == .sarah || self == .ethel ? -1.02 : 0.94 }
    var tint: UIColor {
        switch self {
        case .sarah: return UIColor(red: 0.80, green: 0.26, blue: 0.51, alpha: 1)
        case .yohan: return UIColor(red: 0.20, green: 0.44, blue: 0.82, alpha: 1)
        case .raphael: return UIColor(red: 0.23, green: 0.61, blue: 0.61, alpha: 1)
        case .ethel: return UIColor(red: 0.76, green: 0.34, blue: 0.65, alpha: 1)
        }
    }
}

private struct LiteOfficeScene: UIViewRepresentable {
    @Binding var selection: LiteOfficeAgent
    let active: Bool

    func makeCoordinator() -> Director { Director() }

    func makeUIView(context: Context) -> SCNView {
        let view = LiteOfficeViewport(frame: .zero)
        view.backgroundColor = UIColor(red: 0.87, green: 0.92, blue: 0.94, alpha: 1)
        view.antialiasingMode = .none
        view.preferredFramesPerSecond = 24
        view.rendersContinuously = false
        view.autoenablesDefaultLighting = false
        view.isPlaying = false
        view.allowsCameraControl = false
        context.coordinator.configure(view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.onSelection = { self.selection = $0 }
        view.isPlaying = active
        view.isUserInteractionEnabled = active
        context.coordinator.highlight(selection)
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Director) {
        view.isPlaying = false
        view.scene = nil
    }

    final class Director: NSObject {
        private weak var view: SCNView?
        private let scene = SCNScene()
        private let camera = SCNNode()
        private var markers: [LiteOfficeAgent: SCNNode] = [:]
        private var visibleSelection: LiteOfficeAgent?
        private static let selectableMask = 1 << 8
        var onSelection: ((LiteOfficeAgent) -> Void)?

        func configure(_ view: SCNView) {
            self.view = view
            let root = scene.rootNode
            let walls = matte(UIColor(red: 0.81, green: 0.87, blue: 0.91, alpha: 1))
            let floor = matte(UIColor(red: 0.72, green: 0.78, blue: 0.77, alpha: 1))
            let table = matte(UIColor(red: 0.34, green: 0.23, blue: 0.18, alpha: 1))
            let casing = matte(UIColor(red: 0.12, green: 0.16, blue: 0.20, alpha: 1))
            let glass = matte(UIColor(red: 0.54, green: 0.73, blue: 0.78, alpha: 1))
            let face = matte(UIColor(red: 0.95, green: 0.78, blue: 0.64, alpha: 1))

            addBox((7.7, 0.12, 5.2), at: SCNVector3(0, -0.07, 0), material: floor, on: root)
            addBox((7.7, 1.65, 0.12), at: SCNVector3(0, 0.8, -2.58), material: walls, on: root)
            addBox((0.12, 1.65, 5.2), at: SCNVector3(-3.85, 0.8, 0), material: walls, on: root)
            addBox((2.3, 0.7, 0.035), at: SCNVector3(0, 1.05, -2.49), material: glass, on: root)

            for agent in LiteOfficeAgent.allCases {
                let desk = SCNNode()
                desk.name = agent.rawValue
                desk.position = SCNVector3(agent.x, 0, agent.z)
                root.addChildNode(desk)
                let accent = matte(agent.tint)
                let top = addBox((1.55, 0.13, 0.68), at: SCNVector3(0, 0.61, 0.18), material: table, on: desk)
                top.categoryBitMask |= Self.selectableMask
                addBox((0.14, 0.53, 0.54), at: SCNVector3(-0.65, 0.28, 0.18), material: table, on: desk)
                addBox((0.14, 0.53, 0.54), at: SCNVector3(0.65, 0.28, 0.18), material: table, on: desk)
                addBox((0.47, 0.32, 0.09), at: SCNVector3(0.28, 0.86, 0.15), material: casing, on: desk)
                addBox((0.39, 0.23, 0.02), at: SCNVector3(0.28, 0.86, 0.205), material: glass, on: desk)

                let body = addBox((0.40, 0.50, 0.31), at: SCNVector3(0, 0.56, -0.39), material: accent, on: desk)
                body.categoryBitMask |= Self.selectableMask
                let head = SCNSphere(radius: 0.19)
                head.segmentCount = 10
                head.firstMaterial = face
                let avatar = SCNNode(geometry: head)
                avatar.position = SCNVector3(0, 0.97, -0.39)
                avatar.categoryBitMask |= Self.selectableMask
                desk.addChildNode(avatar)

                let marker = addBox((1.72, 0.035, 1.24), at: SCNVector3(0, 0.025, -0.02), material: accent, on: desk)
                marker.isHidden = true
                markers[agent] = marker
            }

            let ambient = SCNNode()
            ambient.light = SCNLight()
            ambient.light?.type = .ambient
            ambient.light?.intensity = 470
            ambient.light?.castsShadow = false
            root.addChildNode(ambient)
            let key = SCNNode()
            key.light = SCNLight()
            key.light?.type = .directional
            key.light?.intensity = 750
            key.light?.castsShadow = false
            key.eulerAngles = SCNVector3(-0.85, -0.55, 0)
            root.addChildNode(key)

            let optics = SCNCamera()
            optics.usesOrthographicProjection = true
            optics.projectionDirection = .horizontal
            optics.orthographicScale = 9.3
            optics.wantsHDR = false
            optics.zFar = 45
            camera.camera = optics
            camera.position = SCNVector3(5, 6.4, 8.4)
            root.addChildNode(camera)
            camera.look(at: SCNVector3(0, 0.35, 0))
            view.scene = scene
            view.pointOfView = camera
            view.setNeedsLayout()
            view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(deskTapped(_:))))
        }

        func highlight(_ agent: LiteOfficeAgent) {
            guard visibleSelection != agent else { return }
            if let visibleSelection = visibleSelection { markers[visibleSelection]?.isHidden = true }
            markers[agent]?.isHidden = false
            visibleSelection = agent
        }

        @objc private func deskTapped(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let view = view else { return }
            let hit = view.hitTest(gesture.location(in: view), options: [
                .categoryBitMask: Self.selectableMask,
                .searchMode: SCNHitTestSearchMode.closest.rawValue
            ]).first
            guard let name = hit?.node.parent?.name,
                  let agent = LiteOfficeAgent(rawValue: name) else { return }
            onSelection?(agent)
        }

        private func matte(_ color: UIColor) -> SCNMaterial {
            let material = SCNMaterial()
            material.diffuse.contents = color
            material.lightingModel = .lambert
            return material
        }

        @discardableResult
        private func addBox(_ size: (CGFloat, CGFloat, CGFloat), at location: SCNVector3,
                            material: SCNMaterial, on parent: SCNNode) -> SCNNode {
            let box = SCNBox(width: size.0, height: size.1, length: size.2, chamferRadius: 0)
            box.firstMaterial = material
            let node = SCNNode(geometry: box)
            node.position = location
            node.castsShadow = false
            parent.addChildNode(node)
            return node
        }
    }
}

private final class LiteOfficeViewport: SCNView {
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let camera = pointOfView?.camera else { return }
        let aspect = Double(bounds.width / bounds.height)
        let scale = max(9.3, aspect * 5.7)
        if abs(camera.orthographicScale - scale) > 0.01 { camera.orthographicScale = scale }
    }
}
