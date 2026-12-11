import SwiftUI
import WebKit

/// The original simulator runs from the application bundle. Only its viewport is
/// bridged back; project content and editing stay in the native Studio.
@available(iOS 15.0, *)
@MainActor
struct LAMStudioBundledPhone: View {
    var projectContent: AnyView? = nil
    var embedded = false
    var zoom: CGFloat = 1
    var openRequest: UUID? = nil
    var projectVisibility: Binding<Bool>? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var viewport: CGRect?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            if !embedded {
                HStack {
                    Button { dismiss() } label: { Label("Studio", systemImage: "chevron.left") }
                    Spacer()
                    Text("Simulateur iPhone").font(.subheadline.bold())
                    Spacer()
                    Text("Hors ligne").font(.caption2).foregroundStyle(.secondary)
                }.padding(.horizontal, 12).padding(.vertical, 7)
            }
            GeometryReader { info in
                let scale = min(max(zoom, 0.65), 1)
                let size = CGSize(width: info.size.width * scale, height: info.size.height * scale)
                ZStack(alignment: .topLeading) {
                    Runtime(hasProject: projectContent != nil, startInProject: embedded,
                            openRequest: openRequest, viewport: $viewport, failed: $failed)
                    if let content = projectContent, let rect = viewport {
                        content
                            .frame(width: size.width * rect.width, height: size.height * rect.height)
                            .clipped()
                            .position(x: size.width * rect.midX, y: size.height * rect.midY)
                            .accessibilityIdentifier("lam.sim.prototype.content")
                    }
                    if failed {
                        Text("Le simulateur local n’a pas pu démarrer.")
                            .font(.caption).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(width: size.width, height: size.height)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .accessibilityIdentifier("lam.sim.phone")
        }
        .onChange(of: viewport != nil) { open in projectVisibility?.wrappedValue = open }
    }

    private struct Runtime: UIViewRepresentable {
        let hasProject: Bool
        let startInProject: Bool
        let openRequest: UUID?
        @Binding var viewport: CGRect?
        @Binding var failed: Bool

        func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

        func makeUIView(context: Context) -> WKWebView {
            let coordinator = context.coordinator
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.allowsInlineMediaPlayback = true
            let root = Bundle.main.resourceURL?.appendingPathComponent("StudioPhone", isDirectory: true)
            let bridge = root?.appendingPathComponent("LAMBridge.js")
            let script = bridge.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            let flags = "window.lamStudioHasProject=\(hasProject);window.lamStudioStartInProject=\(hasProject && startInProject);"
            configuration.userContentController.addUserScript(WKUserScript(
                source: flags + (script ?? ""), injectionTime: .atDocumentStart, forMainFrameOnly: true
            ))
            configuration.userContentController.add(coordinator, name: "lamStudioViewport")
            let view = WKWebView(frame: .zero, configuration: configuration)
            view.navigationDelegate = coordinator
            view.uiDelegate = coordinator
            view.isOpaque = false
            view.backgroundColor = .clear
            view.scrollView.backgroundColor = .clear
            view.scrollView.contentInsetAdjustmentBehavior = .never
            view.scrollView.bounces = false
            view.scrollView.isScrollEnabled = false
            if let file = root?.appendingPathComponent("index.html"),
               script != nil, FileManager.default.fileExists(atPath: file.path) {
                coordinator.source = file
                view.loadFileURL(file, allowingReadAccessTo: file)
            } else {
                DispatchQueue.main.async { coordinator.owner.failed = true }
            }
            return view
        }

        func updateUIView(_ uiView: WKWebView, context: Context) {
            context.coordinator.owner = self
            context.coordinator.openRequestedProject(in: uiView)
        }

        static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
            uiView.configuration.userContentController.removeScriptMessageHandler(forName: "lamStudioViewport")
            uiView.navigationDelegate = nil
            uiView.uiDelegate = nil
        }

        @MainActor
        final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
            var owner: Runtime
            var source: URL?
            private var ready = false
            private var lastRequest: UUID?

            init(owner: Runtime) { self.owner = owner }

            func openRequestedProject(in view: WKWebView) {
                guard ready, owner.hasProject, let request = owner.openRequest, request != lastRequest else { return }
                lastRequest = request
                view.evaluateJavaScript("if (!document.querySelector('.app-view.active.lam-studio-project-active')) window.openApp?.('lam-studio-project');", completionHandler: nil)
            }

            func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
                ready = true
                openRequestedProject(in: webView)
            }

            func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { owner.failed = true }
            func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { owner.failed = true }

            func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                         decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
                let allowed = !ready && navigationAction.targetFrame?.isMainFrame == true &&
                    navigationAction.request.url?.standardizedFileURL == source?.standardizedFileURL
                decisionHandler(allowed ? .allow : .cancel)
            }

            func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                         initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                         decisionHandler: @escaping (WKPermissionDecision) -> Void) { decisionHandler(.deny) }

            func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
                guard message.name == "lamStudioViewport", message.frameInfo.isMainFrame,
                      let payload = message.body as? [String: Double], owner.hasProject else { return }
                guard let x = payload["x"], let y = payload["y"], let w = payload["w"], let h = payload["h"],
                      [x, y, w, h].allSatisfy({ $0.isFinite }), x >= 0, y >= 0, w > 0, h > 0,
                      x + w <= 1.01, y + h <= 1.01 else { owner.viewport = nil; return }
                owner.viewport = CGRect(x: x, y: y, width: w, height: h)
            }
        }
    }
}
