import SwiftUI
import SceneKit
import UIKit

/// Bureau ovale natif (SceneKit, sans page web).
/// Au centre : une bulle vitrée avec Sarah derrière un bureau vert avec un portable et un moniteur.
/// Autour : l'open space avec le poste de chaque agent.
/// La scène suit le chat : message reçu par Sarah, agent qui réfléchit, agent qui vient la voir puis repart.
///
/// ⚠️ À l'attention des assistants IA (Codex, ChatGPT, Claude) qui modifient l'app :
/// - Ce bureau n'utilise aucun chiffrement. L'app entière n'utilise que le chiffrement d'Apple
///   (HTTPS, trousseau, SHA-256 de CryptoKit), d'où `ITSAppUsesNonExemptEncryption = false` dans Info.plist.
///   Si vous ajoutez un autre chiffrement, mettez Info.plist à jour et prévenez le propriétaire avant de publier.
/// - Si vous changez le nom ou le rôle d'un agent, ou ajoutez un agent, mettez à jour `AgentType`
///   et ce fichier ensemble, sinon la scène et le chat ne seront plus synchronisés.
/// - Voir AGENTS.md à la racine du dépôt pour la chaîne TestFlight / App Store.
@available(iOS 15.0, *)
struct BureauOvaleView: UIViewRepresentable {
    @ObservedObject var viewModel: ChatViewModel
    /// Le bureau reste dans l'écran (préparé à l'ouverture de l'app) ; il ne s'anime que s'il est visible.
    var isVisible: Bool = true
    var onSwipeToChat: (CGFloat, CGSize) -> Bool = { _, _ in false }
    var openAgentChat: (AgentType) -> Void

    func makeCoordinator() -> OfficeDirector { OfficeDirector(viewModel: viewModel) }

    func makeUIView(context: Context) -> SCNView {
        let view = OfficeViewport()
        context.coordinator.install(in: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.openAgentChat = openAgentChat
        context.coordinator.onSwipeToChat = onSwipeToChat
        context.coordinator.setVisible(isVisible, in: view)
        context.coordinator.update()
    }

    static func dismantleUIView(_ view: SCNView, coordinator: OfficeDirector) {
        coordinator.stop()
        view.scene = nil
    }
}

private final class OfficeViewport: SCNView {
    var onLayout: ((CGSize) -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        onLayout?(bounds.size)
    }
}

/// Relais des gestes (UIKit a besoin d'un NSObject comme cible).
private final class GestureBridge: NSObject, UIGestureRecognizerDelegate {
    var onPan: ((UIPanGestureRecognizer) -> Void)?
    var onPinch: ((UIPinchGestureRecognizer) -> Void)?
    var onDoubleTap: (() -> Void)?
    @objc func pan(_ gesture: UIPanGestureRecognizer) { onPan?(gesture) }
    @objc func pinch(_ gesture: UIPinchGestureRecognizer) { onPinch?(gesture) }
    var onOpenAgentChat: ((AgentType) -> Bool)?
    var desktopAt: ((CGPoint) -> AgentType?)?
    var onDesktopTap: ((UITapGestureRecognizer) -> Void)?
    @objc func openAccessibleAgentChat() -> Bool { onOpenAgentChat?(.sarah) ?? false }
    @objc func openAccessibleEthelAgentChat() -> Bool { onOpenAgentChat?(.ethel) ?? false }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view = gestureRecognizer.view else { return false }
        let hitsDesktop = desktopAt?(touch.location(in: view)) != nil
        switch gestureRecognizer.name {
        case "agent-chat-desktop": return hitsDesktop
        case "office-camera-reset": return !hitsDesktop
        default: return true
        }
    }
    @objc func desktopTap(_ gesture: UITapGestureRecognizer) { onDesktopTap?(gesture) }
    @objc func doubleTap() { onDoubleTap?() }
}

@available(iOS 15.0, *)
@MainActor
final class OfficeDirector {
    private let model: ChatViewModel
    private let scene = SCNScene()
    private var actors: [AgentType: SCNNode] = [:]
    private var homes: [AgentType: SCNVector3] = [:]
    private var homeYaw: [AgentType: Float] = [:]
    private var homeAngle: [AgentType: Float] = [:]
    private var meetingEnd: Date?
    private var meetingSpeaker = -1
    private var meetingNeedsReconcile = false
    private let walkTurnDuration: TimeInterval = 0.04
    private let walkMoveDuration: TimeInterval = 0.55
    private var handoff: UUID?
    private var displayedAgentCall: UUID?
    private var displayedAgentCallStage: ChatViewModel.BureauAgentCall.Stage?
    private var displayedAgentCallWasVisit = false
    private var scheduledAbsentAgent: AgentType?
    private var lastMessage: UUID?
    private var lastUserMessage: UUID?
    private var thinkingAgent: AgentType?
    private var clock: Timer?
    private var isVisible = false
    private var isBuilt = false
    private var meetingBoardMaterial: SCNMaterial?
    private var lastMeetingFrame: Int?
    private let boardOff = UIColor(red: 0.020, green: 0.023, blue: 0.032, alpha: 1)

    // Caméra : toujours centrée sur le bureau de Sarah. On tourne à gauche/droite,
    // la hauteur est limitée (jamais par-dessous) et le zoom ne peut pas rapetisser le bureau.
    private let cameraRig = SCNNode()
    private let cameraTilt = SCNNode()
    private let cameraNode = SCNNode()
    private let raphaelDeskCamera = SCNNode()
    private weak var renderedOffice: SCNView?
    private weak var raphaelMonitor: SCNNode?
    private weak var raphaelScreenMaterial: SCNMaterial?
    private var raphaelDesktopImage: UIImage?
    private lazy var raphaelLauncherImage = makeDesktopScreen(for: .esther, openingWebsite: true)
    private var raphaelFocusID: UUID?
    private let gestures = GestureBridge()
    var openAgentChat: ((AgentType) -> Void)?
    var onSwipeToChat: ((CGFloat, CGSize) -> Bool)?
    private static let agentChatHitCategory = 1 << 8
    private let defaultYaw: Float = 0
    private let defaultPitch: Float = 0.73
    private let pitchRange: ClosedRange<Float> = 0.38...1.2
    private let zoomRange: ClosedRange<Double> = 0.20...1.0   // 1.0 = tout le bureau visible, jamais plus petit
    private var yaw: Float = 0
    private var pitch: Float = 0.73
    private var panOrigin: (yaw: Float, pitch: Float)?
    private var zoom: Double = 1.0
    private var fitScale: Double = 10.4

    // Couleurs
    private let walnut = UIColor(red: 0.33, green: 0.20, blue: 0.12, alpha: 1)
    private let walnutDark = UIColor(red: 0.22, green: 0.13, blue: 0.08, alpha: 1)
    private let oak = UIColor(red: 0.76, green: 0.60, blue: 0.42, alpha: 1)
    private let ink = UIColor(red: 0.09, green: 0.13, blue: 0.18, alpha: 1)
    private let studioGreen = UIColor(red: 0.07, green: 0.55, blue: 0.36, alpha: 1)
    private let glowGreen = UIColor(red: 0.30, green: 1.00, blue: 0.62, alpha: 1)
    private let brass = UIColor(red: 0.80, green: 0.64, blue: 0.36, alpha: 1)
    private let concrete = UIColor(red: 0.87, green: 0.86, blue: 0.83, alpha: 1)

    // Plan de l'étage
    private let bubbleRadius: Float = 3.4   // bulle vitrée de Sarah
    private let corridorRadius: Float = 4.4 // allée autour de la bulle
    private let deskRadius: Float = 6.7     // postes des agents
    private let sarahHome = SCNVector3(0, 0, -0.95)

    init(viewModel: ChatViewModel) { model = viewModel }

    // MARK: - Construction de la scène

    func install(in view: SCNView) {
        view.scene = scene
        view.backgroundColor = UIColor(red: 0.49, green: 0.47, blue: 0.50, alpha: 1)
        view.antialiasingMode = .multisampling2X
        view.allowsCameraControl = false
        // Caché au départ : la scène ne s'anime (30 images/s) que lorsque le bureau est affiché.
        view.isPlaying = false
        view.preferredFramesPerSecond = 30
        view.accessibilityLabel = "Bureau de Sarah dans sa bulle vitrée, entouré des postes de l'équipe"

        // Caméra sur un « bras » : rig (rotation gauche/droite) > tilt (hauteur) > caméra.
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.usesOrthographicProjection = true
        cameraNode.camera?.zFar = 200
        cameraNode.position = SCNVector3(0, 0, 26)
        cameraTilt.addChildNode(cameraNode)
        cameraRig.addChildNode(cameraTilt)
        cameraRig.position = SCNVector3(0, 0.6, 0.4)
        scene.rootNode.addChildNode(cameraRig)
        view.pointOfView = cameraNode
        renderedOffice = view
        raphaelDeskCamera.camera = SCNCamera()
        raphaelDeskCamera.camera?.usesOrthographicProjection = true
        raphaelDeskCamera.camera?.zFar = 200
        scene.rootNode.addChildNode(raphaelDeskCamera)
        applyCamera()
        installGestures(on: view)
        (view as? OfficeViewport)?.onLayout = { [weak self] size in
            guard let self = self, size.width > 0, size.height > 0 else { return }
            // Échelle qui fait tenir tout le bureau à l'écran, quel que soit le format.
            self.fitScale = max(8.4, 10.4 * Double(size.height / size.width) * 0.82)
            self.applyCamera()
        }

        // Construction juste après le premier affichage de l'app, pour ne pas retarder son ouverture,
        // puis préparation des textures et des shaders en arrière-plan : le bureau s'ouvre ensuite sans attente.
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self = self, !self.isBuilt else { return }
            self.buildContent()
            view?.prepare([self.scene], completionHandler: nil)
        }
    }

    // MARK: - Caméra et gestes

    private func applyCamera() {
        cameraRig.eulerAngles = SCNVector3(0, yaw, 0)
        cameraTilt.eulerAngles = SCNVector3(-pitch, 0, 0)
        cameraNode.camera?.orthographicScale = fitScale * zoom
    }

    private func revealRaphaelMac(for requestID: UUID) {
        guard isVisible, model.bureauWebsiteRequest?.messageID == requestID else { return }
        guard let view = renderedOffice, let monitor = raphaelMonitor else {
            completeWebsiteHandoffSoon(requestID)
            return
        }

        raphaelFocusID = requestID
        // Match the orbit camera first, then move to the visible side of the
        // actual monitor. Its front surface is on its positive local Z axis.
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        raphaelDeskCamera.worldTransform = cameraNode.presentation.worldTransform
        raphaelDeskCamera.camera?.orthographicScale = cameraNode.camera?.orthographicScale ?? fitScale
        view.pointOfView = raphaelDeskCamera
        SCNTransaction.commit()

        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let travel: TimeInterval = reduceMotion ? 0 : 0.75
        let aspect = Double(view.bounds.width / max(1, view.bounds.height))
        SCNTransaction.begin()
        SCNTransaction.disableActions = reduceMotion
        SCNTransaction.animationDuration = travel
        raphaelDeskCamera.worldPosition = monitor.convertPosition(SCNVector3(0, 0.055, 0.78), to: nil)
        raphaelDeskCamera.worldOrientation = monitor.worldOrientation
        raphaelDeskCamera.camera?.orthographicScale = max(0.65, 0.69 / max(0.40, aspect))
        SCNTransaction.commit()

        DispatchQueue.main.asyncAfter(deadline: .now() + travel) { [weak self] in
            guard let self, self.isVisible, self.raphaelFocusID == requestID,
                  self.model.bureauWebsiteRequest?.messageID == requestID else { return }
            self.raphaelScreenMaterial?.diffuse.contents = self.raphaelLauncherImage
            DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.15 : 0.55)) { [weak self] in
                guard let self, self.isVisible, self.raphaelFocusID == requestID else { return }
                self.model.finishWebsiteHandoff(requestID)
            }
        }
    }

    private func restoreOfficeCamera() {
        guard raphaelFocusID != nil else { return }
        raphaelFocusID = nil
        renderedOffice?.pointOfView = cameraNode
        if let image = raphaelDesktopImage { raphaelScreenMaterial?.diffuse.contents = image }
    }

    private func resetCamera() {
        guard raphaelFocusID == nil else { return }
        yaw = defaultYaw
        pitch = defaultPitch
        zoom = 1.0
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.35
        applyCamera()
        SCNTransaction.commit()
    }

    private func installGestures(on view: SCNView) {
        // Un doigt : tourner à gauche/droite (et un peu de hauteur, sans passer dessous).
        let pan = UIPanGestureRecognizer(target: gestures, action: #selector(GestureBridge.pan(_:)))
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        // Deux doigts : zoom, limité pour ne jamais rapetisser le bureau.
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: gestures, action: #selector(GestureBridge.pinch(_:))))
        // Double toucher : retour à la vue de départ.
        let reset = UITapGestureRecognizer(target: gestures, action: #selector(GestureBridge.doubleTap))
        reset.numberOfTapsRequired = 2
        reset.name = "office-camera-reset"
        reset.delegate = gestures
        view.addGestureRecognizer(reset)

        let desktopTap = UITapGestureRecognizer(target: gestures, action: #selector(GestureBridge.desktopTap(_:)))
        // Les zones cliquables des deux gestes sont disjointes : ne pas attendre un éventuel deuxième tap.
        desktopTap.name = "agent-chat-desktop"
        desktopTap.delegate = gestures
        view.addGestureRecognizer(desktopTap)
        view.isAccessibilityElement = true
        view.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Ouvrir Agent Chat sur le Mac de Sarah",
                                        target: gestures, selector: #selector(GestureBridge.openAccessibleAgentChat)),
            UIAccessibilityCustomAction(name: "Ouvrir Agent Chat sur le Mac d’Ethel",
                                        target: gestures, selector: #selector(GestureBridge.openAccessibleEthelAgentChat))
        ]
        gestures.onOpenAgentChat = { [weak self] owner in
            guard let self, self.isVisible, self.isBuilt, let open = self.openAgentChat else { return false }
            open(owner)
            return true
        }
        gestures.desktopAt = { [weak self, weak view] point in
            guard let self, self.isVisible, let view else { return nil }
            let hit = view.hitTest(point, options: [
                .categoryBitMask: Self.agentChatHitCategory,
                .backFaceCulling: true,
                .searchMode: SCNHitTestSearchMode.closest.rawValue
            ]).first
            guard let name = hit?.node.name else { return nil }
            if name.hasPrefix("sarah.workstation.agentChat") { return .sarah }
            if name.hasPrefix("ethel.workstation.agentChat") { return .ethel }
            return nil
        }
        gestures.onDesktopTap = { [weak self, weak view] recognizer in
            guard recognizer.state == .ended, let view, let self,
                  let owner = self.gestures.desktopAt?(recognizer.location(in: view)) else { return }
            _ = self.gestures.onOpenAgentChat?(owner)
        }

        gestures.onPan = { [weak self] gesture in
            guard let self = self, let host = gesture.view else { return }
            let move = gesture.translation(in: host)
            if gesture.state == .began { self.panOrigin = (self.yaw, self.pitch) }
            guard let origin = self.panOrigin else { return }
            if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
                self.panOrigin = nil
                let speed = gesture.velocity(in: host)
                let startX = gesture.location(in: host).x - move.x
                // A quick horizontal flick returns to Chat; a slow pan still orbits.
                if gesture.state == .ended, speed.x < -240,
                   self.onSwipeToChat?(startX, CGSize(width: move.x, height: move.y)) == true {
                    self.yaw = origin.yaw
                    self.pitch = origin.pitch
                    self.applyCamera()
                    return
                }
                if gesture.state != .ended { return }
            }
            guard self.raphaelFocusID == nil else { return }
            self.yaw = origin.yaw - Float(move.x) * 0.008
            self.pitch = min(self.pitchRange.upperBound, max(self.pitchRange.lowerBound, origin.pitch + Float(move.y) * 0.004))
            self.applyCamera()
        }
        gestures.onPinch = { [weak self] gesture in
            guard let self = self else { return }
            guard self.raphaelFocusID == nil else { return }
            self.zoom = min(self.zoomRange.upperBound, max(self.zoomRange.lowerBound, self.zoom / Double(gesture.scale)))
            gesture.scale = 1
            self.applyCamera()
        }
        gestures.onDoubleTap = { [weak self] in self?.resetCamera() }
    }

    private func buildContent() {
        isBuilt = true
        buildLights()
        buildFloor()
        buildBubble()
        buildSarahDesk()
        buildScreenWall()

        let others = AgentType.allCases.filter { $0 != .sarah }
        for (index, agent) in others.enumerated() {
            // Postes répartis autour de la bulle, le premier au fond.
            let angle = Float.pi + Float(index) * 2 * .pi / Float(others.count)
            let home = SCNVector3(sin(angle) * deskRadius, 0, cos(angle) * deskRadius)
            homes[agent] = home
            homeAngle[agent] = normalized(angle)
            homeYaw[agent] = atan2(-home.x, -home.z)
            buildWorkstation(for: agent, at: home, yaw: homeYaw[agent] ?? 0)
        }
        homes[.sarah] = sarahHome
        homeYaw[.sarah] = 0

        for agent in AgentType.allCases {
            let robot = agent == .sarah ? makeSeatedSarah() : makeRobot(for: agent)
            robot.position = homes[agent] ?? SCNVector3Zero
            robot.eulerAngles.y = homeYaw[agent] ?? 0
            scene.rootNode.addChildNode(robot)
            actors[agent] = robot
        }
        update()
    }

    private func buildLights() {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 520
        ambient.light?.color = UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1)
        scene.rootNode.addChildNode(ambient)

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 820
        sun.light?.castsShadow = true
        sun.light?.shadowMode = .deferred
        sun.light?.shadowColor = UIColor.black.withAlphaComponent(0.3)
        sun.light?.shadowRadius = 4
        sun.light?.orthographicScale = 12
        sun.eulerAngles = SCNVector3(-1.0, -0.55, 0)
        scene.rootNode.addChildNode(sun)

        // Projecteur sur le bureau de Sarah, comme sur un plateau.
        let spot = SCNNode()
        spot.light = SCNLight()
        spot.light?.type = .spot
        spot.light?.intensity = 650
        spot.light?.spotInnerAngle = 25
        spot.light?.spotOuterAngle = 60
        spot.light?.color = UIColor(red: 1, green: 0.95, blue: 0.86, alpha: 1)
        spot.position = SCNVector3(0, 6.5, 2.2)
        spot.look(at: SCNVector3(0, 0.8, -0.2))
        scene.rootNode.addChildNode(spot)
    }

    private func buildFloor() {
        let floor = shape(SCNCylinder(radius: 9.2, height: 0.2), concrete, at: SCNVector3(0, -0.1, 0))
        floor.castsShadow = false
        addFloorHalo(radius: 9.2, extent: 0.78, opacity: 0.30)
        addFloorHalo(radius: CGFloat(bubbleRadius) + 0.06, extent: 0.26, opacity: 0.22)
        // Allée en bois clair autour de la bulle.
        let walkway = shape(SCNCylinder(radius: CGFloat(corridorRadius + 0.6), height: 0.02), oak.withAlphaComponent(1), at: SCNVector3(0, 0.01, 0))
        walkway.castsShadow = false
        // Sol de la bulle en noyer, avec un tapis vert.
        let inner = shape(SCNCylinder(radius: CGFloat(bubbleRadius), height: 0.03), walnutDark, at: SCNVector3(0, 0.02, 0))
        inner.castsShadow = false
        let rug = shape(SCNCylinder(radius: 2.2, height: 0.02), studioGreen, at: SCNVector3(0, 0.045, 0.25))
        rug.scale.z = 0.7
        rug.castsShadow = false
    }

    private func addFloorHalo(radius: CGFloat, extent: CGFloat, opacity: CGFloat) {
        let outer = radius + extent
        let outerRatio = (radius - extent) / outer
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let texture = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { context in
            let white = UIColor.white
            let colors = [white.withAlphaComponent(0).cgColor, white.withAlphaComponent(opacity).cgColor,
                          white.withAlphaComponent(opacity * 0.35).cgColor, white.withAlphaComponent(0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                         locations: [outerRatio, radius / outer, (radius + extent * 0.46) / outer, 1]) {
                let center = CGPoint(x: 256, y: 256)
                context.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                                     endCenter: center, endRadius: 256, options: [])
            }
        }
        let halo = texturePlate(texture, width: 2 * outer, height: 2 * outer, z: 0, parent: scene.rootNode)
        halo.position.y = 0.06
        halo.eulerAngles.x = -.pi / 2
        halo.renderingOrder = 2
    }

    private func buildBubble() {
        let glass = SCNMaterial()
        glass.diffuse.contents = UIColor(red: 0.78, green: 0.92, blue: 1.0, alpha: 1)
        glass.transparency = 0.22
        glass.transparencyMode = .dualLayer
        glass.specular.contents = UIColor.white
        glass.shininess = 0.9
        glass.isDoubleSided = true
        glass.writesToDepthBuffer = false

        let panels = 28
        let height: Float = 2.6
        for i in 0..<panels {
            let angle = Float(i) * 2 * .pi / Float(panels)
            // La porte : les deux panneaux face à la caméra restent ouverts.
            if i == 0 || i == panels - 1 { continue }
            let mid = angle + .pi / Float(panels)
            let chord = CGFloat(2 * bubbleRadius * sin(.pi / Float(panels)))
            let pane = SCNBox(width: chord, height: CGFloat(height), length: 0.04, chamferRadius: 0)
            pane.materials = [glass]
            let node = SCNNode(geometry: pane)
            node.position = SCNVector3(sin(mid) * bubbleRadius, height / 2, cos(mid) * bubbleRadius)
            node.eulerAngles.y = mid
            node.castsShadow = false
            node.renderingOrder = 10
            scene.rootNode.addChildNode(node)
        }
        // Montants métalliques.
        for i in 0...panels {
            let angle = Float(i) * 2 * .pi / Float(panels)
            let post = shape(SCNCylinder(radius: 0.03, height: CGFloat(height)), ink,
                             at: SCNVector3(sin(angle) * bubbleRadius, height / 2, cos(angle) * bubbleRadius))
            post.castsShadow = false
        }
        // Anneaux haut et bas.
        for y: Float in [0.05, height] {
            let ring = shape(SCNTorus(ringRadius: CGFloat(bubbleRadius), pipeRadius: 0.045), ink, at: SCNVector3(0, y, 0))
            ring.castsShadow = false
        }
    }

    /// Arc plein (vu du dessus) en forme de bureau de plateau télé.
    private func arcShape(inner: CGFloat, outer: CGFloat, from a0: CGFloat, to a1: CGFloat, depth: CGFloat) -> SCNShape {
        let path = UIBezierPath()
        let steps = 48
        for i in 0...steps {
            let a = a0 + (a1 - a0) * CGFloat(i) / CGFloat(steps)
            let point = CGPoint(x: outer * cos(a), y: outer * sin(a))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        for i in stride(from: steps, through: 0, by: -1) {
            let a = a0 + (a1 - a0) * CGFloat(i) / CGFloat(steps)
            path.addLine(to: CGPoint(x: inner * cos(a), y: inner * sin(a)))
        }
        path.close()
        return SCNShape(path: path, extrusionDepth: depth)
    }

    /// Pose une forme d'arc à plat (l'arc s'ouvre vers l'arrière, la face avant regarde la caméra).
    @discardableResult
    private func arcNode(inner: CGFloat, outer: CGFloat, height: CGFloat, base: Float, color: UIColor, glow: Bool = false) -> SCNNode {
        let start = -CGFloat.pi * 155 / 180
        let end = -CGFloat.pi * 25 / 180
        let geometry = arcShape(inner: inner, outer: outer, from: start, to: end, depth: height)
        let material = SCNMaterial()
        material.diffuse.contents = color
        if glow {
            material.emission.contents = color
            material.lightingModel = .constant
        } else {
            material.specular.contents = UIColor(white: 0.35, alpha: 1)
            material.shininess = 0.4
        }
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        // Le chemin est dessiné dans le plan XY : on le couche au sol.
        node.eulerAngles.x = -.pi / 2
        node.position = SCNVector3(sarahHome.x, base + Float(height) / 2, sarahHome.z)
        scene.rootNode.addChildNode(node)
        return node
    }

    private func buildSarahDesk() {
        let green = UIColor(red: 0.045, green: 0.34, blue: 0.24, alpha: 1)
        let silver = UIColor(white: 0.72, alpha: 1)
        let z = sarahHome.z
        // Le plateau laisse libre l'intérieur de l'arc pour le fauteuil et les jambes.
        arcNode(inner: 1.12, outer: 2.19, height: 0.10, base: 0.84, color: green)
        arcNode(inner: 1.95, outer: 2.16, height: 0.80, base: 0.04, color: green)

        let desk = SCNNode()
        desk.position = sarahHome
        scene.rootNode.addChildNode(desk)
        let screenX: Float = -0.40
        let desktop = makeDesktopScreen(for: .sarah)
        box(0.43, 0.04, 0.33, silver, at: SCNVector3(screenX, 0.96, 1.65), in: desk)
        box(0.095, 0.35, 0.08, silver, at: SCNVector3(screenX, 1.12, 1.74), in: desk)
        let monitor = shape(
            SCNBox(width: 1.22, height: 0.70, length: 0.056, chamferRadius: 0.026), ink,
            at: SCNVector3(screenX, 1.47, 1.73), in: desk
        )
        monitor.name = "sarah.workstation.externalMonitor"
        monitor.eulerAngles.y = .pi - 0.16
        let desktopScreen = texturePlate(desktop, width: 1.16, height: 0.65, z: 0.030, parent: monitor)
        installAgentChatIcon(on: desktopScreen, width: 1.16, height: 0.65, owner: .sarah)

        box(0.61, 0.034, 0.22, silver, at: SCNVector3(0, 0.961, 1.23), in: desk)
        addKeycaps(to: desk, y: 0.982, centerZ: 1.23, stepX: 0.051, stepZ: 0.045)
        box(0.16, 0.065, 0.21, silver, at: SCNVector3(-0.50, 0.978, 1.25), in: desk)

        let laptop = SCNNode()
        laptop.name = "sarah.workstation.macbook"
        laptop.position = SCNVector3(0.86, 0.96, 1.42)
        laptop.eulerAngles.y = 0.46
        desk.addChildNode(laptop)
        box(0.72, 0.034, 0.46, silver, at: SCNVector3Zero, in: laptop)
        box(0.51, 0.005, 0.17, ink, at: SCNVector3(0, 0.019, 0.065), in: laptop)
        addKeycaps(to: laptop, y: 0.024, centerZ: 0.065, stepX: 0.044, stepZ: 0.036)
        box(0.25, 0.004, 0.14, UIColor(white: 0.61, alpha: 1),
            at: SCNVector3(0, 0.019, -0.126), in: laptop)
        let hinge = SCNNode()
        hinge.position = SCNVector3(0, 0.03, 0.20)
        hinge.eulerAngles.x = 0.26
        laptop.addChildNode(hinge)
        let lid = shape(SCNBox(width: 0.72, height: 0.45, length: 0.026, chamferRadius: 0.013), silver,
                        at: SCNVector3(0, 0.225, 0), in: hinge)
        let display = texturePlate(desktop, width: 0.665, height: 0.40, z: -0.014, parent: lid)
        display.eulerAngles.y = .pi
        installAgentChatIcon(on: display, width: 0.665, height: 0.40, owner: .sarah)
        texturePlate(macBookMark(), width: 0.14, height: 0.14, z: 0.014, parent: lid)

        let chair = SCNNode()
        chair.name = "sarah.workstation.chair"
        chair.position = SCNVector3(0, 0, z - 0.08)
        scene.rootNode.addChildNode(chair)
        let fabric = UIColor(white: 0.20, alpha: 1)
        box(0.88, 0.14, 0.72, fabric, at: SCNVector3(0, 0.51, 0), in: chair)
        let back = shape(SCNBox(width: 0.83, height: 0.68, length: 0.12, chamferRadius: 0.055), fabric,
                         at: SCNVector3(0, 0.85, -0.36), in: chair)
        back.eulerAngles.x = -0.10
        shape(SCNCylinder(radius: 0.055, height: 0.38), silver, at: SCNVector3(0, 0.27, 0), in: chair)
        for side: Float in [-1, 1] {
            box(0.054, 0.24, 0.053, ink, at: SCNVector3(side * 0.44, 0.64, -0.13), in: chair)
            box(0.12, 0.055, 0.38, fabric, at: SCNVector3(side * 0.44, 0.78, -0.06), in: chair)
        }
        for index in 0..<5 {
            let angle = Float(index) * 2 * .pi / 5
            let ray = SCNNode()
            ray.eulerAngles.y = angle
            chair.addChildNode(ray)
            box(0.085, 0.055, 0.43, silver, at: SCNVector3(0, 0.125, 0.21), in: ray)
            let wheel = shape(SCNCylinder(radius: 0.053, height: 0.063), ink,
                              at: SCNVector3(0, 0.087, 0.40), in: ray)
            wheel.eulerAngles.z = .pi / 2
        }
    }

    private func addKeycaps(to parent: SCNNode, y: Float, centerZ: Float, stepX: Float, stepZ: Float) {
        // Un seul maillage texturé par clavier, sans géométrie par touche.
        let width = CGFloat(stepX) * 11.6
        let height = CGFloat(stepZ) * 4.65
        let texture = UIGraphicsImageRenderer(size: CGSize(width: 232, height: 92)).image { _ in
            UIColor(white: 0.14, alpha: 1).setFill()
            for row in 0..<4 {
                for column in 0..<11 {
                    UIBezierPath(roundedRect: CGRect(x: 8 + column * 20, y: 7 + row * 20, width: 17, height: 16),
                                 cornerRadius: 3).fill()
                }
            }
        }
        let plate = texturePlate(texture, width: width, height: height, z: centerZ, parent: parent)
        plate.position.y = y
        plate.eulerAngles.x = -.pi / 2
    }

    @discardableResult
    private func texturePlate(_ image: UIImage, width: CGFloat, height: CGFloat, z: Float, parent: SCNNode) -> SCNNode {
        let plane = SCNPlane(width: width, height: height)
        let material = SCNMaterial()
        material.diffuse.contents = image
        material.lightingModel = .constant
        material.writesToDepthBuffer = false
        material.blendMode = .alpha
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.position.z = z
        node.castsShadow = false
        parent.addChildNode(node)
        return node
    }

    /// La surface du véritable écran simulé est aussi une cible tactile agrandie.
    /// L'icône reste attachée au plan SceneKit, y compris pendant le zoom et la rotation.
    private func installAgentChatIcon(on desktop: SCNNode, width: CGFloat, height: CGFloat, owner: AgentType) {
        let prefix = owner == .ethel ? "ethel.workstation.agentChat" : "sarah.workstation.agentChat"
        desktop.name = prefix + "Desktop"
        desktop.categoryBitMask |= Self.agentChatHitCategory
        let icon = texturePlate(agentChatIconImage, width: width * 0.21, height: height * 0.36, z: 0.002, parent: desktop)
        icon.name = prefix + "Icon"
        icon.categoryBitMask |= Self.agentChatHitCategory
        icon.position.x = -Float(width) * 0.36
        icon.position.y = Float(height) * 0.13
        icon.renderingOrder = 2
    }

    /// Une seule texture rose, préparée avec les bureaux, jamais à l'ouverture du module.
    private lazy var agentChatIconImage: UIImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 156, height: 148)).image { _ in
            let tile = CGRect(x: 24, y: 1, width: 108, height: 108)
            if let icon = UIImage(named: "AgentChatDesktopIcon") {
                icon.draw(in: tile)
            } else {
                UIColor(red: 0.25, green: 0.20, blue: 0.73, alpha: 1).setFill()
                UIBezierPath(roundedRect: tile, cornerRadius: 28).fill()
                UIImage(systemName: "bubble.left.and.bubble.right.fill")?
                    .withTintColor(.white, renderingMode: .alwaysOriginal)
                    .draw(in: CGRect(x: 46, y: 27, width: 64, height: 58))
            }
            drawScreenText("Agent Chat", x: 14, y: 111, size: 23, color: .white)
        }
    }()

    /// Texture de bureau inspirée de macOS, pas un système simulé.
    private func makeDesktopScreen(for agent: AgentType, openingWebsite: Bool = false) -> UIImage {
        let size = CGSize(width: 576, height: 324)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let tint = agent == .sarah ? studioGreen : UIColor(agent.themeColor)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            ink.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: [ink.cgColor, tint.cgColor] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 576, y: 324), options: [])
            }
            for band in 0..<3 {
                let shift = CGFloat(band) * 29
                let wave = UIBezierPath()
                wave.move(to: CGPoint(x: 0, y: 224 + shift))
                wave.addCurve(to: CGPoint(x: 576, y: 122 + shift),
                              controlPoint1: CGPoint(x: 170, y: 318 + shift),
                              controlPoint2: CGPoint(x: 300, y: 76 + shift))
                wave.addLine(to: CGPoint(x: 576, y: 324))
                wave.addLine(to: CGPoint(x: 0, y: 324))
                wave.close()
                UIColor.white.withAlphaComponent(0.08).setFill()
                wave.fill()
            }
            UIColor.black.withAlphaComponent(0.28).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 576, height: 24))
            macBookMark().withTintColor(.white, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: 9, y: 5, width: 13, height: 13))
            drawScreenText("Finder   Fichier   Édition   Présentation", x: 27, y: 4, size: 12, color: .white)
            drawScreenText(agent.displayName, x: 465, y: 4, size: 12, color: .white)

            UIColor(white: 0.95, alpha: 0.96).setFill()
            UIBezierPath(roundedRect: CGRect(x: 115, y: 62, width: 345, height: 173), cornerRadius: 13).fill()
            UIColor(white: 0.885, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 126, y: 93, width: 88, height: 129), cornerRadius: 8).fill()
            for (index, color) in [UIColor.systemRed, .systemYellow, .systemGreen].enumerated() {
                color.setFill()
                UIBezierPath(ovalIn: CGRect(x: 129 + CGFloat(index) * 15, y: 72, width: 9, height: 9)).fill()
            }
            drawScreenText("Bureau de " + agent.displayName, x: 232, y: 71, size: 12, color: ink)
            let desktopItems = ["Bureau", "Documents", agent == .esther ? "Créer un site" : "Projets"]
            for (index, name) in desktopItems.enumerated() {
                drawScreenText(name, x: 134, y: 106 + CGFloat(index) * 25, size: 10, color: ink)
                let x = 239 + CGFloat(index) * 67
                let launching = openingWebsite && index == 2
                (launching ? UIColor.systemBlue : tint.withAlphaComponent(0.7)).setFill()
                UIBezierPath(roundedRect: CGRect(x: x, y: 128, width: 43, height: 32), cornerRadius: 6).fill()
                drawScreenText(name, x: x, y: 165, size: 9, color: launching ? .systemBlue : ink)
                if launching {
                    UIImage(systemName: "cursorarrow.click")?.withTintColor(.white, renderingMode: .alwaysOriginal)
                        .draw(in: CGRect(x: x + 24, y: 141, width: 25, height: 25))
                }
            }

            let apps: [(String, UIColor)] = [
                ("face.smiling", .systemBlue), ("safari", .systemCyan), ("message.fill", .systemGreen),
                ("photo", .systemPink), ("music.note", .systemRed), ("gearshape.fill", .systemGray),
                ("trash", .darkGray)
            ]
            UIColor.white.withAlphaComponent(0.29).setFill()
            UIBezierPath(roundedRect: CGRect(x: 120, y: 265, width: 336, height: 52), cornerRadius: 15).fill()
            let symbols = UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
            for (index, app) in apps.enumerated() {
                let x = 129 + CGFloat(index) * 46
                app.1.setFill()
                UIBezierPath(roundedRect: CGRect(x: x, y: 272, width: 38, height: 38), cornerRadius: 9).fill()
                UIImage(systemName: app.0, withConfiguration: symbols)?
                    .withTintColor(.white, renderingMode: .alwaysOriginal)
                    .draw(in: CGRect(x: x + 7, y: 279, width: 24, height: 24))
            }
        }
    }

    private func drawScreenText(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat,
                                color: UIColor, mono: Bool = false) {
        let font = mono ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: .bold)
                        : UIFont.systemFont(ofSize: size, weight: .semibold)
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
            .draw(at: CGPoint(x: x, y: y))
    }

    private func macBookMark() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { _ in
            ink.setFill()
            let apple = UIBezierPath()
            apple.move(to: CGPoint(x: 48, y: 19))
            apple.addCurve(to: CGPoint(x: 32, y: 18), controlPoint1: CGPoint(x: 43, y: 14), controlPoint2: CGPoint(x: 38, y: 14))
            apple.addCurve(to: CGPoint(x: 15, y: 18), controlPoint1: CGPoint(x: 27, y: 20), controlPoint2: CGPoint(x: 22, y: 13))
            apple.addCurve(to: CGPoint(x: 13, y: 45), controlPoint1: CGPoint(x: 7, y: 22), controlPoint2: CGPoint(x: 7, y: 35))
            apple.addCurve(to: CGPoint(x: 26, y: 55), controlPoint1: CGPoint(x: 17, y: 53), controlPoint2: CGPoint(x: 22, y: 58))
            apple.addQuadCurve(to: CGPoint(x: 38, y: 55), controlPoint: CGPoint(x: 32, y: 52))
            apple.addCurve(to: CGPoint(x: 52, y: 40), controlPoint1: CGPoint(x: 44, y: 58), controlPoint2: CGPoint(x: 49, y: 49))
            apple.addCurve(to: CGPoint(x: 48, y: 19), controlPoint1: CGPoint(x: 42, y: 36), controlPoint2: CGPoint(x: 41, y: 25))
            apple.close()
            apple.fill()
            let leaf = UIBezierPath()
            leaf.move(to: CGPoint(x: 31, y: 15))
            leaf.addQuadCurve(to: CGPoint(x: 42, y: 3), controlPoint: CGPoint(x: 32, y: 5))
            leaf.addQuadCurve(to: CGPoint(x: 31, y: 15), controlPoint: CGPoint(x: 42, y: 14))
            leaf.fill()
        }
    }

    private func makeSeatedSarah() -> SCNNode {
        let robot = SCNNode()
        robot.name = AgentType.sarah.rawValue
        let pink = UIColor(red: 0.92, green: 0.12, blue: 0.46, alpha: 1)
        box(0.58, 0.57, 0.43, pink, at: SCNVector3(0, 0.89, 0), in: robot)
        box(0.79, 0.59, 0.54, pink, at: SCNVector3(0, 1.47, 0.015), in: robot)
        box(0.64, 0.34, 0.064, ink, at: SCNVector3(0, 1.47, 0.28), in: robot)
        for side: Float in [-1, 1] {
            let ear = shape(SCNCylinder(radius: 0.125, height: 0.09), pink,
                            at: SCNVector3(side * 0.41, 1.45, 0.01), in: robot)
            ear.eulerAngles.z = .pi / 2
            box(0.09, 0.105, 0.023, .white, at: SCNVector3(side * 0.15, 1.48, 0.32), in: robot)
            box(0.22, 0.16, 0.51, studioGreen, at: SCNVector3(side * 0.16, 0.65, 0.22), in: robot)
            box(0.19, 0.47, 0.19, studioGreen, at: SCNVector3(side * 0.16, 0.38, 0.45), in: robot)
            addShoe(at: SCNVector3(side * 0.16, 0, 0.50), tint: pink, in: robot)
            let upperArm = shape(SCNCapsule(capRadius: 0.085, height: 0.44), pink,
                                 at: SCNVector3(side * 0.34, 0.97, 0.19), in: robot)
            upperArm.eulerAngles.x = -1.05
            let forearm = shape(SCNCapsule(capRadius: 0.079, height: 0.60), pink,
                                at: SCNVector3(side * 0.33, 0.995, 0.65), in: robot)
            forearm.eulerAngles.x = -.pi / 2
            let hand = SCNNode()
            hand.position = SCNVector3(side * 0.31, 0.995, 1.01)
            hand.eulerAngles.x = -.pi / 2
            robot.addChildNode(hand)
            addMitten(at: SCNVector3Zero, side: side, tint: pink, in: hand)
        }
        label(AgentType.sarah.displayName, on: robot, name: "name", height: 1.91)
        return robot
    }

    private func buildScreenWall() {
        let wall = shape(SCNBox(width: 3.6, height: 1.7, length: 0.12, chamferRadius: 0.04), ink,
                         at: SCNVector3(0, 1.35, -2.75))
        let plate = SCNPlane(width: 3.4, height: 1.55)
        let material = SCNMaterial()
        material.diffuse.contents = boardOff
        material.lightingModel = .constant
        plate.materials = [material]
        let node = SCNNode(geometry: plate)
        node.name = "sarah.meetingBoard"
        node.position = SCNVector3(0, 0, 0.065)
        node.castsShadow = false
        wall.addChildNode(node)
        meetingBoardMaterial = material
    }

    /// Une nouvelle image par seconde pendant la réunion, sans données personnelles.
    private func updateMeetingBoard(elapsed: Int?) {
        guard let material = meetingBoardMaterial, lastMeetingFrame != elapsed else { return }
        lastMeetingFrame = elapsed
        if let elapsed {
            material.diffuse.contents = makeMeetingDashboard(elapsed: elapsed)
        } else {
            material.diffuse.contents = boardOff
        }
    }

    private func makeMeetingDashboard(elapsed: Int) -> UIImage {
        let size = CGSize(width: 720, height: 330)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.035, green: 0.075, blue: 0.11, alpha: 1).setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: size))
            drawScreenText("RÉUNION D’ÉQUIPE", x: 30, y: 23, size: 34, color: .white)
            drawScreenText("SIMULATION", x: 540, y: 18, size: 18, color: glowGreen)
            drawScreenText(String(format: "%02d:%02d", elapsed / 60, elapsed % 60),
                           x: 541, y: 45, size: 26, color: .white, mono: true)
            let titles = ["ACTIVITÉ", "PROGRÈS", "ÉQUIPE"]
            let progress = 42 + (elapsed * 5 % 49)
            let values = [String(104 + elapsed * 3), "\(progress) %", String(AgentType.allCases.count)]
            for (index, title) in titles.enumerated() {
                let x = 30 + CGFloat(index) * 220
                UIColor.white.withAlphaComponent(0.085).setFill()
                UIBezierPath(roundedRect: CGRect(x: x, y: 89, width: 200, height: 82), cornerRadius: 11).fill()
                drawScreenText(title, x: x + 15, y: 99, size: 14, color: glowGreen)
                drawScreenText(values[index], x: x + 15, y: 118, size: 30, color: .white, mono: true)
            }
            for index in 0..<13 {
                let phase = Double(index) * 0.65 + Double(elapsed) * 0.78
                let height = CGFloat(37 + (sin(phase) + 1) * 32 + Double((index * 11) % 18))
                glowGreen.withAlphaComponent(0.40 + CGFloat(index) * 0.04).setFill()
                UIBezierPath(roundedRect: CGRect(x: 34 + CGFloat(index) * 51, y: 289 - height,
                                                 width: 33, height: height), cornerRadius: 5).fill()
            }
            drawScreenText("APERÇU DE L’ACTIVITÉ", x: 30, y: 298, size: 12, color: glowGreen)
        }
    }

    private func buildWorkstation(for agent: AgentType, at home: SCNVector3, yaw: Float) {
        let tint = UIColor(agent.themeColor)
        let station = SCNNode()
        station.position = home
        station.eulerAngles.y = yaw
        scene.rootNode.addChildNode(station)

        let silver = UIColor(white: 0.72, alpha: 1)
        let upholstery = tint.withAlphaComponent(1)
        station.name = agent.rawValue + ".workstation"

        // Plateau, vraie structure à quatre pieds et caisson à tiroirs.
        box(1.95, 0.10, 0.88, oak, at: SCNVector3(0, 0.76, 0.85), in: station)
        for x: Float in [-0.86, 0.86] {
            for z: Float in [0.48, 1.22] {
                box(0.095, 0.71, 0.095, ink, at: SCNVector3(x, 0.355, z), in: station)
            }
        }
        box(1.68, 0.10, 0.09, ink, at: SCNVector3(0, 0.63, 1.16), in: station)
        box(0.37, 0.55, 0.64, walnut, at: SCNVector3(-0.57, 0.36, 0.86), in: station)
        for y: Float in [0.23, 0.40, 0.56] {
            box(0.31, 0.14, 0.038, oak, at: SCNVector3(-0.57, y, 0.52), in: station)
            box(0.093, 0.020, 0.026, brass, at: SCNVector3(-0.57, y, 0.49), in: station)
        }

        box(0.36, 0.035, 0.26, silver, at: SCNVector3(0.07, 0.825, 1.09), in: station)
        box(0.085, 0.27, 0.08, silver, at: SCNVector3(0.07, 0.97, 1.10), in: station)
        // Le développeur de sites Raphaël utilise l’identifiant historique .esther.
        let isRaphael = agent == .esther
        let monitor = shape(SCNBox(width: 1.06, height: 0.61, length: 0.06, chamferRadius: 0.028),
                            isRaphael ? silver : ink, at: SCNVector3(0.07, 1.24, 1.08), in: station)
        monitor.eulerAngles.y = .pi
        let desktop = makeDesktopScreen(for: agent)
        let screen = texturePlate(desktop, width: 1.00, height: 0.563, z: 0.032, parent: monitor)
        if agent == .ethel {
            installAgentChatIcon(on: screen, width: 1.00, height: 0.563, owner: .ethel)
        }
        if isRaphael {
            monitor.name = "raphael.workstation.mac"
            raphaelMonitor = monitor
            raphaelScreenMaterial = screen.geometry?.firstMaterial
            raphaelDesktopImage = desktop
            let backLogo = texturePlate(macBookMark(), width: 0.18, height: 0.18, z: -0.032, parent: monitor)
            backLogo.eulerAngles.y = .pi
        }
        box(0.57, 0.025, 0.21, silver, at: SCNVector3(0.06, 0.823, 0.61), in: station)
        let keys = SCNNode()
        keys.position.x = 0.06
        station.addChildNode(keys)
        addKeycaps(to: keys, y: 0.838, centerZ: 0.61, stepX: 0.047, stepZ: 0.043)
        box(0.14, 0.043, 0.19, silver, at: SCNVector3(0.48, 0.832, 0.62), in: station)

        // Fauteuil reculé pour laisser l’agent se lever et circuler.
        let chair = SCNNode()
        chair.position = SCNVector3(-0.56, 0, -0.36)
        chair.eulerAngles.y = 0.38
        station.addChildNode(chair)
        box(0.52, 0.10, 0.44, upholstery, at: SCNVector3(0, 0.41, 0), in: chair)
        box(0.52, 0.47, 0.095, upholstery, at: SCNVector3(0, 0.64, -0.18), in: chair)
        shape(SCNCylinder(radius: 0.033, height: 0.30), silver, at: SCNVector3(0, 0.22, 0), in: chair)
        box(0.45, 0.040, 0.075, ink, at: SCNVector3(0, 0.068, 0), in: chair)
        box(0.075, 0.040, 0.43, ink, at: SCNVector3(0, 0.068, 0), in: chair)
        for x: Float in [-1, 1] {
            shape(SCNSphere(radius: 0.047), ink, at: SCNVector3(x * 0.205, 0.047, 0), in: chair)
            shape(SCNSphere(radius: 0.047), ink, at: SCNVector3(0, 0.047, x * 0.19), in: chair)
        }

        // Lampe et carnet, assortis à la couleur de chaque poste.
        shape(SCNCylinder(radius: 0.095, height: 0.023), silver, at: SCNVector3(-0.72, 0.824, 1.12), in: station)
        shape(SCNCylinder(radius: 0.022, height: 0.37), silver, at: SCNVector3(-0.72, 1.0, 1.12), in: station)
        shape(SCNCone(topRadius: 0.065, bottomRadius: 0.13, height: 0.11), tint,
              at: SCNVector3(-0.72, 1.19, 1.12), in: station)
        let notebook = SCNNode()
        notebook.position = SCNVector3(0.65, 0.824, 0.96)
        notebook.eulerAngles.y = -0.21
        station.addChildNode(notebook)
        box(0.27, 0.026, 0.33, tint, at: SCNVector3Zero, in: notebook)
        box(0.24, 0.010, 0.30, .white, at: SCNVector3(0, 0.004, 0.018), in: notebook)

        if agent == .yohan { addYohanTranslationKit(to: station, tint: tint, silver: silver) }

        // Cloison de couleur derrière l'agent et plaque à son nom.
        let partition = SCNBox(width: 2.1, height: 1.25, length: 0.06, chamferRadius: 0.03)
        let partitionMaterial = SCNMaterial()
        partitionMaterial.diffuse.contents = tint.withAlphaComponent(0.85)
        partition.materials = [partitionMaterial]
        let wall = SCNNode(geometry: partition)
        wall.position = SCNVector3(0, 0.62, -0.75)
        station.addChildNode(wall)

        // Plante.
        let pot = shape(SCNCylinder(radius: 0.18, height: 0.32), UIColor(white: 0.95, alpha: 1), at: SCNVector3(-1.22, 0.16, 0.34), in: station)
        pot.castsShadow = true
        for leaf in 0..<5 {
            let a = Float(leaf) * 2 * .pi / 5
            let blade = shape(SCNSphere(radius: 0.16), UIColor(red: 0.22, green: 0.6, blue: 0.32, alpha: 1),
                              at: SCNVector3(-1.22 + 0.09 * sin(a), 0.5, 0.34 + 0.09 * cos(a)), in: station)
            blade.scale = SCNVector3(0.6, 1.5, 0.45)
            blade.eulerAngles = SCNVector3(0.45, a, 0)
        }
    }

    private func addYohanTranslationKit(to station: SCNNode, tint: UIColor, silver: UIColor) {
        let headphones = SCNNode()
        headphones.name = "yohan.workstation.headphones"
        headphones.position = SCNVector3(0.68, 0.81, 1.12)
        headphones.eulerAngles.y = -0.20
        station.addChildNode(headphones)
        box(0.24, 0.022, 0.22, silver, at: SCNVector3(0, 0.013, 0), in: headphones)
        box(0.022, 0.20, 0.022, silver, at: SCNVector3(0, 0.11, 0), in: headphones)
        let band = shape(SCNTorus(ringRadius: 0.093, pipeRadius: 0.011), tint,
                         at: SCNVector3(0, 0.19, -0.017), in: headphones)
        band.eulerAngles.x = .pi / 2
        for sign: Float in [-1, 1] {
            box(0.052, 0.10, 0.073, ink, at: SCNVector3(sign * 0.083, 0.15, -0.017), in: headphones)
        }

        let nameplate = shape(SCNBox(width: 0.36, height: 0.09, length: 0.021, chamferRadius: 0.010), ink,
                              at: SCNVector3(-0.49, 0.861, 0.60), in: station)
        let badge = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 45)).image { _ in
            drawScreenText("FR · HE · EN", x: 14, y: 7, size: 23, color: .white)
        }
        let label = texturePlate(badge, width: 0.34, height: 0.085, z: -0.013, parent: nameplate)
        label.eulerAngles.y = .pi
    }

    private func makeRobot(for agent: AgentType) -> SCNNode {
        let tint = UIColor(agent.themeColor)
        let robot = SCNNode()
        robot.name = agent.rawValue
        box(0.54, 0.55, 0.40, tint, at: SCNVector3(0, 0.70, 0), in: robot)
        box(0.36, 0.22, 0.07, UIColor.white.withAlphaComponent(0.88), at: SCNVector3(0, 0.72, 0.194), in: robot)
        shape(SCNSphere(radius: 0.038), tint, at: SCNVector3(0, 0.72, 0.237), in: robot)
        box(0.78, 0.57, 0.53, tint, at: SCNVector3(0, 1.26, 0), in: robot)
        box(0.64, 0.34, 0.07, ink, at: SCNVector3(0, 1.28, 0.26), in: robot)
        for side: Float in [-1, 1] {
            _ = shape(SCNSphere(radius: 0.1), tint, at: SCNVector3(side * 0.38, 1.23, 0), in: robot)
            let upperArm = shape(SCNCapsule(capRadius: 0.075, height: 0.29), tint,
                                 at: SCNVector3(side * 0.335, 0.75, 0.012), in: robot)
            upperArm.eulerAngles.z = side * 0.24
            let forearm = shape(SCNCapsule(capRadius: 0.073, height: 0.24), tint,
                                at: SCNVector3(side * 0.37, 0.54, 0.065), in: robot)
            forearm.eulerAngles.x = -0.30
            addMitten(at: SCNVector3(side * 0.37, 0.405, 0.108), side: side, tint: tint, in: robot)
        }
        for x: Float in [-0.17, 0.17] {
            box(0.1, 0.09, 0.04, .white, at: SCNVector3(x, 1.28, 0.31), in: robot)
            shape(SCNCapsule(capRadius: 0.084, height: 0.34), tint,
                  at: SCNVector3(x, 0.29, -0.005), in: robot)
            shape(SCNSphere(radius: 0.071), ink, at: SCNVector3(x, 0.15, 0.02), in: robot)
            addShoe(at: SCNVector3(x, 0, 0.05), tint: tint, in: robot)
        }
        label(agent.displayName, on: robot, name: "name", height: 1.78)
        return robot
    }

    private func addMitten(at center: SCNVector3, side: Float, tint: UIColor, in parent: SCNNode) {
        let glove = shape(SCNSphere(radius: 0.081), UIColor(white: 0.93, alpha: 1), at: center, in: parent)
        glove.scale = SCNVector3(0.92, 1.10, 0.86)
        let thumb = shape(SCNSphere(radius: 0.041), UIColor(white: 0.93, alpha: 1),
                          at: SCNVector3(center.x - side * 0.052, center.y + 0.014, center.z + 0.041),
                          in: parent)
        thumb.scale = SCNVector3(0.92, 1.18, 0.88)
        box(0.13, 0.045, 0.13, tint, at: SCNVector3(center.x, center.y + 0.072, center.z), in: parent)
    }

    private func addShoe(at base: SCNVector3, tint: UIColor, in parent: SCNNode) {
        box(0.225, 0.042, 0.34, ink, at: SCNVector3(base.x, base.y + 0.021, base.z + 0.04), in: parent)
        box(0.212, 0.12, 0.31, tint, at: SCNVector3(base.x, base.y + 0.088, base.z + 0.038), in: parent)
        box(0.18, 0.038, 0.10, .white, at: SCNVector3(base.x, base.y + 0.096, base.z + 0.159), in: parent)
    }

    @discardableResult
    private func shape(_ geometry: SCNGeometry, _ color: UIColor, at position: SCNVector3, in parent: SCNNode? = nil) -> SCNNode {
        let material = SCNMaterial()
        material.diffuse.contents = color
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.position = position
        node.castsShadow = true
        (parent ?? scene.rootNode).addChildNode(node)
        return node
    }

    private func box(_ w: CGFloat, _ h: CGFloat, _ d: CGFloat, _ color: UIColor, at position: SCNVector3, in parent: SCNNode) {
        shape(SCNBox(width: w, height: h, length: d, chamferRadius: min(0.06, min(w, min(h, d)) / 3)), color, at: position, in: parent)
    }

    private func label(_ text: String, on actor: SCNNode, name: String, height: Float) {
        actor.childNode(withName: name, recursively: false)?.removeFromParentNode()
        let caption = UILabel()
        caption.font = .systemFont(ofSize: 22, weight: .semibold)
        caption.textAlignment = .center
        caption.numberOfLines = name == "name" ? 1 : 5
        caption.lineBreakMode = .byTruncatingTail
        caption.textColor = .white
        caption.text = text
        let fit = caption.sizeThatFits(CGSize(width: 350, height: 160))
        let size = CGSize(width: ceil(fit.width) + 24, height: ceil(fit.height) + 12)
        let background = ink
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            background.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 12).fill()
            caption.drawText(in: CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 6))
        }
        let plane = SCNPlane(width: size.width / 88, height: size.height / 88)
        let material = SCNMaterial()
        material.diffuse.contents = image
        material.lightingModel = .constant
        material.isDoubleSided = true
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.name = name
        node.castsShadow = false
        node.renderingOrder = 20
        node.constraints = [SCNBillboardConstraint()]
        node.position.y = height + Float(plane.height) / 2
        actor.addChildNode(node)
        if name == "speech" { node.runAction(.sequence([.wait(duration: 8), .removeFromParentNode()])) }
    }

    // MARK: - Synchronisation avec le chat

    /// Affiché : la scène s'anime. Caché : elle se fige pour économiser la batterie.
    func setVisible(_ visible: Bool, in view: SCNView) {
        guard visible != isVisible else { return }
        isVisible = visible
        view.isPlaying = visible
        if !visible {
            restoreOfficeCamera()
            displayedAgentCall = nil
            displayedAgentCallStage = nil
            stop()
            updateMeetingBoard(elapsed: nil)
            // Ne réinitialise pas la réunion en masquant le rendu. Au retour, son
            // horloge réelle détermine les places et les trajets qui restent à faire.
            meetingNeedsReconcile = meetingEnd != nil
            for actor in actors.values {
                actor.removeAction(forKey: "visit")
                actor.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            }
            if !meetingNeedsReconcile { placeEveryoneAtHome() }
            // Une animation annulée ne doit pas bloquer l’ouverture du brief.
            if let id = model.bureauWebsiteRequest?.messageID {
                completeWebsiteHandoffSoon(id)
            }
        }
    }

    private func completeWebsiteHandoffSoon(_ id: UUID) {
        DispatchQueue.main.async { [weak self] in self?.model.finishWebsiteHandoff(id) }
    }

    func update() {
        guard isBuilt else { return }
        let now = Date()
        refreshOfficePresence(at: now)
        if let focusID = raphaelFocusID,
           !model.isShowingWebsiteBuilder && model.bureauWebsiteRequest?.messageID != focusID {
            restoreOfficeCamera()
        }
        if updateAgentCall() { return }
        let busyWithWebsite = model.bureauWebsiteRequest != nil
        let currentMeetingEnd = model.officeMeetingEnd.flatMap { $0 > now ? $0 : nil }
        if isVisible, let end = currentMeetingEnd {
            let elapsedSeconds = max(0, min(300, 300 - end.timeIntervalSince(now)))
            let elapsed = Int(elapsedSeconds)
            updateMeetingBoard(elapsed: elapsed)
            if meetingEnd != end || meetingNeedsReconcile {
                meetingEnd = end
                meetingNeedsReconcile = false
                meetingSpeaker = -1
                gatherForMeeting(elapsed: elapsedSeconds)
            }
            let turn = elapsed / 8
            if turn != meetingSpeaker {
                let agents = AgentType.allCases
                if meetingSpeaker >= 0 {
                    let previousSpeaker = actors[agents[meetingSpeaker % agents.count]]
                    previousSpeaker?.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
                }
                meetingSpeaker = turn
                let lines = ["On fait le point ?", "Oui, je prends la suite.", "Parfait, on avance."]
                if let actor = actors[agents[turn % agents.count]] {
                    label(lines[turn % lines.count], on: actor, name: "speech", height: 2.25)
                }
            }
            startClock()
            return
        }
        updateMeetingBoard(elapsed: nil)
        if meetingEnd != nil && currentMeetingEnd == nil {
            let endedOffscreen = !isVisible || meetingNeedsReconcile
            meetingEnd = nil
            meetingNeedsReconcile = false
            meetingSpeaker = -1
            stop()
            if endedOffscreen { placeEveryoneAtHome() }
            else { returnEveryoneHome() }
        }

        // 1. Le message de l'utilisateur arrive chez Sarah.
        if let message = model.messages.last, message.isFromUser, lastUserMessage != message.id,
           now.timeIntervalSince(message.timestamp) < 30, !busyWithWebsite, let sarah = actors[.sarah] {
            lastUserMessage = message.id
            label("📩 « " + shortText(message.content, 90) + " »", on: sarah, name: "speech", height: 2.25)
        }

        // 2. L'agent qui travaille montre qu'il réfléchit.
        syncThinking()

        // 3. Demande de site : Sarah appelle Raphaël, il vient, accepte, puis le brief s'ouvre.
        if let request = model.bureauWebsiteRequest {
            if handoff != request.messageID {
                handoff = request.messageID
                lastMessage = model.messages.last?.id
                let id = request.messageID
                guard isVisible, scheduledAbsentAgent != .esther, actors[.esther] != nil, actors[.sarah] != nil else {
                    // Le vrai outil de création reste accessible même si le scénario ne montre pas Raphaël au bureau.
                    completeWebsiteHandoffSoon(id)
                    return
                }
                visitSarah(
                    agent: .esther,
                    sarahLines: ["Raphaël, viens à mon bureau.", "Voici la demande : « " + shortText(request.text, 120) + " »"],
                    reply: "D’accord Sarah, je m’en occupe.",
                    onReply: nil,
                    onReturn: { [weak self] in self?.revealRaphaelMac(for: id) }
                )
                // If another scene event cancels the walk, the tool still opens.
                DispatchQueue.main.asyncAfter(deadline: .now() + 16) { [weak self] in
                    guard let self, self.raphaelFocusID != id else { return }
                    self.model.finishWebsiteHandoff(id)
                }
            }
            return
        }
        handoff = nil

        // 4. Réponse d'un agent : il vient voir Sarah, répond, puis retourne à son poste.
        if let message = model.messages.last, !message.isFromUser, lastMessage != message.id,
           now.timeIntervalSince(message.timestamp) < 30 {
            lastMessage = message.id
            let agent = AgentType(rawValue: message.agentID ?? "") ?? .sarah
            if !isVisible {
                // Bureau caché : la réponse reste dans le chat, la scène ne rejoue rien en différé.
                actors[agent]?.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            } else if agent == scheduledAbsentAgent, let sarah = actors[.sarah] {
                label(agent.displayName + " · " + shortText(message.content, 145),
                      on: sarah, name: "speech", height: 2.25)
            } else if agent != .sarah {
                visitSarah(agent: agent, sarahLines: [agent.displayName + ", c’est pour toi."],
                           reply: shortText(message.content, 160), onReply: nil)
            } else if let actor = actors[agent] {
                label(shortText(message.content, 200), on: actor, name: "speech", height: 2.25)
            }
        }
    }

    /// Un seul poste peut être vide, selon le calendrier de simulation local.
    private func refreshOfficePresence(at date: Date) {
        let next: AgentType? = [AgentType.yohan, .ethel, .esther].first { model.officeEvent(for: $0, at: date) != nil }
        guard next != scheduledAbsentAgent else { return }
        if let previous = scheduledAbsentAgent, let actor = actors[previous] {
            actor.isHidden = false
        }
        scheduledAbsentAgent = next
        displayedAgentCallStage = nil
        if let next, let actor = actors[next] {
            actor.removeAction(forKey: "visit")
            actor.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            actor.isHidden = true
        }
    }

    /// Agent Appel uses the real office nodes and the existing hallway path.
    /// No camera, microphone, or voice-mode action is triggered by rendering it.
    private func updateAgentCall() -> Bool {
        guard let yohan = actors[.yohan], let sarah = actors[.sarah],
              let home = homes[.yohan] else { return false }
        guard let call = model.bureauAgentCall else {
            if displayedAgentCall != nil {
                displayedAgentCall = nil
                displayedAgentCallStage = nil
                yohan.removeAction(forKey: "visit")
                yohan.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
                sarah.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
                if displayedAgentCallWasVisit {
                    let yaw = homeYaw[.yohan] ?? 0
                    yohan.runAction(.sequence([
                        walk(along: Array(pathIntoBubble(from: .yohan, to: yohan.position).reversed().dropFirst()) + [home]),
                        .run { node in DispatchQueue.main.async { node.eulerAngles = SCNVector3(0, yaw, 0) } }
                    ]), forKey: "visit")
                }
                displayedAgentCallWasVisit = false
            }
            return false
        }
        // Keep the text reply in Chat when Vision is hidden; do not replay the animation there.
        if case let .answered(replyID, _) = call.stage { lastMessage = replyID }
        guard isVisible else { return true }

        if displayedAgentCall != call.id {
            if let previous = thinkingAgent { actors[previous]?.childNode(withName: "thinking", recursively: false)?.removeFromParentNode() }
            thinkingAgent = nil
            displayedAgentCall = call.id
            displayedAgentCallWasVisit = call.visitsSarah
            displayedAgentCallStage = nil
            yohan.removeAction(forKey: "visit")
            yohan.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            let spot = spotNearSarah(for: .yohan)
            let sarahPosition = sarahHome
            if !call.visitsSarah {
                yohan.position = home
                yohan.eulerAngles = SCNVector3(0, homeYaw[.yohan] ?? 0, 0)
            } else if case .answered = call.stage {
                yohan.position = spot
                face(yohan, toward: sarahPosition)
            } else {
                let callID = call.id
                yohan.runAction(.sequence([
                    walk(along: pathIntoBubble(from: .yohan, to: spot)),
                    .run { [weak self] node in
                        DispatchQueue.main.async {
                            guard let self, self.isVisible, self.displayedAgentCall == callID else { return }
                            self.face(node, toward: sarahPosition)
                        }
                    }
                ]), forKey: "visit")
            }
        }
        guard displayedAgentCallStage != call.stage else { return true }
        displayedAgentCallStage = call.stage
        let remote = call.remote || scheduledAbsentAgent == .yohan
        switch call.stage {
        case .awaitingWord:
            label(call.visitsSarah ? "Yohan, viens m’aider. Quel mot veux-tu traduire ?"
                                   : "Agent Appel · Audio. Quel mot veux-tu traduire ?",
                  on: sarah, name: "speech", height: 2.25)
            if !call.visitsSarah && !remote {
                label("Désolé, appelez-moi.", on: yohan, name: "speech", height: 2.25)
            }
        case let .translating(word):
            let prefix = call.visitsSarah ? "Yohan, traduis « " : "Agent Appel · Audio · Yohan, traduis « "
            label(prefix + shortText(word, 85) + " ».", on: sarah, name: "speech", height: 2.25)
            if !call.visitsSarah && !remote {
                label("Désolé, appelez-moi.", on: yohan, name: "speech", height: 2.25)
            }
        case let .answered(_, answer):
            if remote {
                label("Yohan · Audio : " + shortText(answer, 145), on: sarah, name: "speech", height: 2.25)
                return true
            }
            if call.visitsSarah {
                sarah.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            } else {
                label("Agent Appel · Audio", on: sarah, name: "speech", height: 2.25)
            }
            label(shortText(answer, 160), on: yohan, name: "speech", height: 2.25)
        }
        return true
    }

    private func shortText(_ text: String, _ limit: Int) -> String {
        let clean = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "\n", with: " ")
        return clean.count > limit ? String(clean.prefix(limit)) + "…" : clean
    }

    /// Bulle « … » au-dessus de l'agent actif pendant qu'il prépare sa réponse.
    private func syncThinking() {
        let thinking: AgentType? = model.isTyping ? model.activeAgent : nil
        guard thinking != thinkingAgent else { return }
        if let previous = thinkingAgent {
            actors[previous]?.childNode(withName: "thinking", recursively: false)?.removeFromParentNode()
        }
        thinkingAgent = thinking
        if let agent = thinking, let actor = actors[agent] {
            label("…", on: actor, name: "thinking", height: 2.0)
        }
    }

    // MARK: - Déplacements

    private func normalized(_ angle: Float) -> Float {
        var a = angle
        while a > .pi { a -= 2 * .pi }
        while a <= -.pi { a += 2 * .pi }
        return a
    }

    private func point(at angle: Float, radius: Float) -> SCNVector3 {
        SCNVector3(sin(angle) * radius, 0, cos(angle) * radius)
    }

    /// Chemin d'un poste jusqu'à un point de la bulle : allée autour de la bulle, puis la porte (face à la caméra).
    private func pathIntoBubble(from agent: AgentType, to spot: SCNVector3) -> [SCNVector3] {
        guard let start = homeAngle[agent] else { return [spot] }
        var points: [SCNVector3] = []
        if let home = homes[agent], let yaw = homeYaw[agent] {
            // Les bureaux sont devant leur agent : le trajet passe à côté, pas à travers.
            for z: Float in [0.06, 1.43] {
                let x: Float = 1.25
                points.append(SCNVector3(home.x + x * cos(yaw) + z * sin(yaw), 0,
                                         home.z - x * sin(yaw) + z * cos(yaw)))
            }
        }
        points.append(point(at: start, radius: corridorRadius))
        var angle = start
        let step: Float = .pi / 5
        while abs(angle) > 0.001 {
            let move = min(step, abs(angle))
            angle -= angle > 0 ? move : -move
            points.append(point(at: angle, radius: corridorRadius))
        }
        points.append(point(at: 0, radius: bubbleRadius - 0.55))
        points.append(spot)
        return points
    }

    private func face(_ node: SCNNode, toward target: SCNVector3) {
        let dx = target.x - node.position.x
        let dz = target.z - node.position.z
        guard abs(dx) + abs(dz) > 0.01 else { return }
        node.eulerAngles.y = atan2(dx, dz)
    }

    /// Marche le long d'une suite de points : le robot se tourne à chaque étape et se dandine.
    private func walk(along points: [SCNVector3]) -> SCNAction {
        var steps: [SCNAction] = []
        for target in points {
            steps.append(.run { [weak self] node in
                DispatchQueue.main.async {
                    guard let self, self.isVisible else { return }
                    self.face(node, toward: target)
                }
            })
            steps.append(.wait(duration: walkTurnDuration))
            let move = SCNAction.move(to: target, duration: walkMoveDuration)
            let waddle = SCNAction.sequence([
                .rotateBy(x: 0, y: 0, z: 0.08, duration: 0.14),
                .rotateBy(x: 0, y: 0, z: -0.16, duration: 0.27),
                .rotateBy(x: 0, y: 0, z: 0.08, duration: 0.14)
            ])
            steps.append(.group([move, waddle]))
        }
        return .sequence(steps)
    }

    private func spotNearSarah(for agent: AgentType) -> SCNVector3 {
        let side: Float = (homes[agent]?.x ?? 1) >= 0 ? 1 : -1
        return SCNVector3(side * 0.8, 0, 1.75)
    }

    /// Sarah appelle l'agent, il vient par l'allée et la porte, répond, puis retourne à son poste.
    private func visitSarah(agent: AgentType, sarahLines: [String], reply: String,
                            onReply: (() -> Void)?, onReturn: (() -> Void)? = nil) {
        guard let actor = actors[agent], let home = homes[agent], let sarah = actors[.sarah] else { return }
        actor.removeAction(forKey: "visit")
        let spot = spotNearSarah(for: agent)
        let inbound = pathIntoBubble(from: agent, to: spot)
        let outbound = Array(inbound.reversed().dropFirst()) + [home]
        let yaw = homeYaw[agent] ?? 0
        let sarahHomePoint = sarahHome

        if let first = sarahLines.first { label(first, on: sarah, name: "speech", height: 2.25) }
        var steps: [SCNAction] = [walk(along: inbound)]
        if sarahLines.count > 1 {
            let second = sarahLines[1]
            steps.append(.run { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self, self.isVisible, let sarah = self.actors[.sarah] else { return }
                    self.label(second, on: sarah, name: "speech", height: 2.25)
                }
            })
            steps.append(.wait(duration: onReturn == nil ? 2.6 : 1.2))
        }
        steps.append(.run { [weak self] node in
            DispatchQueue.main.async {
                guard let self = self, self.isVisible else { return }
                self.face(node, toward: sarahHomePoint)
                self.label(reply, on: node, name: "speech", height: 2.25)
                onReply?()
            }
        })
        steps.append(.wait(duration: onReturn == nil ? 4.0 : 1.0))
        steps.append(walk(along: outbound))
        steps.append(.run { node in
            DispatchQueue.main.async {
                node.eulerAngles = SCNVector3(0, yaw, 0)
                onReturn?()
            }
        })
        let visit = SCNAction.sequence(steps)
        if onReturn != nil { visit.speed = 1.8 }
        actor.runAction(visit, forKey: "visit")
    }

    /// Reconstruit l'entrée à son instant courant, pas à l'instant de l'ouverture de Vision.
    private func gatherForMeeting(elapsed: TimeInterval) {
        let others = AgentType.allCases.filter { $0 != .sarah }
        let stepDuration = walkTurnDuration + walkMoveDuration
        for (index, agent) in others.enumerated() {
            guard let actor = actors[agent], let home = homes[agent] else { continue }
            actor.removeAction(forKey: "visit")
            actor.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            let spread = -1.1 + 2.2 * Float(index) / Float(max(1, others.count - 1))
            let seat = SCNVector3(sin(spread) * 2.55, 0, sarahHome.z + 0.95 + cos(spread) * 1.9)
            let path = pathIntoBubble(from: agent, to: seat)
            let stagger = Double(index) * 0.35
            let travelled = max(0, elapsed - stagger)
            let completedSteps = Int(travelled / stepDuration)
            actor.eulerAngles.z = 0
            guard completedSteps < path.count else {
                actor.position = seat
                face(actor, toward: sarahHome)
                continue
            }

            let from = completedSteps == 0 ? home : path[completedSteps - 1]
            let to = path[completedSteps]
            let stepTime = travelled - Double(completedSteps) * stepDuration
            let fraction = Float(max(0, min(1, (stepTime - walkTurnDuration) / walkMoveDuration)))
            actor.position = SCNVector3(from.x + (to.x - from.x) * fraction,
                                        from.y + (to.y - from.y) * fraction,
                                        from.z + (to.z - from.z) * fraction)
            let hold = max(0, stagger - elapsed) + max(0, walkTurnDuration - stepTime)
            var steps: [SCNAction] = []
            if hold > 0 { steps.append(.wait(duration: hold)) }
            steps.append(.run { [weak self] node in
                DispatchQueue.main.async {
                    guard let self, self.isVisible else { return }
                    self.face(node, toward: to)
                }
            })
            let remainingMove = walkMoveDuration * (1 - Double(fraction))
            if remainingMove > 0 { steps.append(.move(to: to, duration: remainingMove)) }
            let remainingPath = Array(path.dropFirst(completedSteps + 1))
            if !remainingPath.isEmpty { steps.append(walk(along: remainingPath)) }
            let target = sarahHome
            steps.append(.run { [weak self] node in
                DispatchQueue.main.async {
                    guard let self, self.isVisible else { return }
                    self.face(node, toward: target)
                }
            })
            actor.runAction(.sequence(steps), forKey: "visit")
        }
    }

    private func placeEveryoneAtHome() {
        for (agent, actor) in actors {
            actor.removeAction(forKey: "visit")
            actor.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            actor.position = homes[agent] ?? actor.position
            actor.eulerAngles = SCNVector3(0, homeYaw[agent] ?? 0, 0)
        }
    }

    private func returnEveryoneHome() {
        for (agent, actor) in actors where agent != .sarah {
            guard let home = homes[agent] else { continue }
            let yaw = homeYaw[agent] ?? 0
            actor.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            let path = Array(pathIntoBubble(from: agent, to: actor.position).reversed().dropFirst()) + [home]
            actor.removeAction(forKey: "visit")
            actor.runAction(.sequence([
                walk(along: path),
                .run { node in DispatchQueue.main.async { node.eulerAngles = SCNVector3(0, yaw, 0) } }
            ]), forKey: "visit")
        }
    }

    private func startClock() {
        guard isVisible, clock == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    func stop() { clock?.invalidate(); clock = nil }
}
