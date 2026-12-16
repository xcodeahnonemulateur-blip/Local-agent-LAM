import SwiftUI
import WebKit
import MapKit

/// Bulle de message native avec actions compactes façon ChatGPT.
@available(iOS 14.0, *)
public struct ChatBubbleView: View {
    public let message: Message
    public var isSpeaking: Bool
    public var onSpeak: (() -> Void)?
    public var onRegenerate: (() -> Void)?
    public var showsLiveBrowser = false
    public var onOpenStudio: (() -> Void)?

    public init(
        message: Message,
        isSpeaking: Bool = false,
        isPlayingAudio: Bool = false,
        onSpeak: (() -> Void)? = nil,
        onPlayTapped: (() -> Void)? = nil,
        onRegenerate: (() -> Void)? = nil,
        showsLiveBrowser: Bool = false,
        onOpenStudio: (() -> Void)? = nil
    ) {
        self.message = message
        self.isSpeaking = isSpeaking || isPlayingAudio
        self.onSpeak = onSpeak ?? onPlayTapped
        self.onRegenerate = onRegenerate
        self.showsLiveBrowser = showsLiveBrowser
        self.onOpenStudio = onOpenStudio
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if message.isFromUser {
                Spacer(minLength: 40)
                userBubble
            } else {
                aiBubble
                Spacer(minLength: 40)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }

    private var userBubble: some View {
        VStack(alignment: .trailing, spacing: 4) {
            VStack(alignment: .trailing, spacing: 6) {
                if let data = message.imageData, let uiImage = UIImage(data: data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: 220, maxHeight: 180)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if !message.content.isEmpty && message.content != "📷 [Photo analysée]" {
                    Text(message.content)
                        .font(.system(size: 16, weight: .regular, design: .rounded))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .padding(.horizontal, message.imageData != nil ? 6 : 16)
            .padding(.vertical, message.imageData != nil ? 6 : 10)
            .background(
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color(red: 0.12, green: 0.53, blue: 0.98),
                        Color(red: 0.05, green: 0.45, blue: 0.90)
                    ]),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
            .shadow(color: Color.black.opacity(0.15), radius: 3, x: 0, y: 1)

            Text(message.formattedTime)
                .font(.system(size: 11, weight: .regular, design: .rounded))
                .foregroundColor(LAMInterfaceColors.muted)
                .padding(.trailing, 4)
        }
        .contentShape(Rectangle())
        .contextMenu {
            if !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(action: {
                    UIPasteboard.general.string = message.content
                    HapticService.shared.notificationSuccess()
                }) {
                    Label("Copier", systemImage: "doc.on.doc")
                }

                Button(action: {
                    HapticService.shared.buttonTap()
                    onRegenerate?()
                }) {
                    Label("Régénérer", systemImage: "arrow.clockwise")
                }
            }
        }
        .accessibilityHint("Maintenez appuyé pour copier ou régénérer ce message")
    }

    private var aiBubble: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Image("SarahAvatar")
                .resizable()
                .scaledToFill()
                .frame(width: 28, height: 28)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 2, x: 0, y: 1)

            VStack(alignment: .leading, spacing: 6) {
                if let data = message.imageData, let uiImage = UIImage(data: data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 290, maxHeight: 390)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                        )
                        .shadow(color: Color.black.opacity(0.28), radius: 10, x: 0, y: 5)
                }

                if !message.isVisionReport {
                    let rawContent = message.contentWithoutInlinePayloads
                    let displayContent: String = {
                        if let imgURL = message.detectedImageURL, rawContent.contains(imgURL) {
                            let cleaned = rawContent.replacingOccurrences(of: imgURL, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                            return cleaned.isEmpty ? "🎨 Photo Photoréaliste HD en cours de création..." : cleaned
                        }
                        return rawContent
                    }()

                    // Montrer aussi la réponse textuelle lorsque la carte
                    // existe ; auparavant le message était entièrement caché.
                    if !displayContent.isEmpty {
                        Text(.init(displayContent))
                            .font(.system(size: 16, weight: .regular, design: .rounded))
                            .foregroundColor(LAMInterfaceColors.ink)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .lineSpacing(3)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(LAMInterfaceColors.card)
                            .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 19, style: .continuous)
                                    .stroke(
                                        isSpeaking ? Color.sarahCyan.opacity(0.6) : LAMInterfaceColors.ink.opacity(0.10),
                                        lineWidth: isSpeaking ? 1.5 : 0.5
                                    )
                            )
                            .shadow(color: isSpeaking ? Color.sarahCyan.opacity(0.2) : Color.clear, radius: 8)
                    }
                }

                if #available(iOS 15.0, *), let webActivity = message.webActivity {
                    SarahWebActivityCard(activity: webActivity, live: showsLiveBrowser)
                }

                if let place = message.placeCard {
                    SarahPlaceCardView(place: place)
                        .frame(maxWidth: 280)
                        .accessibilityIdentifier("sarah.chat.placeCard")
                }

                if let youtube = message.detectedYouTubeCard {
                    InlineYouTubeCardView(payload: youtube)
                        .frame(maxWidth: 290)
                }

                if let imageURL = message.detectedImageURL {
                    GeneratedImageCardView(imageURLString: imageURL, promptDescription: message.imageGenerationPrompt ?? message.content)
                        .frame(maxWidth: 290)
                }

                if let musicStyle = message.detectedMusicStyle {
                    MusicTrackCardView(styleName: musicStyle)
                        .frame(maxWidth: 280)
                }

                if message.isVisionReport {
                    VisionReportCardView(messageContent: message.content)
                        .frame(maxWidth: 280)
                }

                // Un seul rendu web. Plus de choix « iPhone virtuel / WebView ».
                if let htmlCode = message.detectedHTMLCode {
                    ResponsiveHTMLPreviewCardView(htmlContent: htmlCode)
                        .frame(maxWidth: 290)
                }

                if message.content.contains("Ouvrir le Studio") {
                    Button(action: { onOpenStudio?() }) {
                        Label("Ouvrir le Studio", systemImage: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color(red: 0.15, green: 0.52, blue: 0.96))
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(BorderlessButtonStyle())
                    .accessibilityLabel("Ouvrir le Studio Raphaël")
                }

                if let alert = message.alertEvent {
                    AlertCardSwiftUIView(alert: alert)
                        .frame(height: 240)
                        .cornerRadius(14)
                }

                // Heure + lecture à voix haute, compact comme dans ChatGPT.
                HStack(spacing: 8) {
                    Text(message.formattedTime)
                        .font(.system(size: 11, weight: .regular, design: .rounded))
                        .foregroundColor(LAMInterfaceColors.muted)
                        .padding(.leading, 4)

                    Button(action: { onSpeak?() }) {
                        Image(systemName: isSpeaking ? "speaker.wave.3.fill" : "speaker.wave.2")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(isSpeaking ? .sarahCyan : LAMInterfaceColors.muted)
                            .frame(width: 30, height: 26)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSpeaking ? Color.sarahCyan.opacity(0.16) : LAMInterfaceColors.surface)
                            )
                    }
                    .buttonStyle(BorderlessButtonStyle())
                    .accessibilityLabel(isSpeaking ? "Arrêter la lecture" : "Lire à voix haute")
                }
            }
        }
    }
}

// MARK: - Carte YouTube inline / mini-ordinateur Sarah

@available(iOS 14.0, *)
private struct InlineYouTubeCardView: View {
    let payload: SarahYouTubeCardPayload
    @State private var isPlaying = false
    @State private var thumbnailImage: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.red.opacity(0.18))
                        .frame(width: 30, height: 30)
                    Image(systemName: "play.rectangle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.red)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("Sarah · Recherche vidéo")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                    Text(payload.query.isEmpty ? "YouTube" : payload.query)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer()
            }

            HStack(spacing: 6) {
                MiniActionStep(text: "Compris")
                MiniActionStep(text: "YouTube")
                MiniActionStep(text: "Trouvé")
            }

            if isPlaying {
                YouTubeInlinePlayerRepresentable(videoId: payload.videoId)
                    .frame(height: 164)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Button(action: {
                    HapticService.shared.buttonTap()
                    isPlaying = true
                }) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.black)
                            .frame(height: 164)

                        if let image = thumbnailImage {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(height: 164)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        Color.black.opacity(thumbnailImage == nil ? 0.0 : 0.18)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        Image(systemName: "play.fill")
                            .font(.system(size: 23, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 56, height: 56)
                            .background(Circle().fill(Color.black.opacity(0.72)))
                    }
                }
                .buttonStyle(BorderlessButtonStyle())
                .accessibilityLabel("Lire la vidéo \(payload.title)")
                .onAppear(perform: loadThumbnail)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(payload.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(payload.channel)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.58))
                        .lineLimit(1)

                    if !payload.duration.isEmpty {
                        Text("•")
                            .foregroundColor(.white.opacity(0.35))
                        Text(payload.duration)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.58))
                    }
                }
            }
        }
        .padding(12)
        .background(Color(red: 0.10, green: 0.11, blue: 0.14))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.7)
        )
    }

    private func loadThumbnail() {
        guard thumbnailImage == nil, let url = URL(string: payload.thumbnailURL) else { return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data = data, let image = UIImage(data: data) else { return }
            DispatchQueue.main.async {
                thumbnailImage = image
            }
        }.resume()
    }
}

@available(iOS 14.0, *)
private struct MiniActionStep: View {
    let text: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 9))
            Text(text)
                .font(.system(size: 9, weight: .semibold))
        }
        .foregroundColor(.white.opacity(0.62))
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.055))
        .clipShape(Capsule())
    }
}

@available(iOS 14.0, *)
private struct YouTubeInlinePlayerRepresentable: UIViewRepresentable {
    let videoId: String

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        load(videoId: videoId, in: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    private func load(videoId: String, in webView: WKWebView) {
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        <style>
        html, body { margin:0; padding:0; width:100%; height:100%; background:#000; overflow:hidden; }
        iframe { width:100%; height:100%; border:0; }
        </style>
        </head>
        <body>
        <iframe src="https://www.youtube-nocookie.com/embed/\(videoId)?autoplay=1&playsinline=1&rel=0" allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.youtube-nocookie.com"))
    }
}

// MARK: - Rendu web unique et responsive

@available(iOS 14.0, *)
private struct ResponsiveHTMLPreviewCardView: View {
    let htmlContent: String
    @State private var isShowingPreview = false
    @State private var isCopied = false

    private var optimizedHTML: String {
        HTMLAdaptiveViewportOptimizer.optimizeHTMLForIPhoneScreen(html: htmlContent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "safari")
                    .foregroundColor(Color(red: 0.15, green: 0.72, blue: 1.0))
                Text("Rendu responsive")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                Button(action: copyCode) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isCopied ? .green : .white.opacity(0.75))
                }
                .buttonStyle(BorderlessButtonStyle())
                .accessibilityLabel("Copier le code")
            }

            Text("Un seul aperçu, automatiquement adapté à la largeur de ton iPhone.")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.65))

            Button(action: {
                HapticService.shared.buttonTap()
                isShowingPreview = true
            }) {
                HStack {
                    Image(systemName: "play.rectangle.fill")
                    Text("Ouvrir le rendu")
                        .fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 13))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(red: 0.15, green: 0.52, blue: 0.96))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(BorderlessButtonStyle())
        }
        .padding(12)
        .background(Color(red: 0.10, green: 0.11, blue: 0.15))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .fullScreenCover(isPresented: $isShowingPreview) {
            ResponsiveHTMLPreviewScreen(htmlContent: optimizedHTML)
        }
    }

    private func copyCode() {
        UIPasteboard.general.string = htmlContent
        HapticService.shared.notificationSuccess()
        isCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            isCopied = false
        }
    }
}

@available(iOS 14.0, *)
private struct ResponsiveHTMLPreviewScreen: View {
    let htmlContent: String
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button(action: { presentationMode.wrappedValue.dismiss() }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Color.white.opacity(0.12)))
                    }
                    Spacer()
                    Text("Rendu")
                        .font(.headline)
                        .foregroundColor(.white)
                    Spacer()
                    Color.clear.frame(width: 36, height: 36)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)

                VirtualIPhoneWebViewRepresentable(htmlContent: htmlContent)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }
}

// MARK: - Vue SwiftUI pour Carte d'Alerte Interactive avec WebView & Plans

@available(iOS 14.0, *)
public struct AlertCardSwiftUIView: View {
    public let alert: AlertEvent
    @State private var isShowingFullMap: Bool = false

    public var body: some View {
        ZStack {
            AlertCardWebRepresentable(alert: alert)

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button(action: { isShowingFullMap = true }) {
                        Text("📍 Agrandir la carte")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.75))
                            .cornerRadius(8)
                    }
                    .padding(8)
                }
            }
        }
        .fullScreenCover(isPresented: $isShowingFullMap) {
            AlertMapRepresentable(alert: alert)
                .ignoresSafeArea()
        }
    }
}

@available(iOS 14.0, *)
public struct AlertCardWebRepresentable: UIViewRepresentable {
    public let alert: AlertEvent

    public func makeUIView(context: Context) -> WKWebView {
        let wv = WKWebView()
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.isScrollEnabled = false
        let html = AlertCardRenderer.shared.renderAlertHTML(for: alert)
        wv.loadHTMLString(html, baseURL: nil)
        return wv
    }

    public func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@available(iOS 14.0, *)
public struct AlertMapRepresentable: UIViewControllerRepresentable {
    public let alert: AlertEvent

    public func makeUIViewController(context: Context) -> AlertMapViewController {
        AlertMapViewController(alert: alert)
    }

    public func updateUIViewController(_ uiViewController: AlertMapViewController, context: Context) {}
}

@available(iOS 14.0, *)
struct ChatBubbleView_Previews: PreviewProvider {
    static var previews: some View {
        VStack(spacing: 12) {
            ChatBubbleView(message: Message(content: "Bonjour Sarah !", isFromUser: true))
            ChatBubbleView(
                message: Message(content: "Bonjour ! Je suis Sarah, comment puis-je vous aider ?", isFromUser: false),
                isSpeaking: true
            )
        }
        .padding()
        .background(Color.black)
        .preferredColorScheme(.dark)
    }
}


// MARK: - Carte native de lieu, compacte + plein écran (MapKit iOS 14+)
@available(iOS 14.0, *)
public struct SarahPlaceCardView: View {
    public let place: SarahPlaceCardPayload
    @State private var showExpandedMap = false

    public init(place: SarahPlaceCardPayload) {
        self.place = place
    }

    public var body: some View {
        VStack(spacing: 7) {
            // Toute la surface de la petite carte (vignette + nom + adresse)
            // ouvre le détail. Les trois boutons restent des actions distinctes.
            Button(action: { showExpandedMap = true }) {
                HStack(alignment: .center, spacing: 9) {
                    ZStack(alignment: .bottomTrailing) {
                        SarahPlaceMapRepresentable(place: place)
                            .frame(width: 105, height: 105)
                            .allowsHitTesting(false)
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(6)
                            .background(Color.black.opacity(0.75))
                            .cornerRadius(7)
                            .padding(5)
                    }
                    .frame(width: 105, height: 105)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(place.name)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if !place.address.isEmpty {
                            Text(place.address)
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.74))
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                        }
                        Label("Ouvrir la carte", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(Color(red: 0.42, green: 0.73, blue: 1.0))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel("Afficher la carte de \(place.name) en plein écran")

            navigationButtons(isExpanded: false)
        }
        .padding(9)
        .background(Color(red: 0.13, green: 0.14, blue: 0.17))
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .fullScreenCover(isPresented: $showExpandedMap) {
            NavigationView {
                VStack(spacing: 0) {
                    // La carte remplit tout l'espace disponible en haut.
                    SarahPlaceMapRepresentable(place: place)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel("Carte du lieu \(place.name)")

                    VStack(alignment: .leading, spacing: 12) {
                        Text(place.name)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.white)
                        if !place.address.isEmpty {
                            Text(place.address)
                                .font(.system(size: 14))
                                .foregroundColor(.white.opacity(0.72))
                        }
                        // En bas, les trois vrais logos et leurs redirections.
                        navigationButtons(isExpanded: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color(red: 0.11, green: 0.11, blue: 0.14))
                }
                .background(Color.black)
                .navigationBarTitle("Carte du lieu", displayMode: .inline)
                .navigationBarItems(trailing: Button("Fermer") { showExpandedMap = false })
            }
            .navigationViewStyle(StackNavigationViewStyle())
            .preferredColorScheme(.dark)
        }
    }

    private func navigationButtons(isExpanded: Bool) -> some View {
        HStack(spacing: isExpanded ? 10 : 5) {
            navigationButton("Plans", assetName: "SarahAppleMapsLogo", isExpanded: isExpanded) {
                openAppleMaps()
            }
            navigationButton("Google Maps", assetName: "SarahGoogleMapsLogo", isExpanded: isExpanded) {
                openGoogleMaps()
            }
            navigationButton("Waze", assetName: "SarahWazeLogo", isExpanded: isExpanded) {
                openWaze()
            }
        }
    }

    private func navigationButton(
        _ title: String,
        assetName: String,
        isExpanded: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: isExpanded ? 7 : 4) {
                Image(assetName)
                    .resizable()
                    .scaledToFit()
                    .frame(width: isExpanded ? 29 : 19, height: isExpanded ? 29 : 19)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: isExpanded ? 12 : 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundColor(.white)
            }
            .frame(maxWidth: .infinity)
            .frame(height: isExpanded ? 66 : 43)
            .background(Color(red: 0.19, green: 0.23, blue: 0.30))
            .cornerRadius(11)
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel("Itinéraire vers \(place.name) avec \(title)")
    }

    private func openAppleMaps() {
        let coordinate = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        item.name = place.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }

    private func openGoogleMaps() {
        let destination = "\(place.latitude),\(place.longitude)"
        openInstalledAppOrFallback(
            nativeURL: "comgooglemaps://?daddr=\(destination)&directionsmode=driving",
            webURL: "https://www.google.com/maps/dir/?api=1&destination=\(destination)"
        )
    }

    private func openWaze() {
        let destination = "\(place.latitude),\(place.longitude)"
        openInstalledAppOrFallback(
            nativeURL: "waze://?ll=\(destination)&navigate=yes",
            webURL: "https://waze.com/ul?ll=\(destination)&navigate=yes"
        )
    }

    /// Essaie l'application installée et revient au lien officiel si elle manque.
    private func openInstalledAppOrFallback(nativeURL: String, webURL: String) {
        guard let native = URL(string: nativeURL), let web = URL(string: webURL) else { return }
        guard UIApplication.shared.canOpenURL(native) else {
            UIApplication.shared.open(web, options: [:], completionHandler: nil)
            return
        }
        UIApplication.shared.open(native, options: [:]) { didOpen in
            if !didOpen {
                DispatchQueue.main.async {
                    UIApplication.shared.open(web, options: [:], completionHandler: nil)
                }
            }
        }
    }
}

@available(iOS 14.0, *)
private struct SarahPlaceMapRepresentable: UIViewRepresentable {
    let place: SarahPlaceCardPayload

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        updateAnnotation(in: map)
        return map
    }

    func updateUIView(_ uiView: MKMapView, context: Context) {
        let existing = uiView.annotations.compactMap { $0 as? MKPointAnnotation }.first
        if existing?.coordinate.latitude == place.latitude &&
            existing?.coordinate.longitude == place.longitude { return }
        updateAnnotation(in: uiView)
    }

    private func updateAnnotation(in map: MKMapView) {
        map.removeAnnotations(map.annotations)
        let coordinate = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        let pin = MKPointAnnotation()
        pin.coordinate = coordinate
        pin.title = place.name
        pin.subtitle = place.address
        map.addAnnotation(pin)
        map.setRegion(
            MKCoordinateRegion(
                center: coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
            ),
            animated: false
        )
    }
}
