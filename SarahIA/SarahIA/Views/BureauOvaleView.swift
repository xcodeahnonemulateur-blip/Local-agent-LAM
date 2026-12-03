import SwiftUI
import SceneKit
import UIKit

/// Bureau ovale natif (SceneKit, sans page web).
/// Au centre : une bulle vitrée avec Sarah derrière un bureau vert avec deux écrans.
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
    var focusesSarah: Bool = false

    func makeCoordinator() -> OfficeDirector { OfficeDirector(viewModel: viewModel) }

    func makeUIView(context: Context) -> SCNView {
        let view = OfficeViewport()
        context.coordinator.install(in: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.setVisible(isVisible, in: view)
        context.coordinator.setSarahFocus(focusesSarah)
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
    private var focusesSarah = false

    // Caméra : toujours centrée sur le bureau de Sarah. On tourne à gauche/droite,
    // la hauteur est limitée (jamais par-dessous) et le zoom ne peut pas rapetisser le bureau.
    private let cameraRig = SCNNode()
    private let cameraTilt = SCNNode()
    private let cameraNode = SCNNode()
    private let gestures = GestureBridge()
    private let defaultYaw: Float = 0
    private let defaultPitch: Float = 0.73
    private let pitchRange: ClosedRange<Float> = 0.38...1.2
    private let zoomRange: ClosedRange<Double> = 0.20...1.0   // 1.0 = tout le bureau visible, jamais plus petit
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
        yaw = focusesSarah ? 2.04 : defaultYaw
        pitch = focusesSarah ? 0.73 : defaultPitch
        zoom = focusesSarah ? 0.29 : 1.0
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.35
        cameraRig.position = focusesSarah ? SCNVector3(0, 0.63, -0.25) : SCNVector3(0, 0.6, 0.4)
        applyCamera()
        SCNTransaction.commit()
    }

    func setSarahFocus(_ focused: Bool) {
        guard focused != focusesSarah else { return }
        focusesSarah = focused
        resetCamera()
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
        let panels = makeSarahDesktopScreens()
        // SCNPlane regarde vers +z : les deux moniteurs regardent vers Sarah (-z).
        // Le moniteur de gauche depuis le fauteuil est donc du côté +x.
        for (index, x) in ([Float(0.60), Float(-0.60)]).enumerated() {
            box(0.43, 0.04, 0.33, silver, at: SCNVector3(x, 0.96, 1.63), in: desk)
            box(0.095, 0.35, 0.08, silver, at: SCNVector3(x, 1.12, 1.72), in: desk)
            let monitor = shape(
                SCNBox(width: 1.18, height: 0.68, length: 0.056, chamferRadius: 0.026), ink,
                at: SCNVector3(x, 1.47, 1.70), in: desk
            )
            monitor.eulerAngles.y = .pi
            texturePlate(panels[index], width: 1.13, height: 0.63, z: 0.030, parent: monitor)
        }

        box(0.61, 0.034, 0.22, silver, at: SCNVector3(0, 0.961, 1.23), in: desk)
        addKeycaps(to: desk, y: 0.982, centerZ: 1.23, stepX: 0.051, stepZ: 0.045)
        box(0.16, 0.065, 0.21, silver, at: SCNVector3(-0.50, 0.978, 1.25), in: desk)

        let laptop = SCNNode()
        laptop.name = "sarah.workstation.macbook"
        laptop.position = SCNVector3(1.43, 0.96, 0.94)
        laptop.eulerAngles.y = 1.02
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
        let display = shape(SCNPlane(width: 0.665, height: 0.40), ink, at: SCNVector3(0, 0, -0.014), in: lid)
        display.eulerAngles.y = .pi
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

    private func makeSarahDesktopScreens() -> [UIImage] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let wide = UIGraphicsImageRenderer(size: CGSize(width: 1152, height: 324), format: format).image { context in
            let ctx = context.cgContext
            let colors = [UIColor(red: 0.025, green: 0.20, blue: 0.17, alpha: 1).cgColor,
                          UIColor(red: 0.015, green: 0.075, blue: 0.09, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 550, y: 324), options: [])
            }
            for band in 0..<3 {
                let shift = CGFloat(band) * 23
                let wave = UIBezierPath()
                wave.move(to: CGPoint(x: 0, y: 172 + shift))
                wave.addCurve(to: CGPoint(x: 644, y: 181 + shift),
                              controlPoint1: CGPoint(x: 252, y: 322 + shift),
                              controlPoint2: CGPoint(x: 275, y: 14 + shift))
                wave.addCurve(to: CGPoint(x: 1152, y: 134 + shift),
                              controlPoint1: CGPoint(x: 828, y: 280 + shift),
                              controlPoint2: CGPoint(x: 961, y: 94 + shift))
                wave.addLine(to: CGPoint(x: 1152, y: 324))
                wave.addLine(to: CGPoint(x: 0, y: 324))
                wave.close()
                UIColor(red: 0.12, green: 0.73, blue: 0.52, alpha: 0.21 - CGFloat(band) * 0.035).setFill()
                wave.fill()
            }
            // Un seul Dock, sur le moniteur principal. Les icônes sont dessinées localement.
            let apps: [(String, UIColor)] = [
                ("face.smiling", .systemBlue), ("safari", .systemCyan), ("message.fill", .systemGreen),
                ("photo", .systemPink), ("music.note", .systemRed), ("gearshape.fill", .systemGray),
                ("trash", .darkGray)
            ]
            UIColor.white.withAlphaComponent(0.23).setFill()
            UIBezierPath(roundedRect: CGRect(x: 112, y: 259, width: 352, height: 53), cornerRadius: 15).fill()
            let symbols = UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
            for (index, app) in apps.enumerated() {
                let x = 123 + CGFloat(index) * 47 + (index == 6 ? 9 : 0)
                app.1.setFill()
                UIBezierPath(roundedRect: CGRect(x: x, y: 265, width: 38, height: 39), cornerRadius: 9).fill()
                UIImage(systemName: app.0, withConfiguration: symbols)?
                    .withTintColor(.white, renderingMode: .alwaysOriginal)
                    .draw(in: CGRect(x: x + 7, y: 272, width: 24, height: 24))
            }
            UIColor.white.withAlphaComponent(0.35).setFill()
            UIBezierPath(rect: CGRect(x: 404, y: 271, width: 1, height: 27)).fill()
        }
        guard let source = wide.cgImage else { return [wide, wide] }
        return [0, 576].map { x in
            source.cropping(to: CGRect(x: x, y: 0, width: 576, height: 324)).map { UIImage(cgImage: $0) } ?? wide
        }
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
            box(0.22, 0.13, 0.29, ink, at: SCNVector3(side * 0.16, 0.11, 0.50), in: robot)
            let upperArm = shape(SCNCapsule(capRadius: 0.085, height: 0.44), pink,
                                 at: SCNVector3(side * 0.34, 0.97, 0.19), in: robot)
            upperArm.eulerAngles.x = -1.05
            let forearm = shape(SCNCapsule(capRadius: 0.079, height: 0.60), pink,
                                at: SCNVector3(side * 0.33, 0.995, 0.65), in: robot)
            forearm.eulerAngles.x = -.pi / 2
            box(0.16, 0.11, 0.19, ink, at: SCNVector3(side * 0.31, 0.995, 0.97), in: robot)
        }
        label(AgentType.sarah.displayName, on: robot, name: "name", height: 1.91)
        return robot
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
