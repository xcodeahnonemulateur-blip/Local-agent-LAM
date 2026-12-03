import SwiftUI
import SceneKit
import UIKit

/// Bureau ovale natif (SceneKit, sans page web).
/// Au centre : une bulle vitrée avec Sarah derrière un grand bureau en noyer massif, façon plateau télé.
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

    func makeCoordinator() -> OfficeDirector { OfficeDirector(viewModel: viewModel) }

    func makeUIView(context: Context) -> SCNView {
        let view = OfficeViewport()
        context.coordinator.install(in: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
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
        guard bounds.width > 0 else { return }
        onLayout?(bounds.size)
    }
}

/// Relais des gestes (UIKit a besoin d'un NSObject comme cible).
private final class GestureBridge: NSObject {
    var onPan: ((UIPanGestureRecognizer) -> Void)?
    var onPinch: ((UIPinchGestureRecognizer) -> Void)?
    var onDoubleTap: (() -> Void)?
    @objc func pan(_ gesture: UIPanGestureRecognizer) { onPan?(gesture) }
    @objc func pinch(_ gesture: UIPinchGestureRecognizer) { onPinch?(gesture) }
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
    private var handoff: UUID?
    private var lastMessage: UUID?
    private var lastUserMessage: UUID?
    private var thinkingAgent: AgentType?
    private var clock: Timer?
    private var isVisible = false
    private var isBuilt = false

    // Caméra : toujours centrée sur le bureau de Sarah. On tourne à gauche/droite,
    // la hauteur est limitée (jamais par-dessous) et le zoom ne peut pas rapetisser le bureau.
    private let cameraRig = SCNNode()
    private let cameraTilt = SCNNode()
    private let cameraNode = SCNNode()
    private let gestures = GestureBridge()
    private let defaultYaw: Float = 0
    private let defaultPitch: Float = 0.73
    private let pitchRange: ClosedRange<Float> = 0.38...1.2
    private let zoomRange: ClosedRange<Double> = 0.45...1.0   // 1.0 = tout le bureau visible, jamais plus petit
    private var yaw: Float = 0
    private var pitch: Float = 0.73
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
        // Gris clair, plus reposant pour les yeux, sur tout l'écran.
        view.backgroundColor = UIColor(red: 0.86, green: 0.87, blue: 0.88, alpha: 1)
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
        applyCamera()
        installGestures(on: view)
        (view as? OfficeViewport)?.onLayout = { [weak self] size in
            guard let self = self else { return }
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

    private func resetCamera() {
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
        view.addGestureRecognizer(reset)

        gestures.onPan = { [weak self] gesture in
            guard let self = self, let host = gesture.view else { return }
            let move = gesture.translation(in: host)
            gesture.setTranslation(.zero, in: host)
            self.yaw -= Float(move.x) * 0.008
            self.pitch = min(self.pitchRange.upperBound, max(self.pitchRange.lowerBound, self.pitch + Float(move.y) * 0.004))
            self.applyCamera()
        }
        gestures.onPinch = { [weak self] gesture in
            guard let self = self else { return }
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
            let robot = makeRobot(for: agent)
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
        // Corps en noyer massif, plateau plus foncé qui déborde, façade verte et bande lumineuse.
        arcNode(inner: 1.35, outer: 2.0, height: 0.78, base: 0.04, color: walnut)
        arcNode(inner: 1.28, outer: 2.1, height: 0.08, base: 0.82, color: walnutDark)
        arcNode(inner: 2.0, outer: 2.04, height: 0.5, base: 0.2, color: studioGreen)
        arcNode(inner: 2.04, outer: 2.06, height: 0.04, base: 0.1, color: glowGreen, glow: true)

        // Écrans et micro sur le bureau.
        for x: Float in [-0.75, 0.75] {
            let stand = shape(SCNBox(width: 0.08, height: 0.28, length: 0.08, chamferRadius: 0.02), ink,
                              at: SCNVector3(x, 1.04, sarahHome.z + 1.55))
            stand.castsShadow = true
            let screen = shape(SCNBox(width: 0.7, height: 0.42, length: 0.05, chamferRadius: 0.02), ink,
                               at: SCNVector3(x, 1.36, sarahHome.z + 1.55))
            screen.eulerAngles.y = x < 0 ? 0.35 : -0.35
            emissivePlate(width: 0.62, height: 0.34, color: studioGreen, on: screen, z: -0.03, flipped: true)
        }
        let mic = shape(SCNCylinder(radius: 0.03, height: 0.3), brass, at: SCNVector3(0, 1.0, sarahHome.z + 1.7))
        mic.eulerAngles.x = 0.4

        // Fauteuil de Sarah.
        let chair = SCNNode()
        chair.position = SCNVector3(sarahHome.x, 0, sarahHome.z - 0.55)
        scene.rootNode.addChildNode(chair)
        box(0.8, 0.14, 0.7, ink, at: SCNVector3(0, 0.5, 0), in: chair)
        box(0.8, 1.1, 0.14, ink, at: SCNVector3(0, 1.05, -0.32), in: chair)
        _ = shape(SCNCylinder(radius: 0.06, height: 0.45), brass, at: SCNVector3(0, 0.22, 0), in: chair)
    }

    private func buildScreenWall() {
        let wall = shape(SCNBox(width: 3.6, height: 1.7, length: 0.12, chamferRadius: 0.04), ink,
                         at: SCNVector3(0, 1.35, -2.75))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 340)).image { ctx in
            let colors = [studioGreen.cgColor, UIColor(red: 0.02, green: 0.18, blue: 0.14, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 720, y: 340), options: [])
            }
            let title = NSAttributedString(string: "SARAYA", attributes: [
                .font: UIFont.systemFont(ofSize: 96, weight: .heavy),
                .foregroundColor: UIColor.white,
                .kern: 18
            ])
            let size = title.size()
            title.draw(at: CGPoint(x: (720 - size.width) / 2, y: (340 - size.height) / 2 - 18))
            let subtitle = NSAttributedString(string: "Sarah · Raphaël · Yohan · Tom · Nathan · Ethel", attributes: [
                .font: UIFont.systemFont(ofSize: 26, weight: .semibold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.8)
            ])
            let sub = subtitle.size()
            subtitle.draw(at: CGPoint(x: (720 - sub.width) / 2, y: 230))
        }
        let plate = SCNPlane(width: 3.4, height: 1.55)
        let material = SCNMaterial()
        material.diffuse.contents = image
        material.emission.contents = image
        material.lightingModel = .constant
        plate.materials = [material]
        let node = SCNNode(geometry: plate)
        node.position = SCNVector3(0, 0, 0.065)
        wall.addChildNode(node)
    }

    private func buildWorkstation(for agent: AgentType, at home: SCNVector3, yaw: Float) {
        let tint = UIColor(agent.themeColor)
        let station = SCNNode()
        station.position = home
        station.eulerAngles.y = yaw
        scene.rootNode.addChildNode(station)

        // Le bureau est devant l'agent (vers la bulle), l'agent regarde vers le centre.
        box(1.9, 0.08, 0.85, oak, at: SCNVector3(0, 0.76, 0.85), in: station)
        for x: Float in [-0.85, 0.85] {
            box(0.07, 0.74, 0.75, ink, at: SCNVector3(x, 0.37, 0.85), in: station)
        }
        box(0.12, 0.26, 0.12, ink, at: SCNVector3(0, 0.93, 1.05), in: station)
        let monitor = SCNNode()
        monitor.position = SCNVector3(0, 1.28, 1.08)
        station.addChildNode(monitor)
        box(1.0, 0.6, 0.06, ink, at: SCNVector3Zero, in: monitor)
        emissivePlate(width: 0.9, height: 0.5, color: tint, on: monitor, z: -0.035, flipped: true)
        box(0.6, 0.03, 0.22, ink, at: SCNVector3(0, 0.81, 0.6), in: station)

        // Cloison de couleur derrière l'agent et plaque à son nom.
        let partition = SCNBox(width: 2.1, height: 1.25, length: 0.06, chamferRadius: 0.03)
        let partitionMaterial = SCNMaterial()
        partitionMaterial.diffuse.contents = tint.withAlphaComponent(0.85)
        partition.materials = [partitionMaterial]
        let wall = SCNNode(geometry: partition)
        wall.position = SCNVector3(0, 0.62, -0.75)
        station.addChildNode(wall)

        // Plante.
        let pot = shape(SCNCylinder(radius: 0.18, height: 0.32), UIColor(white: 0.95, alpha: 1), at: SCNVector3(1.25, 0.16, 0.2), in: station)
        pot.castsShadow = true
        for leaf in 0..<5 {
            let a = Float(leaf) * 2 * .pi / 5
            let blade = shape(SCNSphere(radius: 0.16), UIColor(red: 0.22, green: 0.6, blue: 0.32, alpha: 1),
                              at: SCNVector3(1.25 + 0.09 * sin(a), 0.5, 0.2 + 0.09 * cos(a)), in: station)
            blade.scale = SCNVector3(0.6, 1.5, 0.45)
            blade.eulerAngles = SCNVector3(0.45, a, 0)
        }
    }

    private func emissivePlate(width: CGFloat, height: CGFloat, color: UIColor, on parent: SCNNode, z: Float, flipped: Bool) {
        let plane = SCNPlane(width: width, height: height)
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.emission.contents = color
        material.lightingModel = .constant
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.position = SCNVector3(0, 0, z)
        if flipped { node.eulerAngles.y = .pi }
        parent.addChildNode(node)
    }

    private func makeRobot(for agent: AgentType) -> SCNNode {
        let tint = UIColor(agent.themeColor)
        let robot = SCNNode()
        robot.name = agent.rawValue
        box(0.57, 0.62, 0.44, tint, at: SCNVector3(0, 0.67, 0), in: robot)
        box(0.78, 0.57, 0.53, tint, at: SCNVector3(0, 1.26, 0), in: robot)
        box(0.64, 0.34, 0.07, ink, at: SCNVector3(0, 1.28, 0.26), in: robot)
        for side: Float in [-1, 1] {
            _ = shape(SCNSphere(radius: 0.1), tint, at: SCNVector3(side * 0.38, 1.23, 0), in: robot)
            let arm = shape(SCNCapsule(capRadius: 0.085, height: 0.34), tint, at: SCNVector3(side * 0.34, 0.69, 0.06), in: robot)
            arm.eulerAngles.x = -0.3
        }
        for x: Float in [-0.17, 0.17] {
            box(0.1, 0.09, 0.04, .white, at: SCNVector3(x, 1.28, 0.31), in: robot)
            box(0.19, 0.35, 0.28, ink, at: SCNVector3(x, 0.18, 0), in: robot)
        }
        if agent == .sarah {
            // Petite couronne dorée de la patronne.
            for i in 0..<5 {
                let a = Float(i) * 2 * .pi / 5
                let spike = shape(SCNCone(topRadius: 0, bottomRadius: 0.06, height: 0.16), brass,
                                  at: SCNVector3(0.2 * sin(a), 1.62, 0.17 * cos(a)), in: robot)
                spike.castsShadow = false
            }
        }
        label(agent.displayName, on: robot, name: "name", height: 1.78)
        return robot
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
            // Rien ne doit rester à mi-chemin pendant que le bureau est caché.
            for (agent, actor) in actors where actor.action(forKey: "visit") != nil {
                actor.removeAction(forKey: "visit")
                actor.position = homes[agent] ?? actor.position
                actor.eulerAngles = SCNVector3(0, homeYaw[agent] ?? 0, 0)
            }
        }
    }

    func update() {
        guard isBuilt else { return }
        let busyWithWebsite = model.bureauWebsiteRequest != nil
        let inMeeting = (model.officeMeetingEnd ?? .distantPast) > Date()

        // 1. Le message de l'utilisateur arrive chez Sarah.
        if let message = model.messages.last, message.isFromUser, lastUserMessage != message.id,
           Date().timeIntervalSince(message.timestamp) < 30, !busyWithWebsite, let sarah = actors[.sarah] {
            lastUserMessage = message.id
            label("📩 « " + shortText(message.content, 90) + " »", on: sarah, name: "speech", height: 2.25)
        }

        // 2. L'agent qui travaille montre qu'il réfléchit.
        syncThinking()

        // 3. Réunion : tout le monde rejoint la bulle de Sarah.
        if let end = model.officeMeetingEnd, end > Date() {
            if meetingEnd != end {
                meetingEnd = end
                gatherForMeeting()
            }
            let turn = max(0, Int(300 - end.timeIntervalSince(Date())) / 8)
            if turn != meetingSpeaker {
                meetingSpeaker = turn
                let agents = AgentType.allCases
                let lines = ["On fait le point ?", "Oui, je prends la suite.", "Parfait, on avance."]
                if let actor = actors[agents[turn % agents.count]] {
                    label(lines[turn % lines.count], on: actor, name: "speech", height: 2.25)
                }
            }
            startClock()
            return
        }
        if meetingEnd != nil {
            meetingEnd = nil
            meetingSpeaker = -1
            stop()
            returnEveryoneHome()
        }

        // 4. Demande de site : Sarah appelle Raphaël, il vient, accepte, puis le brief s'ouvre.
        if let request = model.bureauWebsiteRequest {
            if handoff != request.messageID {
                handoff = request.messageID
                lastMessage = model.messages.last?.id
                let id = request.messageID
                guard isVisible else {
                    // Bureau caché : pas d'animation, le brief s'ouvre tout de suite.
                    DispatchQueue.main.async { [weak self] in self?.model.finishWebsiteHandoff(id) }
                    return
                }
                visitSarah(
                    agent: .esther,
                    sarahLines: ["Raphaël, viens à mon bureau.", "Voici la demande : « " + shortText(request.text, 120) + " »"],
                    reply: "D’accord Sarah, je m’en occupe.",
                    onReply: { [weak self] in self?.model.finishWebsiteHandoff(id) }
                )
            }
            return
        }
        handoff = nil

        // 5. Réponse d'un agent : il vient voir Sarah, répond, puis retourne à son poste.
        if let message = model.messages.last, !message.isFromUser, lastMessage != message.id,
           Date().timeIntervalSince(message.timestamp) < 30 {
            lastMessage = message.id
            let agent = AgentType(rawValue: message.agentID ?? "") ?? .sarah
            if !isVisible {
                // Bureau caché : la réponse reste dans le chat, la scène ne rejoue rien en différé.
                actors[agent]?.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            } else if agent != .sarah, !inMeeting {
                visitSarah(agent: agent, sarahLines: [agent.displayName + ", c’est pour toi."],
                           reply: shortText(message.content, 160), onReply: nil)
            } else if let actor = actors[agent] {
                label(shortText(message.content, 200), on: actor, name: "speech", height: 2.25)
            }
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

    /// Chemin d'un poste jusqu'à un point de la bulle : allée autour de la bulle, puis la porte (face à la caméra).
    private func pathIntoBubble(from agent: AgentType, to spot: SCNVector3) -> [SCNVector3] {
        guard let start = homeAngle[agent] else { return [spot] }
        var points = [point(at: start, radius: corridorRadius)]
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
                DispatchQueue.main.async { self?.face(node, toward: target) }
            })
            steps.append(.wait(duration: 0.04))
            let move = SCNAction.move(to: target, duration: 0.55)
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
    private func visitSarah(agent: AgentType, sarahLines: [String], reply: String, onReply: (() -> Void)?) {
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
                    guard let self = self, let sarah = self.actors[.sarah] else { return }
                    self.label(second, on: sarah, name: "speech", height: 2.25)
                }
            })
            steps.append(.wait(duration: 2.6))
        }
        steps.append(.run { [weak self] node in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.face(node, toward: sarahHomePoint)
                self.label(reply, on: node, name: "speech", height: 2.25)
                onReply?()
            }
        })
        steps.append(.wait(duration: 4.0))
        steps.append(walk(along: outbound))
        steps.append(.run { node in
            DispatchQueue.main.async { node.eulerAngles = SCNVector3(0, yaw, 0) }
        })
        actor.runAction(.sequence(steps), forKey: "visit")
    }

    private func gatherForMeeting() {
        let others = AgentType.allCases.filter { $0 != .sarah }
        for (index, agent) in others.enumerated() {
            guard let actor = actors[agent] else { continue }
            actor.removeAction(forKey: "visit")
            actor.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
            let spread = -1.1 + 2.2 * Float(index) / Float(max(1, others.count - 1))
            let seat = SCNVector3(sin(spread) * 2.55, 0, sarahHome.z + 0.95 + cos(spread) * 1.9)
            let target = sarahHome
            actor.runAction(.sequence([
                .wait(duration: Double(index) * 0.35),
                walk(along: pathIntoBubble(from: agent, to: seat)),
                .run { [weak self] node in DispatchQueue.main.async { self?.face(node, toward: target) } }
            ]), forKey: "visit")
        }
    }

    private func returnEveryoneHome() {
        for (agent, actor) in actors where agent != .sarah {
            guard let home = homes[agent] else { continue }
            let yaw = homeYaw[agent] ?? 0
            let path = Array(pathIntoBubble(from: agent, to: actor.position).reversed().dropFirst()) + [home]
            actor.removeAction(forKey: "visit")
            actor.runAction(.sequence([
                walk(along: path),
                .run { node in DispatchQueue.main.async { node.eulerAngles = SCNVector3(0, yaw, 0) } }
            ]), forKey: "visit")
        }
    }

    private func startClock() {
        guard clock == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    func stop() { clock?.invalidate(); clock = nil }
}
