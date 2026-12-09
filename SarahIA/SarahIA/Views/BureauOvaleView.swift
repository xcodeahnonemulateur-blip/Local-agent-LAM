import SwiftUI
import SceneKit
import UIKit

/// Bureau ovale natif (SceneKit, sans page web).
/// Au centre : Sarah et quatre fauteuils autour d’une table ronde, sans cloison.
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
    var openAgentChat: (AgentType) -> Void

    func makeCoordinator() -> OfficeDirector { OfficeDirector(viewModel: viewModel) }

    func makeUIView(context: Context) -> SCNView {
        let view = OfficeViewport()
        context.coordinator.install(in: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.openAgentChat = openAgentChat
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
    private let yohanDeskCamera = SCNNode()
    private weak var yohanMonitor: SCNNode?
    private weak var yohanScreenMaterial: SCNMaterial?
    private var yohanDesktopImage: UIImage?
    private var yohanSequenceID: UUID?
    private var yohanFocusID: UUID?
    private var yohanRenderedStage: ChatViewModel.BureauAgentCall.Stage?
    private var isYohanScreenZoomed = false
    private let officeAccessibilityLabel = "Bureau ovale : table ronde à cinq places, quatre postes et aquarium au fond"
    private weak var renderedOffice: SCNView?
    private weak var raphaelMonitor: SCNNode?
    private weak var raphaelScreenMaterial: SCNMaterial?
    private var raphaelDesktopImage: UIImage?
    private lazy var raphaelLauncherImage = makeDesktopScreen(for: .esther, openingWebsite: true)
    private var raphaelFocusID: UUID?
    private let gestures = GestureBridge()
    var openAgentChat: ((AgentType) -> Void)?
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
    private let oak = UIColor(red: 0.76, green: 0.60, blue: 0.42, alpha: 1)
    private let ink = UIColor(red: 0.09, green: 0.13, blue: 0.18, alpha: 1)
    private let studioGreen = UIColor(red: 0.07, green: 0.55, blue: 0.36, alpha: 1)
    private let glowGreen = UIColor(red: 0.30, green: 1.00, blue: 0.62, alpha: 1)
    private let brass = UIColor(red: 0.80, green: 0.64, blue: 0.36, alpha: 1)
    private let concrete = UIColor(red: 0.87, green: 0.86, blue: 0.83, alpha: 1)

    // Plan de l'étage
    private let corridorRadius: Float = 4.3
    private let deskRadius: Float = 6.7
    private let sarahHome = SCNVector3(0, 0, -1.73)
    private let tableCenter = SCNVector3(0, 0, 0.39)
    private let tableRadius: CGFloat = 1.57
    private let pinkFabric = UIColor(red: 0.82, green: 0.62, blue: 0.66, alpha: 1)
    private let paleOak = UIColor(red: 0.87, green: 0.73, blue: 0.57, alpha: 1)
    private let aquarium = SCNNode()
    // Nord, est, sud, ouest. Tom reste disponible dans le Chat.
    private let officeAgents: [AgentType] = [.nathan, .ethel, .yohan, .esther]
    private let guestAngles: [Float] = [-1.88, 1.88, 0.61, -0.61]
    private var seatedBodies: [AgentType: SCNNode] = [:]
    private var standingBodies: [AgentType: SCNNode] = [:]
    private var guestSeats: [AgentType: SCNVector3] = [:]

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
        view.accessibilityLabel = officeAccessibilityLabel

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
        yohanDeskCamera.camera = SCNCamera()
        yohanDeskCamera.camera?.usesOrthographicProjection = true
        yohanDeskCamera.camera?.zFar = 200
        scene.rootNode.addChildNode(yohanDeskCamera)
        applyCamera()
        installGestures(on: view)
        (view as? OfficeViewport)?.onLayout = { [weak self] size in
            guard let self = self, size.width > 0, size.height > 0 else { return }
            // Échelle qui fait tenir tout le bureau à l'écran, quel que soit le format.
            self.fitScale = max(8.4, 10.4 * Double(size.height / size.width) * 0.82)
            self.applyCamera()
            if self.isYohanScreenZoomed, let view = self.renderedOffice {
                self.yohanDeskCamera.camera?.orthographicScale = self.yohanScreenScale(in: view)
            }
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
        raphaelDeskCamera.setWorldTransform(cameraNode.presentation.worldTransform)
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

    private func yohanScreenScale(in view: SCNView) -> Double {
        let aspect = Double(view.bounds.width / max(1, view.bounds.height))
        return max(0.65, 0.62 / max(0.40, aspect))
    }

    private func revealYohanMonitor(for id: UUID) {
        guard isVisible, yohanSequenceID == id, yohanFocusID == nil,
              let call = model.activeYohanDeskCall, call.id == id,
              let view = renderedOffice, let monitor = yohanMonitor else { return }
        yohanFocusID = id
        yohanRenderedStage = nil
        renderYohanTranslation(call)
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        yohanDeskCamera.setWorldTransform(cameraNode.presentation.worldTransform)
        yohanDeskCamera.camera?.orthographicScale = cameraNode.camera?.orthographicScale ?? fitScale
        view.pointOfView = yohanDeskCamera
        SCNTransaction.commit()

        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        // Premier cadrage à hauteur du siège, avant de rapprocher le moniteur.
        let seatTravel: TimeInterval = reduceMotion ? 0 : 0.62
        SCNTransaction.begin()
        SCNTransaction.disableActions = reduceMotion
        SCNTransaction.animationDuration = seatTravel
        yohanDeskCamera.worldPosition = monitor.convertPosition(SCNVector3(0, -0.035, 1.29), to: nil)
        yohanDeskCamera.worldOrientation = monitor.worldOrientation
        yohanDeskCamera.camera?.orthographicScale = yohanScreenScale(in: view) * 1.65
        SCNTransaction.commit()

        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0 : seatTravel + 0.24)) { [weak self] in
            guard let self, self.isVisible, self.yohanFocusID == id,
                  self.model.activeYohanDeskCall?.id == id,
                  let view = self.renderedOffice, let monitor = self.yohanMonitor else { return }
            self.isYohanScreenZoomed = true
            SCNTransaction.begin()
            SCNTransaction.disableActions = reduceMotion
            SCNTransaction.animationDuration = reduceMotion ? 0 : 0.53
            self.yohanDeskCamera.worldPosition = monitor.convertPosition(SCNVector3(0, 0, 0.59), to: nil)
            self.yohanDeskCamera.camera?.orthographicScale = self.yohanScreenScale(in: view)
            SCNTransaction.commit()
        }
    }

    private func renderYohanTranslation(_ call: ChatViewModel.BureauAgentCall) {
        guard yohanRenderedStage != call.stage, let input = call.deskInput else { return }
        yohanRenderedStage = call.stage
        let image = makeYohanTranslationScreen(input: input, output: call.deskDisplay,
                                               waiting: call.deskOutput == nil)
        yohanScreenMaterial?.diffuse.contents = image
        renderedOffice?.accessibilityLabel = "Traduction par Yoann"
        renderedOffice?.accessibilityValue = input + " : " + call.deskDisplay
    }

    private func restoreYohanDesk() {
        guard yohanSequenceID != nil || yohanFocusID != nil else { return }
        if yohanFocusID != nil {
            renderedOffice?.pointOfView = cameraNode
            renderedOffice?.accessibilityLabel = officeAccessibilityLabel
            renderedOffice?.accessibilityValue = nil
            if let image = yohanDesktopImage { yohanScreenMaterial?.diffuse.contents = image }
        }
        if let actor = actors[.yohan], let home = homes[.yohan], scheduledAbsentAgent != .yohan {
            actor.removeAction(forKey: "visit")
            actor.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            actor.position = home
            actor.eulerAngles = SCNVector3(0, homeYaw[.yohan] ?? 0, 0)
            setSeated(.yohan, true)
        }
        yohanSequenceID = nil
        yohanFocusID = nil
        yohanRenderedStage = nil
        isYohanScreenZoomed = false
    }

    private func restoreOfficeCamera() {
        guard raphaelFocusID != nil else { return }
        raphaelFocusID = nil
        renderedOffice?.pointOfView = cameraNode
        if let image = raphaelDesktopImage { raphaelScreenMaterial?.diffuse.contents = image }
    }

    private func resetCamera() {
        guard raphaelFocusID == nil, yohanFocusID == nil else { return }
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
                if gesture.state != .ended { return }
            }
            guard self.raphaelFocusID == nil, self.yohanFocusID == nil else { return }
            self.yaw = origin.yaw - Float(move.x) * 0.008
            self.pitch = min(self.pitchRange.upperBound, max(self.pitchRange.lowerBound, origin.pitch + Float(move.y) * 0.004))
            self.applyCamera()
        }
        gestures.onPinch = { [weak self] gesture in
            guard let self = self else { return }
            guard self.raphaelFocusID == nil, self.yohanFocusID == nil else { return }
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
        buildSarahDesk()
        buildGuestSeats()
        buildRearSlats()
        buildAquarium()
        buildScreenWall()

        for (index, agent) in officeAgents.enumerated() {
            let angle = Float.pi - Float(index) * .pi / 2
            let home = SCNVector3(sin(angle) * deskRadius, 0, cos(angle) * deskRadius)
            homes[agent] = home
            homeAngle[agent] = normalized(angle)
            homeYaw[agent] = atan2(-home.x, -home.z)
            buildWorkstation(for: agent, at: home, yaw: homeYaw[agent] ?? 0)
        }
        homes[.sarah] = sarahHome
        homeYaw[.sarah] = 0

        for agent in [.sarah] + officeAgents {
            let robot = agent == .sarah ? makeSeatedSarah() : makeOfficeActor(for: agent)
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
        sun.light?.intensity = 690
        sun.light?.castsShadow = true
        sun.light?.shadowMode = .deferred
        sun.light?.shadowColor = UIColor.black.withAlphaComponent(0.3)
        sun.light?.shadowRadius = 4
        sun.light?.orthographicScale = 19
        sun.eulerAngles = SCNVector3(-1.0, -0.55, 0)
        scene.rootNode.addChildNode(sun)

        // Projecteur sur le bureau de Sarah, comme sur un plateau.
        let spot = SCNNode()
        spot.light = SCNLight()
        spot.light?.type = .spot
        spot.light?.intensity = 520
        spot.light?.spotInnerAngle = 25
        spot.light?.spotOuterAngle = 60
        spot.light?.color = UIColor(red: 1, green: 0.95, blue: 0.86, alpha: 1)
        spot.position = SCNVector3(0, 6.5, 2.2)
        spot.look(at: SCNVector3(0, 0.8, -0.2))
        scene.rootNode.addChildNode(spot)
    }

    private func buildFloor() {
        let floor = shape(SCNCylinder(radius: 9.2, height: 0.2), concrete, at: SCNVector3(0, -0.1, 0))
        floor.scale.z = 1.12
        floor.castsShadow = false
        let parquet = shape(SCNCylinder(radius: 8.92, height: 0.026), paleOak, at: SCNVector3(0, 0.005, 0))
        parquet.scale.z = 1.12
        parquet.castsShadow = false
        let rug = shape(SCNCylinder(radius: 3.25, height: 0.018),
                        UIColor(red: 0.77, green: 0.64, blue: 0.65, alpha: 1),
                        at: SCNVector3(tableCenter.x, 0.026, tableCenter.z))
        rug.scale.z = 0.92
        rug.castsShadow = false
        addFloorHalo(radius: 9.2, extent: 0.55, opacity: 0.24)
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
        halo.scale.y = 1.12
        halo.renderingOrder = 2
    }

    private func buildGuestSeats() {
        for (agent, angle) in zip(officeAgents, guestAngles) {
            let center = SCNVector3(tableCenter.x + sin(angle) * 2.16, 0, tableCenter.z + cos(angle) * 2.16)
            guestSeats[agent] = center
            addOfficeChair(named: "meeting.chair." + agent.rawValue, at: center, yaw: angle + .pi,
                           fabric: pinkFabric, in: scene.rootNode)
        }
    }

    private func addOfficeChair(named name: String, at position: SCNVector3, yaw: Float = 0,
                                fabric: UIColor, in parent: SCNNode) {
        let chair = SCNNode()
        chair.name = name
        chair.position = position
        chair.eulerAngles.y = yaw
        parent.addChildNode(chair)
        let silver = UIColor(white: 0.62, alpha: 1)
        shape(SCNBox(width: 0.83, height: 0.14, length: 0.69, chamferRadius: 0.067),
              fabric, at: SCNVector3(0, 0.51, 0), in: chair)
        let back = shape(SCNBox(width: 0.81, height: 0.66, length: 0.14, chamferRadius: 0.065),
                         fabric, at: SCNVector3(0, 0.84, -0.33), in: chair)
        back.eulerAngles.x = -0.10
        shape(SCNCylinder(radius: 0.055, height: 0.36), silver, at: SCNVector3(0, 0.28, 0), in: chair)
        for side: Float in [-1, 1] {
            box(0.055, 0.18, 0.055, ink, at: SCNVector3(side * 0.416, 0.63, -0.13), in: chair)
            box(0.11, 0.055, 0.37, fabric, at: SCNVector3(side * 0.416, 0.73, -0.055), in: chair)
        }
        for index in 0..<4 {
            let ray = SCNNode()
            ray.eulerAngles.y = .pi / 4 + Float(index) * .pi / 2
            chair.addChildNode(ray)
            box(0.082, 0.045, 0.34, silver, at: SCNVector3(0, 0.10, 0.16), in: ray)
            let wheel = shape(SCNCylinder(radius: 0.048, height: 0.06), ink,
                              at: SCNVector3(0, 0.068, 0.33), in: ray)
            wheel.eulerAngles.z = .pi / 2
        }
    }

    private func buildRearSlats() {
        let wall = SCNNode()
        wall.position.z = -9.56
        scene.rootNode.addChildNode(wall)
        let plaster = UIColor(red: 0.58, green: 0.48, blue: 0.46, alpha: 1)
        box(7.7, 4.12, 0.16, plaster, at: SCNVector3(0, 2.06, 0), in: wall)
        for index in -13...13 {
            box(0.17, 4.06, 0.064, paleOak,
                at: SCNVector3(Float(index) * 0.279, 2.06, 0.095), in: wall)
        }
    }

    private func buildAquarium() {
        aquarium.name = "office.rearAquarium"
        aquarium.position = SCNVector3(0, 0, -8.97)
        aquarium.isPaused = !isVisible
        scene.rootNode.addChildNode(aquarium)
        let waterBlue = UIColor(red: 0.09, green: 0.38, blue: 0.46, alpha: 1)
        box(5.85, 0.72, 0.95, paleOak, at: SCNVector3(0, 0.36, 0), in: aquarium)
        box(5.86, 0.12, 0.96, ink, at: SCNVector3(0, 0.74, 0), in: aquarium)
        box(5.86, 0.12, 0.96, ink, at: SCNVector3(0, 2.30, 0), in: aquarium)
        let backdrop = shape(SCNPlane(width: 5.65, height: 1.52), waterBlue,
                             at: SCNVector3(0, 1.52, -0.43), in: aquarium)
        backdrop.geometry?.firstMaterial?.lightingModel = .constant
        backdrop.geometry?.firstMaterial?.isDoubleSided = true
        backdrop.castsShadow = false
        box(5.55, 0.10, 0.84, UIColor(red: 0.73, green: 0.66, blue: 0.50, alpha: 1),
            at: SCNVector3(0, 0.85, 0), in: aquarium)
        let glazing = SCNMaterial()
        glazing.diffuse.contents = UIColor(red: 0.44, green: 0.82, blue: 0.89, alpha: 1)
        glazing.transparency = 0.13
        glazing.writesToDepthBuffer = false
        glazing.isDoubleSided = true
        for side: Float in [-1, 0, 1] {
            let pane = SCNPlane(width: side == 0 ? 5.65 : 0.87, height: 1.49)
            pane.materials = [glazing]
            let window = SCNNode(geometry: pane)
            window.position = SCNVector3(side * 2.82, 1.54, side == 0 ? 0.44 : 0)
            window.eulerAngles.y = side * .pi / 2
            window.castsShadow = false
            window.renderingOrder = 8
            aquarium.addChildNode(window)
        }
        let leaf = UIColor(red: 0.22, green: 0.55, blue: 0.37, alpha: 1)
        for x: Float in [-2.30, -1.62, 1.68, 2.37] {
            for i in -1...1 {
                let blade = shape(SCNCapsule(capRadius: 0.042, height: 0.52 + CGFloat(1 - abs(i)) * 0.25),
                                  leaf, at: SCNVector3(x + Float(i) * 0.12, 1.11, -0.13), in: aquarium)
                blade.eulerAngles.z = Float(i) * 0.34
                blade.castsShadow = false
            }
        }
        let fishColors: [UIColor] = [.systemOrange, .systemYellow, .systemPink, .systemTeal, .white]
        for (index, color) in fishColors.enumerated() {
            let fish = SCNNode()
            let y = 1.16 + Float(index) * 0.21
            let z = -0.19 + Float(index % 3) * 0.16
            let x = -2.22 + Float(index) * 0.62
            fish.position = SCNVector3(x, y, z)
            aquarium.addChildNode(fish)
            let body = shape(SCNSphere(radius: 0.105), color, at: SCNVector3Zero, in: fish)
            body.scale = SCNVector3(1.48, 0.77, 0.49)
            body.castsShadow = false
            let tail = shape(SCNCone(topRadius: 0, bottomRadius: 0.071, height: 0.14), color,
                             at: SCNVector3(-0.19, 0, 0), in: fish)
            tail.eulerAngles.z = -.pi / 2
            tail.scale.z = 0.35
            tail.castsShadow = false
            for side: Float in [-1, 1] {
                shape(SCNSphere(radius: 0.014), ink,
                      at: SCNVector3(0.096, 0.026, side * 0.042), in: fish).castsShadow = false
            }
            let speed = Double(8 + index)
            let end = SCNVector3(2.28 - Float(index % 2) * 0.36, y + 0.075, z)
            let start = SCNVector3(-2.28 + Float(index % 2) * 0.47, y, z)
            let lap = SCNAction.repeatForever(.sequence([
                .rotateTo(x: 0, y: .pi, z: 0, duration: 0.38, usesShortestUnitArc: true),
                .move(to: start, duration: speed),
                .rotateTo(x: 0, y: 0, z: 0, duration: 0.38, usesShortestUnitArc: true),
                .move(to: end, duration: speed)
            ]))
            fish.runAction(.sequence([.move(to: end, duration: speed * Double((end.x - x) / (end.x - start.x))), lap]))
        }
    }

    private func buildSarahDesk() {
        let silver = UIColor(white: 0.72, alpha: 1)
        let table = shape(SCNCylinder(radius: tableRadius, height: 0.105), paleOak,
                          at: SCNVector3(tableCenter.x, 0.887, tableCenter.z))
        table.name = "sarah.workstation.roundTable"
        shape(SCNCylinder(radius: 0.36, height: 0.79), walnut,
              at: SCNVector3(tableCenter.x, 0.431, tableCenter.z))
        shape(SCNCylinder(radius: 0.68, height: 0.052), ink,
              at: SCNVector3(tableCenter.x, 0.057, tableCenter.z))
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

        box(0.61, 0.034, 0.22, silver, at: SCNVector3(0, 0.961, 1.09), in: desk)
        addKeycaps(to: desk, y: 0.982, centerZ: 1.09, stepX: 0.051, stepZ: 0.045)
        box(0.16, 0.065, 0.21, silver, at: SCNVector3(-0.50, 0.978, 1.11), in: desk)

        let laptop = SCNNode()
        laptop.name = "sarah.workstation.macbook"
        laptop.position = SCNVector3(0.73, 0.96, 1.38)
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

        addOfficeChair(named: "meeting.chair.Sarah", at: sarahHome,
                       fabric: pinkFabric, in: scene.rootNode)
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
                         at: SCNVector3(0, 3.16, -9.19))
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
        station.name = agent.rawValue + ".workstation"

        // Plateau, vraie structure à quatre pieds et caisson à tiroirs.
        box(1.56, 0.10, 1.56, paleOak, at: SCNVector3(0, 0.76, 1.19), in: station)
        for x: Float in [-0.69, 0.69] {
            for z: Float in [0.47, 1.90] {
                box(0.095, 0.71, 0.095, ink, at: SCNVector3(x, 0.355, z), in: station)
            }
        }
        box(1.33, 0.10, 0.09, ink, at: SCNVector3(0, 0.63, 1.86), in: station)
        box(0.37, 0.55, 0.64, walnut, at: SCNVector3(-0.53, 0.36, 1.20), in: station)
        for y: Float in [0.23, 0.40, 0.56] {
            box(0.31, 0.14, 0.038, oak, at: SCNVector3(-0.53, y, 0.86), in: station)
            box(0.093, 0.020, 0.026, brass, at: SCNVector3(-0.53, y, 0.83), in: station)
        }

        box(0.36, 0.035, 0.26, silver, at: SCNVector3(0.07, 0.825, 1.35), in: station)
        box(0.085, 0.27, 0.08, silver, at: SCNVector3(0.07, 0.97, 1.36), in: station)
        // Le développeur de sites Raphaël utilise l’identifiant historique .esther.
        let isRaphael = agent == .esther
        let monitor = shape(SCNBox(width: 1.06, height: 0.61, length: 0.06, chamferRadius: 0.028),
                            isRaphael ? silver : ink, at: SCNVector3(0.07, 1.24, 1.34), in: station)
        monitor.eulerAngles.y = .pi
        let desktop = makeDesktopScreen(for: agent)
        let screen = texturePlate(desktop, width: 1.00, height: 0.563, z: 0.032, parent: monitor)
        if agent == .ethel {
            installAgentChatIcon(on: screen, width: 1.00, height: 0.563, owner: .ethel)
        }
        if agent == .yohan {
            monitor.name = "yohan.workstation.mac"
            yohanMonitor = monitor
            yohanScreenMaterial = screen.geometry?.firstMaterial
            yohanDesktopImage = desktop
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

        addOfficeChair(named: agent.rawValue + ".workstation.chair", at: SCNVector3Zero,
                       fabric: pinkFabric, in: station)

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

    private func makeOfficeActor(for agent: AgentType) -> SCNNode {
        let actor = SCNNode()
        actor.name = agent.rawValue
        let standing = makeRobot(for: agent, seated: false)
        let seated = makeRobot(for: agent, seated: true)
        actor.addChildNode(standing)
        actor.addChildNode(seated)
        standingBodies[agent] = standing
        seatedBodies[agent] = seated
        setSeated(agent, true)
        label(agent.displayName, on: actor, name: "name", height: 1.86)
        return actor
    }

    private func setSeated(_ agent: AgentType, _ seated: Bool) {
        seatedBodies[agent]?.isHidden = !seated
        standingBodies[agent]?.isHidden = seated
    }

    private func makeRobot(for agent: AgentType, seated: Bool) -> SCNNode {
        let tint = UIColor(agent.themeColor)
        let robot = SCNNode()
        let lift: Float = seated ? 0.14 : 0
        box(0.54, 0.55, 0.40, tint, at: SCNVector3(0, 0.70 + lift, 0), in: robot)
        box(0.36, 0.22, 0.07, UIColor.white.withAlphaComponent(0.88), at: SCNVector3(0, 0.72 + lift, 0.194), in: robot)
        shape(SCNSphere(radius: 0.038), tint, at: SCNVector3(0, 0.72 + lift, 0.237), in: robot)
        box(0.78, 0.57, 0.53, tint, at: SCNVector3(0, 1.26 + lift, 0), in: robot)
        box(0.64, 0.34, 0.07, ink, at: SCNVector3(0, 1.28 + lift, 0.26), in: robot)
        for side: Float in [-1, 1] {
            _ = shape(SCNSphere(radius: 0.1), tint, at: SCNVector3(side * 0.38, 1.23 + lift, 0), in: robot)
            let upperArm = shape(SCNCapsule(capRadius: 0.075, height: 0.29), tint,
                                 at: SCNVector3(side * 0.335, 0.75 + lift, 0.012), in: robot)
            upperArm.eulerAngles.z = side * 0.24
            let forearm = shape(SCNCapsule(capRadius: 0.073, height: 0.24), tint,
                                at: SCNVector3(side * 0.34, seated ? 0.83 : 0.54, seated ? 0.30 : 0.065), in: robot)
            forearm.eulerAngles.x = seated ? -.pi / 2 : -0.30
            addMitten(at: SCNVector3(side * 0.33, seated ? 0.83 : 0.405, seated ? 0.44 : 0.108),
                      side: side, tint: tint, in: robot)
        }
        for x: Float in [-0.17, 0.17] {
            box(0.1, 0.09, 0.04, .white, at: SCNVector3(x, 1.28 + lift, 0.31), in: robot)
            if seated {
                box(0.21, 0.15, 0.45, tint, at: SCNVector3(x, 0.60, 0.19), in: robot)
                shape(SCNSphere(radius: 0.09), ink, at: SCNVector3(x, 0.55, 0.39), in: robot)
                box(0.17, 0.38, 0.18, tint, at: SCNVector3(x, 0.34, 0.40), in: robot)
                addShoe(at: SCNVector3(x, 0, 0.43), tint: tint, in: robot)
            } else {
                shape(SCNCapsule(capRadius: 0.084, height: 0.34), tint,
                      at: SCNVector3(x, 0.29, -0.005), in: robot)
                shape(SCNSphere(radius: 0.071), ink, at: SCNVector3(x, 0.15, 0.02), in: robot)
                addShoe(at: SCNVector3(x, 0, 0.05), tint: tint, in: robot)
            }
        }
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
        aquarium.isPaused = !visible
        if !visible {
            restoreOfficeCamera()
            restoreYohanDesk()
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
        if model.activeYohanDeskCall?.id != yohanSequenceID || scheduledAbsentAgent == .yohan {
            restoreYohanDesk()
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
                let agents = ([.sarah] + officeAgents).filter { $0 != scheduledAbsentAgent }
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
            } else if (agent == scheduledAbsentAgent || actors[agent] == nil), let sarah = actors[.sarah] {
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
            actor.position = homes[previous] ?? actor.position
            actor.eulerAngles = SCNVector3(0, homeYaw[previous] ?? 0, 0)
            setSeated(previous, true)
            actor.isHidden = false
            if meetingEnd != nil { meetingNeedsReconcile = true }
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
                        walk(along: Array(pathToTable(from: .yohan, to: yohan.position).reversed().dropFirst()) + [home]),
                        .run { [weak self] node in
                            DispatchQueue.main.async {
                                node.eulerAngles = SCNVector3(0, yaw, 0)
                                self?.setSeated(.yohan, true)
                            }
                        }
                    ]), forKey: "visit")
                }
                displayedAgentCallWasVisit = false
            }
            return false
        }
        // Keep the text reply in Chat when Vision is hidden; do not replay the animation there.
        if case let .answered(replyID, _) = call.stage { lastMessage = replyID }
        guard isVisible else { return true }

        // Le trajet est indépendant du calcul : un résultat rapide attend sur le vrai écran.
        if !call.remote, scheduledAbsentAgent != .yohan, call.deskInput != nil {
            if let deskCall = model.activeYohanDeskCall {
                updateYohanDeskSequence(deskCall, actor: yohan, sarah: sarah, home: home)
            }
            return true
        }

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
            setSeated(.yohan, !call.visitsSarah)
            if !call.visitsSarah {
                yohan.position = home
                yohan.eulerAngles = SCNVector3(0, homeYaw[.yohan] ?? 0, 0)
            } else if case .answered = call.stage {
                yohan.position = spot
                face(yohan, toward: sarahPosition)
            } else {
                let callID = call.id
                yohan.runAction(.sequence([
                    walk(along: pathToTable(from: .yohan, to: spot)),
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

    private func updateYohanDeskSequence(_ call: ChatViewModel.BureauAgentCall,
                                         actor: SCNNode, sarah: SCNNode, home: SCNVector3) {
        if yohanSequenceID == call.id {
            if yohanFocusID == call.id { renderYohanTranslation(call) }
            return
        }
        yohanSequenceID = call.id
        guard let input = call.deskInput else { return }
        let id = call.id
        let arrive: () -> Void = { [weak self] in
            guard let self else { return }
            self.revealYohanMonitor(for: id)
        }
        let inboundAlreadyStarted = displayedAgentCall == id
        displayedAgentCall = id
        displayedAgentCallWasVisit = false
        if let previous = thinkingAgent { actors[previous]?.childNode(withName: "thinking", recursively: false)?.removeFromParentNode() }
        thinkingAgent = nil
        if UIAccessibility.isReduceMotionEnabled || !call.visitsSarah {
            actor.removeAction(forKey: "visit")
            actor.position = home
            actor.eulerAngles = SCNVector3(0, homeYaw[.yohan] ?? 0, 0)
            setSeated(.yohan, true)
            arrive()
        } else if inboundAlreadyStarted {
            actor.removeAction(forKey: "visit")
            label("Yoann, traduis « " + shortText(input, 85) + " ».",
                  on: sarah, name: "speech", height: 2.25)
            let spot = spotNearSarah(for: .yohan)
            let outbound = Array(pathToTable(from: .yohan, to: spot).reversed().dropFirst()) + [home]
            let yaw = homeYaw[.yohan] ?? 0
            actor.runAction(.sequence([
                .wait(duration: 0.5), walk(along: outbound),
                .run { [weak self] node in
                    DispatchQueue.main.async {
                        guard let self, self.yohanSequenceID == id else { return }
                        node.eulerAngles = SCNVector3(0, yaw, 0)
                        self.setSeated(.yohan, true)
                        arrive()
                    }
                }
            ]), forKey: "visit")
        } else {
            visitSarah(agent: .yohan, sarahLines: ["Yoann, viens me voir.", "Traduis « " + shortText(input, 85) + " »."],
                       reply: "D’accord, j’ouvre la traduction sur mon ordinateur.",
                       onReply: nil, onReturn: { arrive() })
        }
    }

    private func makeYohanTranslationScreen(input: String, output: String, waiting: Bool) -> UIImage {
        let size = CGSize(width: 720, height: 405)
        let background = UIColor(red: 0.06, green: 0.08, blue: 0.13, alpha: 1)
        let panel = UIColor(red: 0.11, green: 0.15, blue: 0.22, alpha: 1)
        let accent = UIColor(red: 0.59, green: 0.84, blue: 1, alpha: 1)
        return UIGraphicsImageRenderer(size: size).image { _ in
            background.setFill()
            UIBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
            drawScreenText("YOANN  /  TRADUCTION", x: 34, y: 30, size: 29, color: accent)
            drawScreenText("POSTE DE TRADUCTION", x: 35, y: 72, size: 15, color: .white)
            for x: CGFloat in [32, 370] {
                panel.setFill()
                UIBezierPath(roundedRect: CGRect(x: x, y: 112, width: 318, height: 246), cornerRadius: 19).fill()
            }
            drawScreenText("ORIGINAL", x: 51, y: 137, size: 17, color: accent)
            drawScreenText("TRADUCTION", x: 391, y: 137, size: 17, color: accent)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            paragraph.alignment = .natural
            func drawValue(_ value: String, x: CGFloat, color: UIColor) {
                let font = UIFont.systemFont(ofSize: value.count > 42 ? 27 : 36, weight: .semibold)
                NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color,
                                                               .paragraphStyle: paragraph])
                    .draw(with: CGRect(x: x, y: 182, width: 278, height: 146),
                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            }
            drawValue(input, x: 51, color: .white)
            drawValue(output, x: 391, color: waiting ? accent : .white)
        }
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

    /// Sort du poste par le côté et rejoint la place sans couper la table.
    private func pathToTable(from agent: AgentType, to spot: SCNVector3) -> [SCNVector3] {
        guard let start = homeAngle[agent] else { return [spot] }
        var points: [SCNVector3] = []
        if let home = homes[agent], let yaw = homeYaw[agent] {
            for z: Float in [0.08, 2.24] {
                let x: Float = 1.14
                points.append(SCNVector3(home.x + x * cos(yaw) + z * sin(yaw), 0,
                                         home.z - x * sin(yaw) + z * cos(yaw)))
            }
        }
        points.append(point(at: start, radius: corridorRadius))
        let end = atan2(spot.x - tableCenter.x, spot.z - tableCenter.z)
        let delta = normalized(end - start)
        let count = max(1, Int(ceil(abs(delta) / (.pi / 4))))
        if abs(delta) > 0.01 {
            for index in 1...count {
                let angle = start + delta * Float(index) / Float(count)
                points.append(point(at: angle, radius: corridorRadius))
            }
        }
        if let seat = guestSeats[agent], abs(seat.x - spot.x) + abs(seat.z - spot.z) < 0.02 {
            // Le dossier est derrière l’agent : terminer en arrivant de côté.
            let side: Float = end < 0 ? -1 : 1
            points.append(SCNVector3(spot.x + cos(end) * 0.83 * side, 0,
                                     spot.z - sin(end) * 0.83 * side))
        }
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
        return SCNVector3(side * 2.82, 0, tableCenter.z - 0.20)
    }

    /// Sarah appelle l'agent, il vient par l’allée, répond, puis retourne à son poste.
    private func visitSarah(agent: AgentType, sarahLines: [String], reply: String,
                            onReply: (() -> Void)?, onReturn: (() -> Void)? = nil) {
        guard let actor = actors[agent], let home = homes[agent], let sarah = actors[.sarah] else { return }
        actor.removeAction(forKey: "visit")
        setSeated(agent, false)
        let spot = spotNearSarah(for: agent)
        let inbound = pathToTable(from: agent, to: spot)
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
        steps.append(.run { [weak self] node in
            DispatchQueue.main.async {
                node.eulerAngles = SCNVector3(0, yaw, 0)
                self?.setSeated(agent, true)
                onReturn?()
            }
        })
        let visit = SCNAction.sequence(steps)
        if onReturn != nil { visit.speed = 1.8 }
        actor.runAction(visit, forKey: "visit")
    }

    /// Reconstruit l'entrée à son instant courant, pas à l'instant de l'ouverture de Vision.
    private func gatherForMeeting(elapsed: TimeInterval) {
        let stepDuration = walkTurnDuration + walkMoveDuration
        for (index, agent) in officeAgents.enumerated() {
            guard agent != scheduledAbsentAgent, let seat = guestSeats[agent],
                  let actor = actors[agent], let home = homes[agent] else { continue }
            actor.removeAction(forKey: "visit")
            actor.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            let path = pathToTable(from: agent, to: seat)
            let stagger = Double(index) * 0.35
            let travelled = max(0, elapsed - stagger)
            let completedSteps = Int(travelled / stepDuration)
            actor.eulerAngles.z = 0
            guard completedSteps < path.count else {
                actor.position = seat
                face(actor, toward: tableCenter)
                setSeated(agent, true)
                continue
            }

            setSeated(agent, elapsed < stagger)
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
                    self.setSeated(agent, false)
                    self.face(node, toward: to)
                }
            })
            let remainingMove = walkMoveDuration * (1 - Double(fraction))
            if remainingMove > 0 { steps.append(.move(to: to, duration: remainingMove)) }
            let remainingPath = Array(path.dropFirst(completedSteps + 1))
            if !remainingPath.isEmpty { steps.append(walk(along: remainingPath)) }
            let target = tableCenter
            steps.append(.run { [weak self] node in
                DispatchQueue.main.async {
                    guard let self, self.isVisible else { return }
                    self.face(node, toward: target)
                    self.setSeated(agent, true)
                }
            })
            actor.runAction(.sequence(steps), forKey: "visit")
        }
    }

    private func placeEveryoneAtHome() {
        for (agent, actor) in actors {
            actor.removeAction(forKey: "visit")
            actor.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            setSeated(agent, true)
            actor.position = homes[agent] ?? actor.position
            actor.eulerAngles = SCNVector3(0, homeYaw[agent] ?? 0, 0)
        }
    }

    private func returnEveryoneHome() {
        for (agent, actor) in actors where agent != .sarah && agent != scheduledAbsentAgent {
            guard let home = homes[agent] else { continue }
            let yaw = homeYaw[agent] ?? 0
            actor.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            actor.removeAction(forKey: "visit")
            let current = actor.position
            let homeDelta = abs(current.x - home.x) + abs(current.z - home.z)
            if homeDelta < 0.02 {
                setSeated(agent, true)
                actor.eulerAngles = SCNVector3(0, yaw, 0)
                continue
            }
            let inbound = pathToTable(from: agent, to: guestSeats[agent] ?? current)
            let previous = ([home] + Array(inbound.dropLast())).enumerated().min { lhs, rhs in
                hypot(lhs.element.x - current.x, lhs.element.z - current.z)
                    < hypot(rhs.element.x - current.x, rhs.element.z - current.z)
            }?.offset ?? 0
            let path = Array(([home] + inbound).prefix(previous + 1).reversed())
            setSeated(agent, false)
            actor.runAction(.sequence([
                walk(along: path),
                .run { [weak self] node in
                    DispatchQueue.main.async {
                        node.eulerAngles = SCNVector3(0, yaw, 0)
                        self?.setSeated(agent, true)
                    }
                }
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
