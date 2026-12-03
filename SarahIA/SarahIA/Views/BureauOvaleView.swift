import SwiftUI
import SceneKit
import UIKit

@available(iOS 15.0, *)
struct BureauOvaleView: UIViewRepresentable {
    @ObservedObject var viewModel: ChatViewModel

    func makeCoordinator() -> OfficeDirector { OfficeDirector(viewModel: viewModel) }

    func makeUIView(context: Context) -> SCNView {
        let view = OfficeViewport()
        context.coordinator.install(in: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.update()
    }

    static func dismantleUIView(_ view: SCNView, coordinator: OfficeDirector) {
        coordinator.stop()
        view.scene = nil
    }
}

private final class OfficeViewport: SCNView {
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        pointOfView?.camera?.orthographicScale = max(6.6, 8.6 * Double(bounds.height / bounds.width))
    }
}

/// SceneKit draws the geometry. The director owns staging, movement and dialogue.
@available(iOS 15.0, *)
@MainActor
final class OfficeDirector {
    private let model: ChatViewModel
    private let scene = SCNScene()
    private var actors: [AgentType: SCNNode] = [:]
    private var homes: [AgentType: SCNVector3] = [:]
    private var meetingEnd: Date?
    private var meetingSpeaker = -1
    private var handoff: UUID?
    private var phase = -1
    private var lastMessage: UUID?
    private var lastUserMessage: UUID?
    private var thinkingAgent: AgentType?
    private var clock: Timer?
    private let wood = UIColor(red: 0.53, green: 0.32, blue: 0.19, alpha: 1)
    private let ink = UIColor(red: 0.09, green: 0.13, blue: 0.18, alpha: 1)

    init(viewModel: ChatViewModel) { model = viewModel }

    func install(in view: SCNView) {
        view.scene = scene
        view.backgroundColor = UIColor(red: 0.91, green: 0.93, blue: 0.90, alpha: 1)
        view.antialiasingMode = .multisampling2X
        view.allowsCameraControl = true
        // Les déplacements (SCNAction) ont besoin d'une scène qui avance ; 30 images/s suffisent.
        view.isPlaying = true
        view.preferredFramesPerSecond = 30
        view.defaultCameraController.target = SCNVector3Zero
        view.accessibilityLabel = "Bureau ovale, Sarah et son équipe"
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        camera.camera?.orthographicScale = 12
        camera.position = SCNVector3(0, 15, 17)
        camera.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(camera)
        view.pointOfView = camera

        for (type, intensity) in [(SCNLight.LightType.ambient, 640), (.directional, 880)] {
            let lamp = SCNNode()
            lamp.light = SCNLight()
            lamp.light?.type = type
            lamp.light?.intensity = CGFloat(intensity)
            lamp.eulerAngles = SCNVector3(-0.9, -0.5, 0)
            scene.rootNode.addChildNode(lamp)
        }

        let floor = shape(SCNCylinder(radius: 7.5, height: 0.24), wood, at: SCNVector3(0,-0.18,0))
        floor.scale.z = 0.85
        let brass = UIColor(red: 0.78, green: 0.62, blue: 0.34, alpha: 1)
        let border = shape(SCNCylinder(radius: 3.88, height: 0.025), brass, at: .init(0,-0.05,0))
        border.scale.z = 0.78
        let rug = shape(SCNCylinder(radius: 3.8, height: 0.04), .systemTeal, at: .init(0,-0.04,0))
        rug.scale.z = 0.78
        let table = shape(SCNCylinder(radius: 1.65, height: 0.17), wood, at: .init(0,0.77,0))
        table.scale.z = 0.72
        _ = shape(SCNCylinder(radius: 0.44, height: 0.74), ink, at: .init(0,0.37,0))

        for (index, agent) in AgentType.allCases.enumerated() {
            let angle = Double(index) * 2 * .pi / Double(AgentType.allCases.count)
            let home = SCNVector3(Float(sin(angle))*5.2, 0, -Float(cos(angle))*4.3)
            homes[agent] = home
            let desk = SCNNode()
            desk.position = .init(home.x*1.16, 0, home.z*1.16)
            desk.eulerAngles.y = -Float(angle)
            scene.rootNode.addChildNode(desk)
            box(2, 0.12, 0.85, wood, at: .init(0,0.76,0), in: desk)
            for x: Float in [-0.77,0.77] {
                box(0.13,0.75,0.55,ink,at: .init(x,0.375,0),in: desk)
            }
            box(0.14,0.29,0.14,ink,at: .init(0,0.94,0),in: desk)
            box(0.98,0.64,0.12,ink,at: .init(0,1.3,0),in: desk)
            box(0.88,0.52,0.03,.systemTeal,at: .init(0,1.3,0.07),in: desk)

            let ivory = UIColor(red: 1, green: 0.91, blue: 0.73, alpha: 1)
            box(0.7,0.035,0.23,ink,at: .init(0,0.85,0.24),in: desk)
            if agent == .esther {
                for (line, width) in [0.55,0.34,0.49].enumerated() {
                    box(CGFloat(width),0.025,0.01,ivory,at: .init(-0.08,1.42-Float(line)*0.1,0.09),in: desk)
                }
            }
            if index.isMultiple(of: 2) {
                _ = shape(SCNCylinder(radius: 0.14,height: 0.045),brass,at: .init(-0.75,0.85,0),in: desk)
                _ = shape(SCNCylinder(radius: 0.025,height: 0.4),brass,at: .init(-0.75,1.06,0),in: desk)
                let shade = shape(SCNSphere(radius: 0.2),ivory,at: .init(-0.75,1.28,0),in: desk)
                shade.scale.y = 0.62
            } else {
                _ = shape(SCNCylinder(radius: 0.14,height: 0.23),ivory,at: .init(0.76,0.94,0),in: desk)
                for leaf in 0..<4 {
                    let angle = Float(leaf) * .pi / 2
                    let stem = shape(SCNSphere(radius: 0.12), .systemGreen,
                                     at: .init(0.76+0.07*sin(angle),1.12,0.07*cos(angle)),in: desk)
                    stem.scale = .init(0.65,1.35,0.5)
                    stem.eulerAngles = .init(0.55,angle,0)
                }
            }
            let robot = SCNNode()
            robot.position = home
            scene.rootNode.addChildNode(robot)
            actors[agent] = robot
            let tint = UIColor(agent.themeColor)
            box(0.57,0.62,0.44,tint,at: .init(0,0.67,0),in: robot)
            box(0.78,0.57,0.53,tint,at: .init(0,1.26,0),in: robot)
            box(0.64,0.34,0.07,ink,at: .init(0,1.28,0.26),in: robot)
            for side: Float in [-1,1] {
                _ = shape(SCNSphere(radius: 0.1),tint,at: .init(side*0.38,1.23,0),in: robot)
                let arm = shape(SCNCapsule(capRadius: 0.085,height: 0.34),tint,at: .init(side*0.34,0.69,0.06),in: robot)
                arm.eulerAngles.x = -0.3
            }
            for x: Float in [-0.17,0.17] {
                box(0.1,0.09,0.04,.white,at: .init(x,1.28,0.31),in: robot)
                box(0.19,0.35,0.28,ink,at: .init(x,0.18,0),in: robot)
            }
            label(agent.displayName, on: robot, name: "name", height: 1.72)
        }
        update()
    }

    @discardableResult private func shape(_ geometry: SCNGeometry, _ color: UIColor, at position: SCNVector3, in parent: SCNNode? = nil) -> SCNNode {
        let material = SCNMaterial()
        material.diffuse.contents = color
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.position = position
        (parent ?? scene.rootNode).addChildNode(node)
        return node
    }

    private func box(_ w: CGFloat, _ h: CGFloat, _ d: CGFloat, _ color: UIColor, at position: SCNVector3, in parent: SCNNode) {
        shape(SCNBox(width: w, height: h, length: d, chamferRadius: min(0.08,min(w,min(h,d))/3)), color, at: position, in: parent)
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
        let size = CGSize(width: ceil(fit.width)+24, height: ceil(fit.height)+12)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            ink.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero,size: size), cornerRadius: 12).fill()
            caption.drawText(in: CGRect(origin: .zero,size: size).insetBy(dx: 12,dy: 6))
        }
        let plane = SCNPlane(width: size.width/88,height: size.height/88)
        let material = SCNMaterial()
        material.diffuse.contents = image
        material.lightingModel = .constant
        material.isDoubleSided = true
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.name = name
        node.constraints = [SCNBillboardConstraint()]
        node.position.y = height + Float(plane.height)/2
        actor.addChildNode(node)
        if name == "speech" { node.runAction(.sequence([.wait(duration: 8), .removeFromParentNode()])) }
    }

    func update() {
        let busyWithWebsite = model.bureauWebsiteRequest != nil
        let inMeeting = (model.officeMeetingEnd ?? .distantPast) > Date()

        // 1. Le message de l'utilisateur arrive chez Sarah, la patronne.
        if let message = model.messages.last, message.isFromUser, lastUserMessage != message.id,
           Date().timeIntervalSince(message.timestamp) < 30, !busyWithWebsite, let sarah = actors[.sarah] {
            lastUserMessage = message.id
            label("📩 « " + shortText(message.content, 90) + " »", on: sarah, name: "speech", height: 2.2)
        }

        // 2. L'agent qui travaille montre qu'il réfléchit.
        syncThinking()

        // 3. La réponse : un agent autre que Sarah vient la voir, répond, puis retourne à son bureau.
        if let message = model.messages.last, !message.isFromUser, lastMessage != message.id,
           Date().timeIntervalSince(message.timestamp) < 30 {
            lastMessage = message.id
            let agent = AgentType(rawValue: message.agentID ?? "") ?? .sarah
            if agent != .sarah, !busyWithWebsite, !inMeeting {
                runHandoff(for: agent, saying: message.content)
            } else if let actor = actors[agent] {
                label(message.content, on: actor, name: "speech", height: 2.2)
            }
        }
        let now = Date()
        if let end = model.officeMeetingEnd, end > now {
            if meetingEnd != end {
                meetingEnd = end
                for actor in actors.values {
                    actor.removeAction(forKey: "handoff")
                    actor.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
                }
                for (i, agent) in AgentType.allCases.enumerated() {
                    let a = Double(i)*2 * .pi / Double(AgentType.allCases.count)
                    actors[agent]?.position = .init(Float(sin(a))*2.25,0,-Float(cos(a))*1.65)
                    actors[agent]?.eulerAngles.y = -Float(a)
                }
            }
            let turn = max(0, Int(300-end.timeIntervalSince(now))/8)
            if turn != meetingSpeaker {
                meetingSpeaker = turn
                let agents = AgentType.allCases
                let lines = ["On fait le point ?", "Oui, je prends la suite.", "Parfait, on avance."]
                if let actor = actors[agents[turn % agents.count]] {
                    label(lines[turn % lines.count], on: actor, name: "speech", height: 2.2)
                }
            }
            startClock()
            return
        }
        if meetingEnd != nil {
            meetingEnd = nil
            meetingSpeaker = -1
            resetPositions()
        }
        guard let request = model.bureauWebsiteRequest, let developer = actors[.esther],
              let home = homes[.esther], let sarah = actors[.sarah], let sarahHome = homes[.sarah] else {
            if handoff != nil { resetPositions() }
            handoff = nil
            stop()
            return
        }
        if handoff != request.messageID { handoff = request.messageID; phase = -1 }
        let elapsed = now.timeIntervalSince(request.startedAt)
        let destination = SCNVector3(sarahHome.x+1.25,0,sarahHome.z+0.65)
        let currentPhase = elapsed < 3 ? 0 : elapsed < 6 ? 1 : elapsed < 7.5 ? 2 : 3
        let progress = Float(min(1,max(0,elapsed < 7.5 ? elapsed/3 : 1-(elapsed-7.5)/3)))
        developer.position = .init(home.x+(destination.x-home.x)*progress,0,home.z+(destination.z-home.z)*progress)
        if phase != currentPhase {
            phase = currentPhase
            switch phase {
            case 0:
                face(developer, toward: destination)
                label("Raphaël, viens à mon bureau.", on: sarah, name: "speech", height: 2.2)
            case 1: label("Voici la demande : « " + request.text + " »", on: sarah, name: "speech", height: 2.2)
            case 2: label("D’accord Sarah, je m’en occupe.", on: developer, name: "speech", height: 2.2)
            default: developer.eulerAngles.y = atan2(home.x-destination.x,home.z-destination.z)
            }
        }
        if elapsed >= 10.5 {
            stop()
            DispatchQueue.main.async { [weak model] in model?.finishWebsiteHandoff(request.messageID) }
        } else { startClock() }
    }

    private func resetPositions() {
        for (agent, home) in homes {
            actors[agent]?.removeAction(forKey: "handoff")
            actors[agent]?.removeAction(forKey: "waddle")
            actors[agent]?.position = home
            actors[agent]?.eulerAngles = SCNVector3(0, 0, 0)
            actors[agent]?.childNode(withName: "speech", recursively: false)?.removeFromParentNode()
        }
    }

    // MARK: - Synchronisation avec le chat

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
            label("…", on: actor, name: "thinking", height: 1.95)
        }
    }

    /// Tourne un robot vers un point du sol.
    private func face(_ node: SCNNode, toward target: SCNVector3) {
        let dx = target.x - node.position.x
        let dz = target.z - node.position.z
        guard abs(dx) + abs(dz) > 0.01 else { return }
        node.eulerAngles.y = atan2(dx, dz)
    }

    /// Marche jusqu'à un point : le robot se tourne, avance et se dandine.
    private func walk(to target: SCNVector3, duration: TimeInterval) -> SCNAction {
        let turn = SCNAction.run { [weak self] node in
            DispatchQueue.main.async { self?.face(node, toward: target) }
        }
        let steps = max(1, Int(duration / 0.3))
        let waddle = SCNAction.repeat(.sequence([
            .rotateBy(x: 0, y: 0, z: 0.09, duration: 0.15),
            .rotateBy(x: 0, y: 0, z: -0.09, duration: 0.15)
        ]), count: steps)
        let move = SCNAction.move(to: target, duration: duration)
        move.timingMode = .easeInEaseOut
        return .sequence([turn, .wait(duration: 0.05), .group([move, waddle])])
    }

    /// Sarah appelle l'agent, il vient, donne sa réponse, puis retourne à son bureau.
    private func runHandoff(for agent: AgentType, saying content: String) {
        guard let actor = actors[agent], let home = homes[agent],
              let sarah = actors[.sarah], let sarahHome = homes[.sarah] else { return }
        actor.removeAction(forKey: "handoff")
        let side: Float = home.x >= sarahHome.x ? 1 : -1
        let spot = SCNVector3(sarahHome.x + side * 1.2, 0, sarahHome.z + 0.75)
        let name = agent.displayName
        let reply = shortText(content, 160)

        label(name + ", c’est pour toi.", on: sarah, name: "speech", height: 2.2)
        let sequence = SCNAction.sequence([
            walk(to: spot, duration: 1.8),
            .run { [weak self] node in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.face(node, toward: sarahHome)
                    self.label(reply, on: node, name: "speech", height: 2.2)
                }
            },
            .wait(duration: 4.5),
            walk(to: home, duration: 1.8),
            .run { node in
                DispatchQueue.main.async { node.eulerAngles = SCNVector3(0, 0, 0) }
            }
        ])
        actor.runAction(sequence, forKey: "handoff")
    }

    private func startClock() {
        guard clock == nil else { return }
        let timer = Timer(timeInterval: meetingEnd == nil ? 1.0/30 : 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    func stop() { clock?.invalidate(); clock = nil }
}
