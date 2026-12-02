import RealityKit
import SwiftUI
import UIKit

@MainActor
struct VisionAOfficeView: View {
    @ObservedObject var viewModel: ChatViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var openedMessage: Message?

    var body: some View {
        Group {
            if scenePhase == .active {
                VisionAOfficeRenderer(
                    exchange: exchange,
                    workingAgent: workingAgent,
                    speakingAgent: viewModel.isSpeaking ? viewModel.visualSpeakingAgent.map(Self.robotID) : nil,
                    reduceMotion: reduceMotion,
                    openMessage: { openedMessage = $0 }
                )
            } else {
                Color(red: 0.81, green: 0.89, blue: 0.77)
            }
        }
        .sheet(item: $openedMessage) { message in
            NavigationStack {
                ScrollView {
                    Text(message.content)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .navigationTitle(message.isFromUser ? "Question" : "Réponse")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Fermer") { openedMessage = nil }
                    }
                }
            }
        }
        .onChange(of: viewModel.currentConversationId) { _ in openedMessage = nil }
    }

    private var workingAgent: String? {
        guard viewModel.isTyping, let route = viewModel.visionARoute,
              route.conversationID == viewModel.currentConversationId else { return nil }
        return Self.robotID(route.agent)
    }

    private var exchange: [VisionAOfficeRenderer.Bubble] {
        let messages = viewModel.messages
        let questionIndex = messages.lastIndex(where: { $0.isFromUser })
        let latestReply = messages.last.flatMap { $0.isFromUser ? nil : $0 }
        let attributedAgent = latestReply?.agentID.flatMap(AgentType.init(rawValue:)).map(Self.robotID)
        let replyRobot = attributedAgent ?? "sarah"
        var bubbles: [VisionAOfficeRenderer.Bubble] = []
        if let questionIndex {
            let question = messages[questionIndex]
            bubbles.append(.init(message: question, robot: workingAgent ?? attributedAgent ?? "sarah"))
        }
        if let latestReply {
            bubbles.append(.init(message: latestReply, robot: replyRobot))
        }
        return bubbles
    }

    private static func robotID(_ agent: AgentType) -> String {
        switch agent {
        case .sarah: return "sarah"
        case .yohan: return "yohan"
        case .esther: return "raphael"
        case .tom: return "tom"
        case .nathan: return "nathan"
        case .ethel: return "ethel"
        }
    }
}

@MainActor
private struct VisionAOfficeRenderer: UIViewRepresentable {
    struct Bubble: Equatable {
        let message: Message
        let robot: String

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.message.id == rhs.message.id && lhs.robot == rhs.robot
        }
    }

    let exchange: [Bubble]
    let workingAgent: String?
    let speakingAgent: String?
    let reduceMotion: Bool
    let openMessage: (Message) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(UIColor(red: 0.93, green: 0.95, blue: 0.92, alpha: 1))
        view.renderOptions = [.disableMotionBlur, .disableDepthOfField]
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        let coordinator = context.coordinator
        coordinator.workingAgent = workingAgent
        coordinator.speakingAgent = speakingAgent
        coordinator.reduceMotion = reduceMotion
        coordinator.openMessage = openMessage
        coordinator.show(exchange)
    }

    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator: NSObject {
        private let office = VisionAOfficeScene()
        private weak var view: ARView?
        private var displayLink: CADisplayLink?
        private var previousTime: CFTimeInterval?
        private var animationTime: Float = 0
        private var exchange: [Bubble] = []
        private var buttons: [UIButton] = []
        private var lastBounds: CGSize = .zero
        private var zoom: Float = 1
        private var azimuth: Float = 0
        private var cameraNeedsUpdate = true
        var workingAgent: String?
        var speakingAgent: String?
        var reduceMotion = false
        var openMessage: ((Message) -> Void)?

        func attach(to view: ARView) {
            self.view = view
            view.scene.addAnchor(office.anchor)
            view.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
            let pan = UIPanGestureRecognizer(target: self, action: #selector(rotate(_:)))
            pan.maximumNumberOfTouches = 1
            view.addGestureRecognizer(pan)
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFramesPerSecond = 30
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        func stop() {
            displayLink?.invalidate()
            displayLink = nil
            view?.scene.removeAnchor(office.anchor)
            buttons.forEach { $0.removeFromSuperview() }
        }

        func show(_ bubbles: [Bubble]) {
            guard exchange != bubbles, let view else { return }
            exchange = bubbles
            buttons.forEach { $0.removeFromSuperview() }
            buttons = bubbles.map { bubble in
                var configuration = UIButton.Configuration.filled()
                let prefix = bubble.message.isFromUser ? "Question" : "Réponse"
                let text = bubble.message.content
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let preview = String(text.prefix(110))
                configuration.title = text.count > 110 ? preview + "…" : preview
                configuration.titleLineBreakMode = .byTruncatingTail
                configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
                    var attributes = $0
                    attributes.font = .preferredFont(forTextStyle: .footnote)
                    return attributes
                }
                configuration.baseBackgroundColor = bubble.message.isFromUser ? .white : UIColor(red: 0.13, green: 0.22, blue: 0.38, alpha: 1)
                configuration.baseForegroundColor = bubble.message.isFromUser ? .black : .white
                configuration.cornerStyle = .medium
                configuration.contentInsets = .init(top: 6, leading: 9, bottom: 6, trailing: 9)
                let button = UIButton(configuration: configuration)
                button.accessibilityLabel = prefix + " — " + bubble.message.content
                button.accessibilityHint = "Ouvrir le message complet"
                button.addAction(UIAction { [weak self] _ in self?.openMessage?(bubble.message) }, for: .touchUpInside)
                view.addSubview(button)
                return button
            }
        }

        @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
            zoom = min(3, max(0.7, zoom * Float(gesture.scale)))
            gesture.scale = 1
            cameraNeedsUpdate = true
        }

        @objc private func rotate(_ gesture: UIPanGestureRecognizer) {
            let movement = gesture.translation(in: view)
            azimuth += Float(movement.x) * 0.008
            gesture.setTranslation(.zero, in: view)
            cameraNeedsUpdate = true
        }

        @objc private func tick(_ link: CADisplayLink) {
            guard let view, view.bounds.width > 0, view.bounds.height > 0 else { return }
            let delta = Float(min(0.05, link.timestamp - (previousTime ?? link.timestamp)))
            previousTime = link.timestamp
            animationTime += delta
            if cameraNeedsUpdate || lastBounds != view.bounds.size {
                lastBounds = view.bounds.size
                cameraNeedsUpdate = false
                office.positionCamera(aspect: Float(lastBounds.width / lastBounds.height), zoom: zoom, azimuth: azimuth)
            }
            for (id, robot) in office.robots {
                robot.update(delta: delta, time: animationTime,
                             visit: id == workingAgent, speaking: id == speakingAgent, animate: !reduceMotion)
            }
            positionBubbles(in: view)
        }

        private func positionBubbles(in view: ARView) {
            var occupied: [CGRect] = []
            let viewport = view.bounds.insetBy(dx: 4, dy: 4)
            for (bubble, button) in zip(exchange, buttons) {
                guard let robot = office.robots[bubble.robot],
                      let projected = view.project(robot.root.position(relativeTo: nil) + SIMD3(0, 1.55, 0)),
                      viewport.contains(projected), viewport.width > 40 else {
                    button.isHidden = true
                    continue
                }
                button.isHidden = false
                let width = min(viewport.width, 190, max(44, button.intrinsicContentSize.width))
                let height = max(34, button.intrinsicContentSize.height)
                let x = min(max(viewport.minX, projected.x - width / 2), viewport.maxX - width)
                let y = max(viewport.minY, projected.y - height - 4)
                var frame = CGRect(x: x, y: y, width: width, height: height)
                for other in occupied where frame.intersects(other.insetBy(dx: -3, dy: -3)) {
                    frame.origin.y = other.minY - height - 4
                }
                if frame.minY < viewport.minY {
                    frame.origin.y = min(y + height + 4, viewport.maxY - height)
                }
                button.frame = frame.integral
                occupied.append(frame)
            }
        }
    }
}
