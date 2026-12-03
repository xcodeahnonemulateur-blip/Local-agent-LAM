import SwiftUI
import UIKit
import WebKit

/// Studio Raphaël.
/// - Code : éditeur pensé pour le code (pas de correction automatique ni de guillemets « intelligents »,
///   numéro de ligne, coloration HTML légère).
/// - Aperçu : rendu WebKit du code, en taille téléphone, tablette ou ordinateur.
/// - Demander à Raphaël : une retouche se demande directement ici, sans repasser par le chat.
/// Aucun site par défaut n'est injecté : le Studio montre uniquement ce que Raphaël a réellement généré.
@available(iOS 14.0, *)
public struct VAICodingStudioView: View {
    @ObservedObject var viewModel: ChatViewModel
    @Environment(\.presentationMode) private var presentationMode

    @State private var codeText: String = ""
    @State private var generatedCode: String = ""
    @State private var selectedTab: StudioTab = .code
    @State private var device: PreviewDevice = .phone
    @State private var reloadToken = UUID()
    @State private var shareURL: URL?
    @State private var request: String = ""
    @State private var isRefining = false
    @State private var notice: StudioNotice?
    @State private var cursorLine = 1

    private enum StudioTab: String { case code, preview }

    enum PreviewDevice: String, CaseIterable, Identifiable {
        case phone, tablet, desktop
        var id: String { rawValue }
        var width: CGFloat {
            switch self {
            case .phone: return 390
            case .tablet: return 820
            case .desktop: return 1280
            }
        }
        var icon: String {
            switch self {
            case .phone: return "iphone"
            case .tablet: return "ipad"
            case .desktop: return "desktopcomputer"
            }
        }
        var label: String {
            switch self {
            case .phone: return "Téléphone"
            case .tablet: return "Tablette"
            case .desktop: return "Ordinateur"
            }
        }
    }

    private struct StudioNotice: Equatable {
        var text: String
        var isError: Bool
    }

    public init(viewModel: ChatViewModel) {
        self.viewModel = viewModel
    }

    private var trimmedCode: String { codeText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasCode: Bool { !trimmedCode.isEmpty }
    /// Un aperçu est possible dès qu'il y a du balisage, même sans document HTML complet.
    private var canPreview: Bool { hasCode && trimmedCode.contains("<") }
    private var isEdited: Bool { hasCode && codeText != generatedCode && !generatedCode.isEmpty }
    private var lineCount: Int { codeText.isEmpty ? 0 : codeText.components(separatedBy: "\n").count }

    /// Un fragment (une section, un composant) est enveloppé dans une page minimale pour l'aperçu.
    private var previewHTML: String {
        let lower = trimmedCode.lowercased()
        if lower.contains("<html") || lower.contains("<!doctype") { return codeText }
        return """
        <!doctype html><html lang="fr"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        </head><body>\(codeText)</body></html>
        """
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                header
                tabSwitcher
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                Group {
                    if selectedTab == .code {
                        codeView
                    } else {
                        previewView
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let notice = notice {
                    noticeBar(notice)
                }
                askBar
            }
        }
        .onAppear {
            let current = viewModel.vaiCurrentCode ?? ""
            codeText = current
            generatedCode = current
            selectedTab = (current.contains("<")) ? .preview : .code
            refreshShareURL()
        }
        .onReceive(viewModel.$vaiCurrentCode) { newCode in
            // Ignore l'écho de nos propres enregistrements : seul un nouveau code venant de Raphaël remplace l'éditeur.
            guard let newCode = newCode, !newCode.isEmpty, newCode != codeText, newCode != generatedCode else { return }
            generatedCode = newCode
            codeText = newCode
            refreshShareURL()
        }
        .onDisappear {
            persistEditedCode()
        }
    }

    // MARK: - En-tête

    private var header: some View {
        HStack(spacing: 10) {
            circleButton("chevron.left", label: "Fermer le Studio") {
                persistEditedCode()
                presentationMode.wrappedValue.dismiss()
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Studio Raphaël")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Text(statusText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(statusColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if hasCode {
                Menu {
                    Button {
                        UIPasteboard.general.string = codeText
                        show("Code copié.", isError: false)
                    } label: {
                        Label("Copier le code", systemImage: "doc.on.doc")
                    }
                    if isEdited {
                        Button(role: .destructive) {
                            codeText = generatedCode
                            persistEditedCode()
                            show("Tes modifications ont été annulées.", isError: false)
                        } label: {
                            Label("Revenir à la version de Raphaël", systemImage: "arrow.uturn.backward")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .accessibilityLabel("Plus d'actions")

                if let url = shareURL {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("Partager le fichier index.html")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private var statusText: String {
        if isRefining { return "Raphaël modifie le site…" }
        if !hasCode { return "Aucun site généré" }
        if isEdited { return "Modifié à la main · \(lineCount) lignes" }
        return "Site généré · \(lineCount) lignes"
    }

    private var statusColor: Color {
        if isRefining { return Color.orange.opacity(0.9) }
        if !hasCode { return Color.white.opacity(0.38) }
        return isEdited ? Color.yellow.opacity(0.85) : Color.green.opacity(0.85)
    }

    private func circleButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: {
            HapticService.shared.buttonTap()
            action()
        }) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.08))
                .clipShape(Circle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(label)
    }

    // MARK: - Onglets

    private var tabSwitcher: some View {
        HStack(spacing: 6) {
            tabButton(.code, title: "Code", icon: "chevron.left.forwardslash.chevron.right")
            tabButton(.preview, title: "Aperçu", icon: "eye.fill")
        }
        .padding(5)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func tabButton(_ tab: StudioTab, title: String, icon: String) -> some View {
        Button(action: {
            HapticService.shared.buttonTap()
            if tab == .preview { persistEditedCode() }
            withAnimation(.easeInOut(duration: 0.18)) { selectedTab = tab }
        }) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(selectedTab == tab ? Color.white.opacity(0.13) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(tab == .preview && !canPreview)
        .opacity(tab == .preview && !canPreview ? 0.36 : 1)
        .accessibilityIdentifier("studio.tab.\(tab.rawValue)")
    }

    // MARK: - Code

    private var codeView: some View {
        Group {
            if !hasCode {
                emptyState(
                    icon: "chevron.left.forwardslash.chevron.right",
                    title: "Pas encore de code",
                    subtitle: "Décris ton site en bas : Raphaël le crée, puis son fichier HTML apparaît ici."
                )
            } else {
                VStack(spacing: 0) {
                    StudioCodeEditor(text: $codeText, cursorLine: $cursorLine)
                    HStack {
                        Text("Ligne \(cursorLine) / \(lineCount)")
                        Spacer()
                        Text("HTML · UTF-8")
                    }
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.42))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                }
                .background(Color(red: 0.035, green: 0.038, blue: 0.045))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
        }
    }

    // MARK: - Aperçu

    private var previewView: some View {
        Group {
            if canPreview {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(PreviewDevice.allCases) { option in
                            Button {
                                HapticService.shared.buttonTap()
                                withAnimation(.easeInOut(duration: 0.2)) { device = option }
                            } label: {
                                Image(systemName: option.icon)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(width: 44, height: 34)
                                    .background(device == option ? Color.white.opacity(0.16) : Color.white.opacity(0.05))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(PlainButtonStyle())
                            .accessibilityLabel("Aperçu \(option.label)")
                        }
                        Spacer()
                        Text("\(device.label) · \(Int(device.width)) px")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.5))
                        Button {
                            HapticService.shared.buttonTap()
                            reloadToken = UUID()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 40, height: 34)
                                .background(Color.white.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .accessibilityLabel("Recharger l'aperçu")
                    }
                    .padding(.horizontal, 14)

                    GeometryReader { geo in
                        let available = max(geo.size.width - 28, 100)
                        let scale = min(1, available / device.width)
                        VAIWebViewRepresentable(htmlContent: previewHTML, reloadToken: reloadToken)
                            .frame(width: device.width, height: max(geo.size.height - 10, 100) / scale)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 22 / scale, style: .continuous))
                            .scaleEffect(scale, anchor: .top)
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                    }
                    .padding(.bottom, 10)
                }
            } else {
                emptyState(
                    icon: "eye.slash",
                    title: "Aucun rendu",
                    subtitle: "L'aperçu apparaît dès que Raphaël a généré une page."
                )
            }
        }
    }

    private func emptyState(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .medium))
                .foregroundColor(.white.opacity(0.62))
            Text(title)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundColor(.white)
            Text(subtitle)
                .font(.system(size: 14))
                .foregroundColor(.white.opacity(0.45))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 34)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Demander à Raphaël

    private func noticeBar(_ notice: StudioNotice) -> some View {
        HStack(spacing: 8) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundColor(notice.isError ? .orange : .green)
            Text(notice.text)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
        .transition(.opacity)
    }

    private var askBar: some View {
        HStack(spacing: 8) {
            TextField(hasCode ? "Demander une modification à Raphaël…" : "Décris le site à créer…", text: $request)
                .font(.system(size: 16))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
                .disabled(isRefining)
                .submitLabel(.send)
                .onSubmit(askRaphael)
                .accessibilityIdentifier("studio.ask.field")

            Button(action: askRaphael) {
                Group {
                    if isRefining {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 17, weight: .bold))
                    }
                }
                .foregroundColor(.white)
                .frame(width: 46, height: 46)
                .background(Color(red: 0.22, green: 0.66, blue: 0.96))
                .clipShape(Circle())
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(isRefining || request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Envoyer la demande à Raphaël")
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    private func askRaphael() {
        let instruction = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty, !isRefining else { return }
        HapticService.shared.buttonTap()
        persistEditedCode()
        request = ""
        isRefining = true
        show("Raphaël travaille sur ta demande…", isError: false)

        VAICodeEngine.shared.buildAndTestWebsite(prompt: refinementPrompt(for: instruction)) { result in
            DispatchQueue.main.async {
                isRefining = false
                switch result {
                case .success(let build):
                    generatedCode = build.html
                    codeText = build.html
                    viewModel.vaiCurrentCode = build.html
                    _ = VAICodeEngine.shared.saveFile(filename: "index.html", content: build.html)
                    refreshShareURL()
                    reloadToken = UUID()
                    withAnimation(.easeInOut(duration: 0.18)) { selectedTab = .preview }
                    show("Révision #\(build.revision) prête et vérifiée dans WebKit.", isError: false)
                case .failure(let error):
                    request = instruction
                    show("Raphaël n'a pas pu appliquer la demande : \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    private func refinementPrompt(for instruction: String) -> String {
        guard hasCode else {
            return """
            NOUVEAU PROJET : conçois le site depuis zéro à partir de cette demande.
            Demande de l'utilisateur : \(instruction)
            Rends un document HTML complet, responsive, en français, sans contenu inventé présenté comme réel.
            """
        }
        var prompt = """
        MODIFICATION : repars du projet existant, conserve tout ce qui fonctionne et applique uniquement cette demande, sans régression.
        Demande de l'utilisateur : \(instruction)
        """
        if let name = viewModel.websiteDraft?.name, !name.isEmpty {
            prompt += "\nNom du projet : \(name)"
        }
        if isEdited {
            // L'utilisateur a retouché le code à la main : ce code fait foi.
            prompt += "\nVoici le code actuel, retouché à la main par l'utilisateur. Pars de ce code :\n\(codeText)"
        }
        return prompt
    }

    // MARK: - Enregistrement

    private func show(_ text: String, isError: Bool) {
        withAnimation(.easeInOut(duration: 0.18)) { notice = StudioNotice(text: text, isError: isError) }
    }

    private func refreshShareURL() {
        guard hasCode else { shareURL = nil; return }
        shareURL = VAICodeEngine.shared.saveFile(filename: "index.html", content: codeText)
    }

    private func persistEditedCode() {
        guard hasCode else { return }
        if generatedCode.isEmpty { generatedCode = codeText }
        viewModel.vaiCurrentCode = codeText
        shareURL = VAICodeEngine.shared.saveFile(filename: "index.html", content: codeText)
    }
}

// MARK: - Éditeur de code

/// UITextView réglé pour le code : aucune correction automatique, aucun guillemet ou tiret « intelligent »,
/// police à chasse fixe et coloration HTML légère (balises, attributs, chaînes, commentaires).
@available(iOS 14.0, *)
struct StudioCodeEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var cursorLine: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.textColor = StudioSyntax.base
        view.font = StudioSyntax.font
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.keyboardType = .asciiCapable
        view.keyboardAppearance = .dark
        view.alwaysBounceVertical = true
        view.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "studio.code.editor"
        context.coordinator.apply(text, to: view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text {
            context.coordinator.apply(text, to: view)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: StudioCodeEditor
        private var pendingHighlight: DispatchWorkItem?

        init(_ parent: StudioCodeEditor) { self.parent = parent }

        func apply(_ text: String, to view: UITextView) {
            let selection = view.selectedRange
            view.attributedText = StudioSyntax.highlight(text)
            let length = (view.text as NSString).length
            view.selectedRange = NSRange(location: min(selection.location, length), length: 0)
            view.typingAttributes = StudioSyntax.baseAttributes
        }

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
            updateLine(view)
            // La coloration est refaite après une courte pause pour ne pas ralentir la frappe.
            pendingHighlight?.cancel()
            let work = DispatchWorkItem { [weak self, weak view] in
                guard let self = self, let view = view, !view.isFirstResponder || view.markedTextRange == nil else { return }
                self.apply(view.text, to: view)
            }
            pendingHighlight = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            updateLine(view)
        }

        private func updateLine(_ view: UITextView) {
            let location = min(view.selectedRange.location, (view.text as NSString).length)
            let prefix = (view.text as NSString).substring(to: location)
            let line = prefix.components(separatedBy: "\n").count
            if parent.cursorLine != line {
                DispatchQueue.main.async { self.parent.cursorLine = line }
            }
        }
    }
}

/// Coloration HTML volontairement simple et rapide.
enum StudioSyntax {
    static let font = UIFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    static let base = UIColor(red: 0.86, green: 0.89, blue: 0.94, alpha: 1)
    static let tag = UIColor(red: 0.42, green: 0.74, blue: 1.0, alpha: 1)
    static let attribute = UIColor(red: 0.69, green: 0.95, blue: 0.77, alpha: 1)
    static let string = UIColor(red: 1.0, green: 0.78, blue: 0.47, alpha: 1)
    static let comment = UIColor(white: 0.5, alpha: 1)

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: base]
    }

    private static let rules: [(NSRegularExpression?, UIColor)] = [
        (try? NSRegularExpression(pattern: "</?[A-Za-z][A-Za-z0-9-]*|/?>"), tag),
        (try? NSRegularExpression(pattern: "\\s[A-Za-z_:][A-Za-z0-9_:.-]*(?==)"), attribute),
        (try? NSRegularExpression(pattern: "\"[^\"\\n]*\"|'[^'\\n]*'"), string),
        (try? NSRegularExpression(pattern: "<!--[\\s\\S]*?-->"), comment)
    ]

    static func highlight(_ text: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: baseAttributes)
        let length = (text as NSString).length
        // Au-delà d'une certaine taille, on garde le texte sans couleur pour rester fluide.
        guard length > 0, length < 120_000 else { return result }
        let whole = NSRange(location: 0, length: length)
        for (regex, color) in rules {
            regex?.enumerateMatches(in: text, range: whole) { match, _, _ in
                if let range = match?.range { result.addAttribute(.foregroundColor, value: color, range: range) }
            }
        }
        return result
    }
}

// MARK: - Aperçu WebKit

/// Prévisualisation WebKit du fichier généré. Aucun contenu par défaut n'est injecté.
/// La page n'est rechargée que si le code change ou si l'utilisateur demande un rechargement,
/// pour ne pas perdre la position de lecture.
@available(iOS 14.0, *)
public struct VAIWebViewRepresentable: UIViewRepresentable {
    public var htmlContent: String
    public var reloadToken: UUID?

    public init(htmlContent: String, reloadToken: UUID? = nil) {
        self.htmlContent = htmlContent
        self.reloadToken = reloadToken
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.accessibilityIdentifier = "studio.preview"
        return webView
    }

    public func updateUIView(_ uiView: WKWebView, context: Context) {
        guard context.coordinator.lastHTML != htmlContent || context.coordinator.lastToken != reloadToken else { return }
        context.coordinator.lastHTML = htmlContent
        context.coordinator.lastToken = reloadToken
        uiView.loadHTMLString(htmlContent, baseURL: nil)
    }

    public final class Coordinator {
        var lastHTML: String?
        var lastToken: UUID?
    }
}
