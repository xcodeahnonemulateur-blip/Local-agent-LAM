import Combine
import SwiftUI
import UIKit
import WebKit

/// Affiche le bureau 3D local et relie son chat au moteur natif de Sarah.
@available(iOS 15.0, *)
struct BureauOvaleView: UIViewRepresentable {
    @ObservedObject var viewModel: ChatViewModel

    func makeCoordinator() -> Coordinator {
        Coordinator(viewModel: viewModel)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.userContentController.add(context.coordinator, name: "saraya")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.93, green: 0.95, blue: 0.92, alpha: 1)
        webView.scrollView.bounces = false
        context.coordinator.webView = webView

        if let page = Bundle.main.url(
            forResource: "index",
            withExtension: "html",
            subdirectory: "BureauOvale"
        ) {
            webView.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "saraya")
        coordinator.webView = nil
        coordinator.cancelPendingReplies()
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        private let viewModel: ChatViewModel
        weak var webView: WKWebView?
        private var replySubscriptions: [Int: AnyCancellable] = [:]
        private var expiredReplies = Set<Int>()

        init(viewModel: ChatViewModel) {
            self.viewModel = viewModel
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }

            switch type {
            case "speak":
                guard let text = body["text"] as? String, !text.isEmpty else { return }
                viewModel.speakMessage(text)
            case "stop":
                viewModel.stopVoiceConversation()
            case "listen":
                viewModel.startVoiceConversation()
            case "reply":
                guard let id = body["id"] as? Int,
                      let text = body["text"] as? String,
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                sendToSarah(text, requestID: id)
            default:
                break
            }
        }

        func cancelPendingReplies() {
            replySubscriptions.values.forEach { $0.cancel() }
            replySubscriptions.removeAll()
            expiredReplies.removeAll()
        }

        private func sendToSarah(_ text: String, requestID: Int) {
            expiredReplies.remove(requestID)
            let startingCount = viewModel.messages.count
            replySubscriptions[requestID] = viewModel.$messages
                .dropFirst()
                .filter { messages in
                    messages.count > startingCount && messages.last?.isFromUser == false
                }
                .prefix(1)
                .sink { [weak self] messages in
                    guard let self, let reply = messages.last?.content else { return }
                    self.replySubscriptions[requestID] = nil
                    self.resolve(requestID: requestID, with: reply)
                }

            viewModel.activeAgent = .sarah
            viewModel.sendMessage(text)

            DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
                guard let self, self.replySubscriptions[requestID] != nil else { return }
                self.replySubscriptions[requestID]?.cancel()
                self.replySubscriptions[requestID] = nil
                self.expiredReplies.insert(requestID)
                self.resolve(requestID: requestID, with: nil)
            }
        }

        private func resolve(requestID: Int, with reply: String?) {
            guard !expiredReplies.contains(requestID) else { return }
            let value: Any = reply.map { $0 as Any } ?? NSNull()
            guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
                  let json = String(data: data, encoding: .utf8) else { return }
            webView?.evaluateJavaScript("window.SarayaBureau?.resolve(\(requestID), \(json))")
        }
    }
}

