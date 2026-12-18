import Security
import SwiftUI
import WatchKit
import AVFoundation
import WatchConnectivity
import UserNotifications
import Combine

// Sarahia Watch 1.0.0 - SwiftUI companion, watchOS 10+.
// Le micro est sur la montre : aucun audio n'est capté par l'iPhone
// tant qu'une session de traduction Watch est sélectionnée.
@main
struct SarahiaWatchApp: App {
    @StateObject private var link = SarahiaWatchLink()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environmentObject(link)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    link.sceneChanged(phase)
                }
        }
    }
}

private enum WatchPalette {
    static let violet = Color(red: 0.57, green: 0.25, blue: 0.98)
}

// MARK: - Watch home carousel model (Foundation-only helpers)

private enum WatchHomeCard: String, CaseIterable, Identifiable {
    case translate, voice, piano

    var id: String { rawValue }

    /// Keep a stable order for ties and omit duplicate or obsolete saved identifiers.
    static func ordered(manual: String, usage: [Self: Int]) -> [Self] {
        let saved = manual.split(separator: ",").compactMap { Self(rawValue: String($0)) }
        if !saved.isEmpty {
            var used = Set<Self>()
            return (saved + allCases).filter { used.insert($0).inserted }
        }
        return allCases.enumerated().sorted { left, right in
            let a = usage[left.element, default: 0]
            let b = usage[right.element, default: 0]
            return a == b ? left.offset < right.offset : a > b
        }.map { $0.element }
    }

    static func moving(_ cards: [Self], from: Int, to: Int) -> [Self] {
        guard cards.indices.contains(from), cards.indices.contains(to), from != to else { return cards }
        var result = cards
        let card = result.remove(at: from)
        result.insert(card, at: to)
        return result
    }

    static func dragTarget(_ start: Int, translation: Double, stride: Double, count: Int) -> Int {
        guard count > 0, stride.isFinite, stride > 0, translation.isFinite else { return start }
        // Clamp before integer conversion. Each crossed row center changes the target by one.
        let index = Double(start) + (translation / stride).rounded()
        return Int(max(0, min(Double(count - 1), index)))
    }

    static func encode(_ cards: [Self]) -> String {
        cards.map(\.rawValue).joined(separator: ",")
    }
}

// MARK: - Watch home carousel presentation

private extension WatchHomeCard {
    var title: String {
        switch self {
        case .translate: "Translate Live"
        case .voice: "Parler à Sarah"
        case .piano: "Piano Live"
        }
    }

    var subtitle: String {
        switch self {
        case .translate: "Hébreu ↔ Français"
        case .voice: "Assistant vocal"
        case .piano: "Exercices et notes"
        }
    }

    var symbol: String {
        switch self {
        case .translate: "arrow.left.arrow.right"
        case .voice: "waveform"
        case .piano: "pianokeys"
        }
    }

    var panel: Color {
        switch self {
        case .translate: Color(red: 0.19, green: 0.125, blue: 0.25)
        case .voice: Color(red: 0.22, green: 0.125, blue: 0.21)
        case .piano: Color(red: 0.07, green: 0.20, blue: 0.17)
        }
    }

    var accent: Color {
        switch self {
        case .translate: Color(red: 0.86, green: 0.66, blue: 1.0)
        case .voice: Color(red: 1.0, green: 0.66, blue: 0.85)
        case .piano: Color(red: 0.54, green: 0.94, blue: 0.77)
        }
    }
}

private enum WatchHomeRoute: Hashable {
    case card(WatchHomeCard)
    case agents
}

struct WatchHomeView: View {
    @EnvironmentObject private var link: SarahiaWatchLink
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("lam.watch.carousel.manualOrder.v1") private var savedOrder = ""
    @AppStorage("lam.watch.carousel.usage.translate") private var translateUses = 0
    @AppStorage("lam.watch.carousel.usage.voice") private var voiceUses = 0
    @AppStorage("lam.watch.carousel.usage.piano") private var pianoUses = 0
    @FocusState private var crownFocused: Bool
    @ObservedObject private var siriNavigation = LAMSiriNavigation.shared

    @State private var path: [WatchHomeRoute] = []
    @State private var cards = WatchHomeCard.allCases
    @State private var crownPosition = 0.0
    @State private var firstAppearance = true
    @State private var editing = false

    private var selectedIndex: Int {
        guard crownPosition.isFinite else { return 0 }
        return Int(max(0, min(Double(cards.count - 1), crownPosition.rounded())))
    }

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geometry in
                let compact = geometry.size.height < 172
                VStack(spacing: compact ? 3 : 6) {
                    HStack(spacing: 5) {
                        Text("LAM").fontWeight(.heavy).foregroundStyle(.white)
                        Spacer(minLength: 2)
                        Text("\(selectedIndex + 1)/\(cards.count)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        if !link.reachable {
                            Image(systemName: "iphone.slash")
                                .foregroundStyle(.orange)
                                .accessibilityLabel("Ouvre Sarahia sur l’iPhone")
                        }
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 4)

                    WatchHomePanel(card: cards[selectedIndex], compact: compact) {
                        open(cards[selectedIndex])
                    }
                    .frame(maxHeight: .infinity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: selectedIndex)
                    .simultaneousGesture(DragGesture(minimumDistance: 19).onEnded { value in
                        guard abs(value.translation.width) > abs(value.translation.height),
                              abs(value.translation.width) > 24 else { return }
                        moveSelection(by: value.translation.width < 0 ? 1 : -1)
                    })

                    footer
                }
                .padding(.horizontal, 5)
                .padding(.bottom, compact ? 1 : 3)
            }
            .background(.black)
            .focusable()
            .focused($crownFocused)
            .digitalCrownRotation(
                $crownPosition, from: 0.0, through: Double(WatchHomeCard.allCases.count - 1), by: 1.0,
                sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true
            )
            .navigationBarHidden(true)
            .onAppear {
                if firstAppearance {
                    refreshOrder()
                    firstAppearance = false
                }
                crownFocused = path.isEmpty && !editing
            }
            .onAppear(perform: openSiriDestination)
            .onChange(of: siriNavigation.pending) { _, _ in openSiriDestination() }
            .onChange(of: scenePhase) { _, _ in openSiriDestination() }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, path.isEmpty, !editing else { return }
                // Restore focus only. A wrist raise must not reorder the visible deck.
                crownFocused = true
            }
            .onChange(of: path) { _, routes in crownFocused = routes.isEmpty && !editing }
            .sheet(isPresented: $editing, onDismiss: { crownFocused = path.isEmpty; openSiriDestination() }) {
                WatchHomeOrderEditor(cards: cards) { order in
                    let selected = cards[selectedIndex]
                    savedOrder = WatchHomeCard.encode(order)
                    cards = order
                    crownPosition = Double(order.firstIndex(of: selected) ?? 0)
                }
            }
            .navigationDestination(for: WatchHomeRoute.self) { route in
                switch route {
                case .card(.translate): WatchListeningView(mode: .translate)
                case .card(.voice): WatchListeningView(mode: .voice)
                case .card(.piano): WatchPianoView()
                case .agents: WatchAgentsView()
                }
            }
        }
        .tint(.white)
    }

    private var footer: some View {
        HStack(spacing: 3) {
            Button {
                crownFocused = false
                editing = true
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 31, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Réorganiser les cartes")
            .accessibilityIdentifier("watch.carousel.reorder")

            Spacer(minLength: 0)
            HStack(spacing: 4) {
                ForEach(cards) { card in
                    let index = cards.firstIndex(of: card) ?? 0
                    Button { select(index) } label: {
                        Capsule()
                            .fill(index == selectedIndex ? cards[selectedIndex].accent : .white.opacity(0.26))
                            .frame(width: 13, height: 3)
                            .frame(width: 17, height: 24)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(card.title)
                    .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Cartes")
            .accessibilityValue("\(cards[selectedIndex].title), \(selectedIndex + 1) sur \(cards.count)")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: moveSelection(by: 1)
                case .decrement: moveSelection(by: -1)
                @unknown default: break
                }
            }

            Spacer(minLength: 0)
            Button {
                path.append(.agents)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 31, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Autres agents")
            .accessibilityIdentifier("watch.carousel.otherAgents")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    private func select(_ index: Int) {
        let bounded = max(0, min(index, cards.count - 1))
        if bounded != selectedIndex { crownPosition = Double(bounded) }
        crownFocused = true
    }

    private func moveSelection(by offset: Int) {
        select(selectedIndex + offset)
    }

    private func refreshOrder() {
        cards = WatchHomeCard.ordered(manual: savedOrder, usage: [
            .translate: translateUses, .voice: voiceUses, .piano: pianoUses
        ])
        crownPosition = 0
    }

    private func openSiriDestination() {
        guard scenePhase == .active, siriNavigation.pending != nil else { return }
        if editing { editing = false; return }
        guard let route = siriNavigation.take() else { return }
        let card: WatchHomeCard
        switch route {
        case .translate: card = .translate
        case .piano: card = .piano
        case .voice: card = .voice
        }
        let destination = [WatchHomeRoute.card(card)]
        guard path != destination else { return }
        // Replace, rather than stack, routes issued by Siri.
        open(card, replace: true)
    }

    private func open(_ card: WatchHomeCard, replace: Bool = false) {
        // Count launches only, not Crown movement, finger swipes, or menu previews.
        switch card {
        case .translate: if translateUses < Int.max { translateUses += 1 }
        case .voice: if voiceUses < Int.max { voiceUses += 1 }
        case .piano: if pianoUses < Int.max { pianoUses += 1 }
        }
        if replace { path = [.card(card)] } else { path.append(.card(card)) }
    }
}

private struct WatchHomePanel: View {
    let card: WatchHomeCard
    let compact: Bool
    let open: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            contents(showSubtitle: true, iconSize: compact ? 23 : 35)
            contents(showSubtitle: false, iconSize: 20)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, compact ? 4 : 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 21).fill(
                LinearGradient(colors: [card.accent.opacity(0.20), card.panel, .black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 21).strokeBorder(card.accent.opacity(0.35), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .accessibilityIdentifier("watch.carousel.card.\(card.rawValue)")
    }

    private func contents(showSubtitle: Bool, iconSize: CGFloat) -> some View {
        VStack(spacing: compact ? 3 : 5) {
            Image(systemName: card.symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(card.accent)
                .accessibilityHidden(true)
            Text(card.title)
                .font(.headline.weight(.bold))
                .minimumScaleFactor(0.72)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if showSubtitle {
                Text(card.subtitle)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.white.opacity(0.8))
            }
            Button(action: open) {
                Text("Démarrer")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.black.opacity(0.86))
                    .frame(maxWidth: .infinity, minHeight: 39)
                    .background(card.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint(card.title)
            .accessibilityIdentifier("watch.carousel.start")
        }
    }
}

private struct WatchHomeOrderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cards: [WatchHomeCard]
    @GestureState private var drag: Drag?
    private let save: ([WatchHomeCard]) -> Void

    private struct Drag: Equatable {
        let card: WatchHomeCard
        let translation: CGFloat
    }

    init(cards: [WatchHomeCard], save: @escaping ([WatchHomeCard]) -> Void) {
        _cards = State(initialValue: cards)
        self.save = save
    }

    var body: some View {
        GeometryReader { geometry in
            let gap = CGFloat(3)
            let row = max(29, min(43, (geometry.size.height - 79 - 2 * gap) / 3))
            let stride = row + gap

            VStack(spacing: gap) {
                Text("Réorganiser")
                    .font(.headline.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Glisse les cartes")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ZStack(alignment: .top) {
                    ForEach(cards) { card in
                        let index = cards.firstIndex(of: card) ?? 0
                        item(card, index: index, row: row, stride: stride)
                            .offset(y: position(of: card, at: index, stride: stride))
                            .zIndex(drag?.card == card ? 1 : 0)
                    }
                }
                .frame(height: row * CGFloat(cards.count) + gap * CGFloat(cards.count - 1))
                Button("Terminé") { dismiss() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(WatchPalette.violet)
                    .accessibilityIdentifier("watch.carousel.reorder.done")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 5)
        }
        .background(.black)
    }

    private func item(_ card: WatchHomeCard, index: Int, row: CGFloat, stride: CGFloat) -> some View {
        HStack(spacing: 6) {
            Image(systemName: card.symbol)
                .foregroundStyle(card.accent)
                .accessibilityHidden(true)
            Text(card.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.74)
            Spacer(minLength: 2)
            Image(systemName: "line.3.horizontal")
                .font(.caption.weight(.semibold))
                .foregroundStyle(card.accent)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 7)
        .frame(height: row)
        .frame(maxWidth: .infinity)
        .background(card.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(card.accent.opacity(drag?.card == card ? 0.9 : 0.25), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .updating($drag) { value, state, _ in
                    state = Drag(card: card, translation: value.translation.height)
                }
                .onEnded { value in
                    move(from: index, to: target(for: index, translation: value.translation.height, stride: stride))
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.title)
        .accessibilityValue("Position \(index + 1) sur \(cards.count)")
        .accessibilityHint("Glissez la carte ou utilisez les actions pour la déplacer.")
        .accessibilityAction(named: Text("Monter")) { move(from: index, to: index - 1) }
        .accessibilityAction(named: Text("Descendre")) { move(from: index, to: index + 1) }
        .accessibilityIdentifier("watch.carousel.reorder.\(card.rawValue)")
    }

    private func target(for index: Int, translation: CGFloat, stride: CGFloat) -> Int {
        WatchHomeCard.dragTarget(index, translation: Double(translation), stride: Double(stride), count: cards.count)
    }

    private func position(of card: WatchHomeCard, at index: Int, stride: CGFloat) -> CGFloat {
        guard let drag, let source = cards.firstIndex(of: drag.card) else { return CGFloat(index) * stride }
        if card == drag.card {
            let lower = -CGFloat(source) * stride
            let upper = CGFloat(cards.count - source - 1) * stride
            return CGFloat(source) * stride + min(upper, max(lower, drag.translation))
        }
        let destination = target(for: source, translation: drag.translation, stride: stride)
        let proposed = WatchHomeCard.moving(cards, from: source, to: destination)
        return CGFloat(proposed.firstIndex(of: card) ?? index) * stride
    }

    private func move(from: Int, to: Int) {
        let updated = WatchHomeCard.moving(cards, from: from, to: to)
        guard updated != cards else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            cards = updated
        }
        save(updated)
    }
}

private enum ListeningMode: String {
    case voice
    case translate
}

private struct WatchListeningView: View {
    @EnvironmentObject private var link: SarahiaWatchLink
    let mode: ListeningMode
    @State private var started = false

    var body: some View {
        if mode == .translate {
            translatePanel
        } else {
            VStack(spacing: 4) {
                ScrollView {
                    VStack(spacing: 6) {
                        sessionTitle("Parler à Sarah", symbol: "waveform", accent: WatchHomeCard.voice.accent)
                        Image(systemName: capturing ? "mic.fill" : "mic.slash")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(WatchHomeCard.voice.accent)
                            .frame(width: 50, height: 50)
                            .background(WatchHomeCard.voice.panel, in: Circle())
                            .accessibilityHidden(true)
                        statusLine
                        if capturing {
                            ProgressView(value: link.inputLevel)
                                .tint(WatchHomeCard.voice.accent)
                                .accessibilityLabel("Niveau du microphone")
                        }
                        if !link.recognizedText.isEmpty {
                            Text(link.recognizedText)
                                .font(.caption)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 4)
                }
                recordingControl(accent: WatchHomeCard.voice.accent)
            }
            .padding(.horizontal, 3)
            .background(.black)
            .onAppear {
                guard !started else { return }
                started = true
                link.start(mode: mode.rawValue)
            }
            .onDisappear { if link.activeMode == "voice" { link.stop() } }
        }
    }

    private var capturing: Bool {
        link.activeMode == mode.rawValue && link.isMicCapturing && link.reachable
    }

    private var canStop: Bool {
        link.isRecording || link.isWaitingForStart || link.isStarting
    }

    private var sessionStatus: String {
        if !link.reachable {
            // Preserve a specific error or recovery instruction, never a stale success.
            let neutral = ["", "Micro Apple Watch actif", "Prêt à écouter", "Micro arrêté"]
            return neutral.contains(link.message) ? "iPhone indisponible" : link.message
        }
        let neutral = ["", "Micro Apple Watch actif", "Prêt à écouter", "Micro arrêté"]
        if !neutral.contains(link.message) { return link.message }
        if link.isWaitingForStart || link.isStarting { return "Connexion en cours…" }
        if mode == .translate { return link.translationStatus }
        if capturing { return "Micro actif" }
        return canStop ? "Micro en pause" : link.message.isEmpty ? "Prêt à écouter" : link.message
    }

    private var statusLine: some View {
        Text(sessionStatus)
            .font(.caption2.weight(.medium))
            .foregroundStyle(link.reachable ? Color.white.opacity(0.82) : Color.orange)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("watch.session.status")
    }

    private func sessionTitle(_ title: String, symbol: String, accent: Color) -> some View {
        Label(title, systemImage: symbol)
            .font(.headline.weight(.bold))
            .foregroundStyle(accent)
            .minimumScaleFactor(0.75)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }

    private func recordingControl(accent: Color) -> some View {
        Button {
            if canStop { link.stop() }
            else { link.start(mode: mode.rawValue) }
        } label: {
            Label(canStop ? "Arrêter" : "Démarrer", systemImage: canStop ? "stop.fill" : "mic.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(canStop ? Color.white : Color.black)
                .minimumScaleFactor(0.75)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(canStop ? Color(red: 0.67, green: 0.09, blue: 0.18) : accent, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("watch.session.recording-control")
    }

    @State private var showTranscript = false
    @State private var showLanguagePicker = false
    @State private var selectedSource = "he"
    @State private var selectedTarget = "fr"

    private func languageLabel(_ code: String) -> (flag: String, name: String) {
        switch code {
        case "fr": return ("🇫🇷", "Français")
        case "en": return ("🇬🇧", "Anglais")
        default: return ("🇮🇱", "Hébreu")
        }
    }

    private var translatePanel: some View {
        let accent = WatchHomeCard.translate.accent
        return VStack(spacing: 4) {
            ScrollView {
                VStack(spacing: 5) {
                    sessionTitle("Translate Live", symbol: "globe", accent: accent)
                    HStack(spacing: 4) {
                        Button {
                            selectedSource = link.sourceLanguage
                            selectedTarget = link.targetLanguage
                            showLanguagePicker = true
                        } label: {
                            Text("\(languageLabel(link.sourceLanguage).name) → \(languageLabel(link.targetLanguage).name)")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .padding(.horizontal, 4)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(WatchHomeCard.translate.panel, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Langues : \(languageLabel(link.sourceLanguage).name) vers \(languageLabel(link.targetLanguage).name)")
                        Button {
                            link.setTranslationLanguages(source: link.targetLanguage, target: link.sourceLanguage)
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.caption.weight(.bold))
                                .frame(width: 44, height: 44)
                                .background(WatchHomeCard.translate.panel, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Inverser les langues")
                    }
                    .foregroundStyle(accent)
                    .disabled(!link.canChangeTranslationLanguages)
                    statusLine
                    VStack(alignment: .leading, spacing: 4) {
                        Text(link.frenchText.isEmpty ? "La traduction apparaît ici" : link.frenchText)
                            .font(.subheadline.weight(.semibold))
                            .environment(\.layoutDirection, link.targetLanguage == "he" ? .rightToLeft : .leftToRight)
                            .foregroundStyle(link.frenchText.isEmpty ? Color.secondary : Color.white)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !link.recognizedText.isEmpty {
                            Divider()
                            Text(link.recognizedText)
                                .font(.caption)
                                .foregroundStyle(accent)
                                .lineLimit(2)
                                .environment(\.layoutDirection, link.sourceLanguage == "he" ? .rightToLeft : .leftToRight)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(6)
                    .background(WatchHomeCard.translate.panel, in: RoundedRectangle(cornerRadius: 12))
                    HStack(spacing: 4) {
                        Button { showTranscript = true } label: {
                            Image(systemName: "text.alignleft")
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(WatchHomeCard.translate.panel, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Afficher la traduction complète")
                        Button { link.togglePhoneVoice() } label: {
                            Image(systemName: link.phoneVoiceEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(WatchHomeCard.translate.panel, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(!link.reachable)
                        .accessibilityLabel(link.phoneVoiceEnabled ? "Couper la voix sur iPhone" : "Activer la voix sur iPhone")
                    }
                    .foregroundStyle(accent)
                }
                .padding(.horizontal, 3)
            }
            recordingControl(accent: accent)
        }
        .padding(.horizontal, 3)
        .background(.black)
        .sheet(isPresented: $showLanguagePicker) { languagePicker }
        .sheet(isPresented: $showTranscript) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Traduction").font(.headline)
                    Text(link.frenchText.isEmpty ? "Aucune traduction" : link.frenchText)
                        .environment(\.layoutDirection, link.targetLanguage == "he" ? .rightToLeft : .leftToRight)
                    if !link.recognizedText.isEmpty {
                        Divider()
                        Text(link.recognizedText).foregroundStyle(accent)
                            .environment(\.layoutDirection, link.sourceLanguage == "he" ? .rightToLeft : .leftToRight)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(5)
            }
        }
    }

    private var languagePicker: some View {
        List {
            Picker("Parler en", selection: $selectedSource) {
                ForEach(SarahiaWatchLink.translationLanguages, id: \.self) { code in
                    Text(languageLabel(code).name).tag(code)
                }
            }
            Picker("Traduire en", selection: $selectedTarget) {
                ForEach(SarahiaWatchLink.translationLanguages, id: \.self) { code in
                    Text(languageLabel(code).name).tag(code)
                }
            }
            Button("Appliquer") {
                link.setTranslationLanguages(source: selectedSource, target: selectedTarget)
                showLanguagePicker = false
            }
            .disabled(!link.canChangeTranslationLanguages || selectedSource == selectedTarget)
        }
        .navigationTitle("Langues")
    }

}

struct WatchPianoExercise: Equatable {
    let title: String
    let pitches: [Int]
    static let sample = Self(title: "", pitches: [60, 62, 64])
}

private struct WatchPianoView: View {
    @EnvironmentObject private var link: SarahiaWatchLink
    @State private var lesson = WatchPianoLesson()
    var body: some View {
        ScrollView {
            VStack(spacing: 9) {
                Label("Piano Live", systemImage: "pianokeys")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(WatchHomeCard.piano.accent)
                    .accessibilityAddTraits(.isHeader)
                Text(lesson.finished ? "Partition terminée" : "Note actuelle").font(.caption2).foregroundStyle(.secondary)
                Text(lesson.finished ? "Bravo !" : WatchPianoLesson.name(lesson.target))
                    .font(.system(size: 31, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(6)
                    .background(WatchHomeCard.piano.panel, in: RoundedRectangle(cornerRadius: 13))
                let step = lesson.finished ? lesson.pitches.count : lesson.index + 1
                ProgressView(value: Double(step), total: Double(lesson.pitches.count))
                    .tint(WatchHomeCard.piano.accent)
                    .accessibilityLabel("Progression")
                    .accessibilityValue("\(step) sur \(lesson.pitches.count)")
                if lesson.isSample {
                    HStack(spacing: 3) {
                        ForEach(0..<3) { n in
                            Text(["Do", "Ré", "Mi"][n])
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .frame(height: 33)
                                .background(n == lesson.index ? WatchHomeCard.piano.accent : Color.white,
                                            in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                    Text(["Do : à gauche des 2 touches noires", "Ré : entre les 2 touches noires",
                          "Mi : à droite des 2 touches noires"][lesson.index])
                        .font(.system(size: 11))
                        .multilineTextAlignment(.center)
                } else {
                    Text(link.pianoExercise.title)
                        .font(.caption2)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    Text("\(step) / \(lesson.pitches.count)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let played = lesson.played {
                    Text(lesson.correct ? "Bien joué · " + WatchPianoLesson.name(played)
                         : "Entendu : " + WatchPianoLesson.name(played))
                    .font(.caption2)
                    .foregroundStyle(lesson.correct ? Color.green : Color.red)
                    .accessibilityIdentifier("lam.watch.piano.feedback")
                }
                Text(link.pianoStatus)
                    .font(.system(size: 10))
                    .foregroundStyle(link.pianoReady ? Color.secondary : Color.orange)
                Button(link.pianoRunning ? "Stop" : "Écouter le clavier") {
                    if link.pianoRunning { link.stopPiano() }
                    else { lesson = WatchPianoLesson(); link.beginPiano() }
                }
                .tint(link.pianoRunning ? Color.red : WatchHomeCard.piano.accent)
                if link.pianoRunning && !link.pianoReady {
                    Button("Reconnecter") { link.connectPiano() }.font(.caption2)
                }
            }
            .padding(.horizontal, 6)
        }
        .onAppear { lesson = WatchPianoLesson(); link.beginPiano() }
        .onDisappear { link.stopPiano() }
        .onReceive(link.$pianoExercise) { exercise in
            if lesson.pitches != exercise.pitches || lesson.isSample != exercise.title.isEmpty {
                lesson = WatchPianoLesson(pitches: exercise.pitches, isSample: exercise.title.isEmpty)
            }
        }
        .onReceive(link.pianoNotes) { notes in
            for note in notes { lesson.play(note) }
            if lesson.finished { link.stopPiano() }
        }
    }
}

private struct WatchPianoLesson {
    static let sample = [60, 62, 64]
    let pitches: [Int]
    let isSample: Bool
    private(set) var finished = false
    private(set) var index = 0
    private(set) var played: Int?
    private(set) var correct = false
    var target: Int { pitches[index] }

    init(pitches: [Int] = [60, 62, 64], isSample: Bool = true) {
        self.pitches = pitches.isEmpty ? Self.sample : pitches
        self.isSample = isSample
    }

    mutating func play(_ note: Int) {
        guard !finished, (0...127).contains(note) else { return }
        played = note
        correct = note == target
        guard correct else { return }
        if isSample { index = (index + 1) % pitches.count }
        else if index == pitches.count - 1 { finished = true }
        else { index += 1 }
    }

    static func name(_ note: Int) -> String {
        guard (0...127).contains(note) else { return "—" }
        let names = ["Do (C)", "Do♯", "Ré (D)", "Ré♯", "Mi (E)", "Fa", "Fa♯", "Sol", "Sol♯", "La", "La♯", "Si"]
        return names[note % 12] + " " + String(note / 12 - 1)
    }
}

private struct WatchAgentsView: View {
    var body: some View {
        List {
            agent("Sarah", role: "Conversation", symbol: "waveform", accent: WatchHomeCard.voice.accent)
            agent("Yohan", role: "Traduction", symbol: "character.bubble", accent: WatchHomeCard.translate.accent)
            agent("Tom", role: "Vision", symbol: "eye", accent: .cyan)
            agent("Raphaël", role: "Code", symbol: "chevron.left.forwardslash.chevron.right", accent: WatchHomeCard.piano.accent)
            Text("Connexion avec l’iPhone requise pour les agents.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .navigationTitle("Autres agents")
    }

    private func agent(_ name: String, role: String, symbol: String, accent: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.subheadline.weight(.semibold))
                Text(role).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// WatchConnectivity transporte les blocs PCM mono 16 kHz en temps réel.
/// La capture est indépendante de l'écran; le transport peut être suspendu par watchOS.
final class SarahiaWatchLink: NSObject, ObservableObject, WCSessionDelegate {
    let pianoNotes = PassthroughSubject<[Int], Never>()
    @Published private(set) var pianoReady = false
    @Published private(set) var pianoExercise = WatchPianoExercise.sample
    @Published private(set) var pianoRunning = false
    @Published private(set) var pianoStatus = "Clavier MIDI sur l’iPhone"
    private var pianoID: UUID?
    private var pianoRequest: UUID?
    private var pianoPacket = 0

    @Published private(set) var reachable = false
    @Published private(set) var isRecording = false
    @Published private(set) var isMicCapturing = false
    @Published private(set) var isPhoneReceiving = false

    var translationStatus: String {
        if isWaitingForStart { return "En attente de l’iPhone…" }
        guard isRecording else { return "Prêt à écouter" }
        guard isMicCapturing else { return "Micro en pause" }
        return isPhoneReceiving ? "Audio reçu par l’iPhone" : "Micro actif · en attente iPhone"
    }
    @Published private(set) var inputLevel = 0.0
    @Published private(set) var phoneVoiceEnabled = true
    @Published var message = "Prêt à écouter"
    @Published var recognizedText = ""
    @Published var frenchText = ""

    private var audioEngine = AVAudioEngine()
    private var audioConverter: AVAudioConverter?
    private let sendQueue = DispatchQueue(label: "sarahia.watch.audio", qos: .userInitiated)
    private var mode = "translate"
    var activeMode: String { mode }
    private var tapInstalled = false
    private var sessionStartedAt = Date.distantPast
    private let pendingAudio = DispatchSemaphore(value: 4)
    @Published private var pendingStartMode: String?
    var isWaitingForStart: Bool { pendingStartMode != nil }
    static let translationLanguages = ["he", "fr", "en"]
    @Published private var pendingLanguageChange: UUID?
    private var languageChangeFloor: TimeInterval = 0

    var canChangeTranslationLanguages: Bool {
        reachable && isRecording && isPhoneReceiving && mode == "translate" && pendingLanguageChange == nil
    }

    @Published private(set) var sourceLanguage = "he"
    @Published private(set) var targetLanguage = "fr"
    @Published private(set) var isStarting = false
    private var startEpoch = 0
    private var sceneIsActive = false
    private var lastExplicitStopAt: TimeInterval = 0
    private var sessionActivationInFlight = false
    private var queuedAudioStart: (mode: String, epoch: Int)?
    private var hasStartedCapture = false
    private var resumeProbeID: UUID?
    private var resumeProbeSentAt: TimeInterval = 0
    private var nextResumeProbeAt: TimeInterval = 0
    private var lastPhoneAckAt: TimeInterval = 0
    private var lastTranscriptAt: TimeInterval = 0
    private var retryStart: DispatchWorkItem?
    private var startDeadline = Date.distantPast
    private var queuedStartNotice = false
    private var relayNoticeRequested = false
    private var phoneHasAcceptedStart = false
    private var queuedStartTransfer: WCSessionUserInfoTransfer?
    private var audioInterrupted = false
    private var nextRecoveryAt: TimeInterval = 0
    // Access only from sendQueue.
    private var packetSessionID = UUID()
    private var captureID: UUID?
    private var lastInputAt: TimeInterval = 0
    private var phoneReceiverReady = false // sendQueue only
    private var lastLinkNudgeAt: TimeInterval = -.infinity // sendQueue only
    private var outstandingBatch: UUID?     // sendQueue only
    private var outstandingBatchSentAt: TimeInterval = 0 // sendQueue only
    private var lastLevelUpdate = ProcessInfo.processInfo.systemUptime

    // Poignet baissé / écran éteint : conserver la session autorisée. watchOS peut interrompre le micro.
    // - le son capté pendant une coupure de liaison est gardé (15 s max) puis envoyé dès le retour ;
    // - si watchOS coupe le micro (interruption, changement audio), il est relancé tout seul ;
    // - une surveillance toutes les 2 s relance le micro s'il s'est arrêté sans que l'utilisateur appuie sur Stop.
    private struct CapturedChunk {
        let data: Data
        let uptime: TimeInterval
    }
    private var backlog: [CapturedChunk] = []    // sendQueue only
    private let maxBufferedSeconds: TimeInterval = 15
    private let maxBacklogPackets = 380          // independent memory guard
    private let maxBatchChunks = 6
    private let linkReplyDeadline: TimeInterval = 7
    private var watchdog: Timer?
    private var audioObservers: [NSObjectProtocol] = []

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        s.delegate = self
        s.activate()
        reachable = s.isReachable
        observeAudioInterruptions()
    }

    func beginPiano() {
        guard pianoID == nil else { return }
        pianoRunning = true
        pianoPacket = 0
        pianoExercise = .sample
        pianoID = UUID()
        connectPiano()
    }

    func connectPiano() {
        guard let id = pianoID, pianoRequest == nil else { return }
        pianoReady = false
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            pianoStatus = "Ouvre LAM sur l’iPhone"
            return
        }
        pianoStatus = "Connexion à l’iPhone…"
        let request = UUID()
        pianoRequest = request
        session.sendMessage(["type": "piano.start", "pianoID": id.uuidString], replyHandler: { [weak self] reply in
            DispatchQueue.main.async {
                guard let self, self.pianoID == id, self.pianoRequest == request else { return }
                self.pianoRequest = nil
                guard reply["accepted"] as? Bool == true else {
                    self.pianoStatus = "Piano indisponible sur cet iPhone"
                    return
                }
                let targets = reply["targets"] as? [Int] ?? []
                let title = reply["scoreTitle"] as? String ?? ""
                self.pianoExercise = !title.isEmpty && title.count <= 72 && !targets.isEmpty &&
                    targets.count <= 256 && targets.allSatisfy({ (0...127).contains($0) })
                    ? WatchPianoExercise(title: title, pitches: targets) : .sample
                self.pianoPacket = reply["packet"] as? Int ?? 0
                self.showPianoSourceStatus(reply["sources"] as? Int ?? 0)
            }
        }, errorHandler: { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.pianoID == id, self.pianoRequest == request else { return }
                self.pianoRequest = nil
                self.pianoStatus = "Liaison iPhone interrompue"
            }
        })
    }

    func stopPiano() {
        guard let id = pianoID else { return }
        pianoID = nil
        pianoRequest = nil
        pianoReady = false
        pianoRunning = false
        pianoStatus = "Piano arrêté"
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let payload = ["type": "piano.stop", "pianoID": id.uuidString]
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: { _ in
                if session.activationState == .activated { session.transferUserInfo(payload) }
            })
        } else {
            session.transferUserInfo(payload)
        }
    }

    private func showPianoSourceStatus(_ count: Int) {
        pianoReady = count > 0
        pianoStatus = pianoReady ? "Joue la note sur ton clavier" : "Sur l’iPhone : Connexions → Clavier MIDI"
    }

    private func receivePiano(_ message: [String: Any]) {
        guard let id = pianoID, message["pianoID"] as? String == id.uuidString else { return }
        if message["type"] as? String == "piano.expired" {
            pianoReady = false
            pianoStatus = "Piano en pause · reconnecte le clavier"
        } else if message["type"] as? String == "piano.status" {
            showPianoSourceStatus(message["sources"] as? Int ?? 0)
        } else if pianoReady, let packet = message["packet"] as? Int, packet > pianoPacket,
                  let notes = message["notes"] as? [Int], !notes.isEmpty, notes.count <= 64,
                  notes.allSatisfy({ (0...127).contains($0) }) {
            pianoPacket = packet
            pianoNotes.send(notes)
        }
    }

    private func observeAudioInterruptions() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        audioObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            guard let self, self.isRecording, self.mode == "translate",
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            switch type {
            case .began:
                self.isMicCapturing = false
                self.inputLevel = 0
                let reason = (note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt)
                    .flatMap { AVAudioSession.InterruptionReason(rawValue: $0) }
                let wasSuspended = note.userInfo?[AVAudioSessionInterruptionWasSuspendedKey] as? Bool ?? false
                if reason == .appWasSuspended || wasSuspended {
                    // Cette notification est rétrospective : après une suspension,
                    // watchOS peut ne jamais envoyer un deuxième événement .ended.
                    self.audioInterrupted = false
                    self.nextRecoveryAt = 0
                    // A suspended notification can arrive after fresh PCM has resumed.
                    // Keep a healthy capture running; the watchdog still restarts a stalled one.
                    self.scheduleCaptureRecovery(after: 0.20)
                    self.checkTranslationLink()
                    return
                }
                self.audioInterrupted = true
                self.message = "Micro interrompu par watchOS…"
            case .ended:
                // Ignorer un .ended tardif d'une suspension déjà prise en charge.
                guard self.audioInterrupted else { return }
                let rawOptions = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let resumePromptly = AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume)
                guard resumePromptly else {
                    self.message = "Reprise non autorisée. Appuie sur Stop, puis LIVE."
                    return
                }
                self.audioInterrupted = false
                self.nextRecoveryAt = 0
                self.scheduleCaptureRecovery(after: 0.20, force: true)
            @unknown default:
                break
            }
        })
        audioObservers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] note in
            guard let self, let engine = note.object as? AVAudioEngine, engine === self.audioEngine else { return }
            self.scheduleCaptureRecovery(after: 0.30)
        })
        audioObservers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main) { [weak self] _ in
            guard let self else { return }
            let resume = self.isRecording && self.mode == "translate" && !self.audioInterrupted
            // Apple invalide les objets audio lors d'une réinitialisation des services.
            self.audioEngine = AVAudioEngine()
            self.tapInstalled = false
            self.isMicCapturing = false
            self.inputLevel = 0
            self.sendQueue.sync { self.audioConverter = nil; self.captureID = nil }
            if resume {
                self.nextRecoveryAt = 0
                self.scheduleCaptureRecovery(after: 0.50, force: true)
            }
        })
    }

    private func scheduleCaptureRecovery(after delay: TimeInterval, force: Bool = false) {
        let epoch = startEpoch
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.startEpoch == epoch else { return }
            self.recoverCaptureIfNeeded(force: force)
        }
    }

    /// Relance le micro de la traduction s'il s'est arrêté tout seul (jamais après un Stop volontaire).
    private func recoverCaptureIfNeeded(force: Bool = false) {
        guard isRecording, mode == "translate", !audioInterrupted,
              !sessionActivationInFlight, hasStartedCapture || sceneIsActive else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let lastInput = sendQueue.sync { lastInputAt }
        guard force || (now >= nextRecoveryAt && (!audioEngine.isRunning || now - lastInput > 4)) else { return }
        nextRecoveryAt = now + 3
        isMicCapturing = false
        if audioEngine.isRunning { audioEngine.stop() }
        startAudioCapture(mode: "translate")
    }

    private func startWatchdog() {
        watchdog?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.isRecording else { return }
            self.recoverCaptureIfNeeded()
            if self.mode == "translate" {
                let elapsed = ProcessInfo.processInfo.systemUptime - self.lastPhoneAckAt
                if elapsed > 4 { self.isPhoneReceiving = false }
                // The initial UI retry deadline governs permission/activation only.
                // A recording must not stop just because the phone is unavailable.
                self.checkTranslationLink()
            } else {
                self.sendQueue.async { self.flushBacklog() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    /// Screen transitions can delay a WatchConnectivity reply; drop only the stalled
    /// request, not the capture/session. Later replies cannot undo this recovery.
    private func checkTranslationLink() {
        guard isRecording, mode == "translate" else { return }
        let needsPhone = sendQueue.sync {
            flushBacklog()
            return !phoneReceiverReady
        }
        if needsPhone {
            isPhoneReceiving = false
            requestPhoneResumeIfNeeded()
        }
    }

    func start(mode: String, phoneRequestedAt: Double? = nil) {
        guard !isRecording, !isStarting, pendingStartMode == nil else { return }
        self.mode = mode
        // Previously a queued iPhone Start was assigned a new time on receipt,
        // which let it bypass a Stop issued after the original request.
        sessionStartedAt = phoneRequestedAt.map { Date(timeIntervalSince1970: $0) } ?? Date()
        recognizedText = ""
        frenchText = ""
        lastTranscriptAt = 0
        languageChangeFloor = 0
        pendingLanguageChange = nil
        guard WCSession.isSupported() else {
            message = "WatchConnectivity indisponible."
            return
        }
        pendingStartMode = mode
        queuedStartNotice = false
        relayNoticeRequested = false
        audioInterrupted = false
        nextRecoveryAt = 0
        hasStartedCapture = false
        resumeProbeID = nil
        nextResumeProbeAt = 0
        lastPhoneAckAt = 0
        isPhoneReceiving = false
        startEpoch &+= 1
        startDeadline = Date().addingTimeInterval(120)
        sendQueue.sync {
            packetSessionID = UUID()
            backlog.removeAll()
            outstandingBatch = nil
            phoneReceiverReady = mode != "translate"
            lastLinkNudgeAt = -.infinity
        }
        attemptPendingStart()
    }

    private func attemptPendingStart() {
        guard !isStarting, !isRecording, let mode = pendingStartMode else { return }
        retryStart?.cancel()
        retryStart = nil
        guard Date() < startDeadline else {
            stop()
            message = "Ouvre Local Agent LLM sur l’iPhone puis appuie sur LIVE."
            return
        }
        // Only a foreground session can begin the first capture; existing recording
        // does not depend on scene visibility.
        guard sceneIsActive else { scheduleStartRetry(); return }
        if mode == "translate", WCSession.default.activationState == .activated,
           !WCSession.default.isCompanionAppInstalled {
            stop(notifyPhone: false)
            message = "Installe d’abord Local Agent LLM sur l’iPhone jumelé."
            return
        }
        if mode != "translate", !WCSession.default.isReachable {
            message = "Connexion à l’iPhone…"
            scheduleStartRetry()
            return
        }

        // Do not wait for the iPhone's recognizer before starting the Watch mic.
        // On watchOS the first recording has to begin while this app is active.
        isStarting = true
        requestCapturePermission(mode: mode, epoch: startEpoch)
        if mode == "translate" { requestPhoneResumeIfNeeded() }
    }

    private var translationStartPayload: [String: Any] {
        ["type": "watch.start", "mode": "translate", "voice": phoneVoiceEnabled,
         "sessionStartedAt": sessionStartedAt.timeIntervalSince1970,
         "requestedAt": Date().timeIntervalSince1970]
    }

    private func requestOpenNotice(payload: [String: Any], allowRelay: Bool = false) {
        guard mode == "translate", (pendingStartMode != nil || isRecording),
              WCSession.default.activationState == .activated else { return }
        // Native delivery is independent of the optional external relay.
        if !queuedStartNotice {
            queuedStartNotice = true
            queuedStartTransfer = WCSession.default.transferUserInfo(payload)
        }
        guard allowRelay, !relayNoticeRequested else { return }
        relayNoticeRequested = true
        let epoch = startEpoch
        SarahWatchPushRelay.requestStart { [weak self] accepted in
            DispatchQueue.main.async {
                guard let self, self.startEpoch == epoch,
                      self.pendingStartMode != nil || self.isRecording,
                      !self.isPhoneReceiving, accepted,
                      !self.sendQueue.sync(execute: { self.phoneReceiverReady }) else { return }
                self.message = "Notification demandée. Vérifie ton iPhone."
            }
        }
    }

    private func scheduleStartRetry() {
        retryStart?.cancel()
        let epoch = startEpoch
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.startEpoch == epoch else { return }
            self.attemptPendingStart()
        }
        retryStart = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: task)
    }

    private func requestCapturePermission(mode: String, epoch: Int) {
        let audioSession = AVAudioSession.sharedInstance()
        let permissionResponse: (Bool) -> Void = { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self, self.startEpoch == epoch, self.pendingStartMode != nil else { return }
                guard granted else {
                    self.stop()
                    self.message = "Autorise le microphone dans Réglages pour Sarahia sur la montre."
                    return
                }
                guard self.sceneIsActive else {
                    self.isStarting = false
                    self.scheduleStartRetry()
                    return
                }
                self.startAudioCapture(mode: mode)
            }
        }
        switch audioSession.recordPermission {
        case .granted:
            permissionResponse(true)
        case .denied:
            permissionResponse(false)
        case .undetermined:
            audioSession.requestRecordPermission(permissionResponse)
        @unknown default:
            permissionResponse(false)
        }
    }

    private func startAudioCapture(mode: String) {
        let epoch = startEpoch
        guard hasStartedCapture || sceneIsActive else {
            isStarting = false
            if pendingStartMode != nil { scheduleStartRetry() }
            return
        }
        guard !sessionActivationInFlight else {
            queuedAudioStart = (mode, epoch)
            return
        }
        let session = AVAudioSession.sharedInstance()
        do {
            // Record from the Watch's own input without requiring a playback route.
            try session.setCategory(mode == "translate" ? .record : .playAndRecord,
                                    mode: .default, policy: .default, options: [])
        } catch {
            captureStartFailed(mode: mode, error: error)
            return
        }
        sessionActivationInFlight = true
        // The asynchronous activation API supports the watchOS recording
        // category/route; synchronous setActive is not used to activate here.
        session.activate(options: []) { [weak self] activated, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.sessionActivationInFlight = false
                let deferred = self.queuedAudioStart
                self.queuedAudioStart = nil
                guard self.startEpoch == epoch else {
                    if let deferred, deferred.epoch == self.startEpoch {
                        self.startAudioCapture(mode: deferred.mode)
                    } else if activated {
                        try? session.setActive(false)
                    }
                    return
                }
                // Activation was requested in the foreground for a new session.
                // Lowering the wrist during the callback must not cancel an
                // activation watchOS has already granted. The epoch above
                // still cancels any in-flight activation when Stop is pressed.
                guard !self.audioInterrupted else { return }
                guard activated else {
                    let failure = error ?? NSError(domain: "SarahiaWatch", code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Activation du micro indisponible"])
                    self.captureStartFailed(mode: mode, error: failure)
                    return
                }
                self.installAndStartAudioEngine(mode: mode)
            }
        }
    }

    private func installAndStartAudioEngine(mode: String) {
        do {
            let input = audioEngine.inputNode
            let inputFormat = input.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
                  let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                                  sampleRate: 16_000, channels: 1,
                                                  interleaved: false),
                  let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
                throw NSError(domain: "SarahiaWatch", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Format du micro indisponible"])
            }
            let captureID = UUID()
            sendQueue.sync {
                self.captureID = captureID
                audioConverter = converter
                lastInputAt = ProcessInfo.processInfo.systemUptime
            }
            if tapInstalled { input.removeTap(onBus: 0); tapInstalled = false }
            input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
                // The engine owns the tap buffer; copy before leaving its callback.
                guard let self, buffer.frameLength > 0,
                      self.pendingAudio.wait(timeout: .now()) == .success else { return }
                guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format,
                                                  frameCapacity: buffer.frameLength) else {
                    self.pendingAudio.signal()
                    return
                }
                copy.frameLength = buffer.frameLength
                let source = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
                let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
                for i in 0..<min(source.count, destination.count) {
                    if let src = source[i].mData, let dst = destination[i].mData {
                        memcpy(dst, src, Int(min(source[i].mDataByteSize, destination[i].mDataByteSize)))
                    }
                }
                self.sendQueue.async {
                    defer { self.pendingAudio.signal() }
                    guard self.captureID == captureID else { return }
                    self.transmit(copy, to: outputFormat)
                }
            }
            tapInstalled = true
            audioEngine.prepare()
            try audioEngine.start()
            pendingStartMode = nil
            isStarting = false
            isRecording = true
            hasStartedCapture = true
            isMicCapturing = false
            message = "Micro Apple Watch en préparation…"
            if mode == "translate" {
                startWatchdog()
                requestPhoneResumeIfNeeded()
            }
             if mode != "translate", WCSession.default.activationState == .activated, WCSession.default.isReachable {
                WCSession.default.sendMessage(["type": "watch.start", "mode": mode, "voice": phoneVoiceEnabled],
                    replyHandler: nil, errorHandler: { [weak self] error in
                        DispatchQueue.main.async { self?.message = error.localizedDescription }
                    })
            }
        } catch {
            captureStartFailed(mode: mode, error: error)
        }
    }

    private func captureStartFailed(mode: String, error: Error) {
        pendingStartMode = nil
        isStarting = false
        isRecording = mode == "translate"
        isMicCapturing = false
        inputLevel = 0
        if audioEngine.isRunning { audioEngine.stop() }
        if tapInstalled { audioEngine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        sendQueue.sync { audioConverter = nil; captureID = nil }
        if isRecording {
            nextRecoveryAt = ProcessInfo.processInfo.systemUptime + 3
            if watchdog == nil { startWatchdog() }
            message = "Micro momentanément interrompu, reprise en cours…"
        } else {
            try? AVAudioSession.sharedInstance().setActive(false)
            message = "Micro : \(error.localizedDescription)"
        }
    }

    private func transmit(_ source: AVAudioPCMBuffer, to format: AVAudioFormat) {
        guard let converter = audioConverter, converter.inputFormat.isEqual(source.format) else { return }
        let ratio = format.sampleRate / source.format.sampleRate
        let capacity = AVAudioFrameCount(ceil(Double(source.frameLength) * ratio) + 64)
        guard let dest = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var used = false
        var convertError: NSError?
        let result = converter.convert(to: dest, error: &convertError) { _, inputStatus in
            if used { inputStatus.pointee = .noDataNow; return nil }
            used = true
            inputStatus.pointee = .haveData
            return source
        }
        guard convertError == nil, result != .error, dest.frameLength > 0,
              let samples = dest.int16ChannelData?[0] else { return }
        let sampleCount = Int(dest.frameLength)
        lastInputAt = ProcessInfo.processInfo.systemUptime
        let currentCaptureID = captureID
        var sum: Double = 0
        for index in 0..<sampleCount {
            let sample = Double(samples[index]) / 32_768.0
            sum += sample * sample
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastLevelUpdate >= 0.15 {
            lastLevelUpdate = now
            let level = min(1, sqrt(sum / Double(sampleCount)) * 10)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRecording, !self.audioInterrupted,
                      self.sendQueue.sync(execute: { currentCaptureID != nil && self.captureID == currentCaptureID }) else { return }
                if !self.isMicCapturing {
                    self.isMicCapturing = true
                    self.message = self.isPhoneReceiving ? "Micro Apple Watch actif" : "L’iPhone n’a pas encore confirmé la réception."
                }
                self.inputLevel = self.inputLevel * 0.25 + level * 0.75
            }
        }
        var packet = Data([0x53, 0x41, 0x52, 0x31]) // "SAR1"
        packet.append(Data(bytes: samples, count: sampleCount * MemoryLayout<Int16>.size))
        enqueue(packet)
    }

    /// Un seul lot en vol pour conserver l'ordre quand la liaison revient.
    /// Les données restent en RAM et expirent, sans fichier ni transfert externe.
    private func enqueue(_ packet: Data) {
        guard packet.count <= 65_536 else { return }
        backlog.append(CapturedChunk(data: packet, uptime: ProcessInfo.processInfo.systemUptime))
        pruneBacklog()
        flushBacklog()
        // Captured audio can continue while watchOS delays the UI timer.
        // On this path only recover the link; never restart the mic or discard buffers.
        nudgePhoneLinkFromCapture()
    }

    // sendQueue only. Revalidate the packet and capture epochs on the main queue.
    private func nudgePhoneLinkFromCapture() {
        let session = WCSession.default
        guard let capture = captureID, session.activationState == .activated,
              !phoneReceiverReady || !session.isReachable else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLinkNudgeAt >= 3 else { return }
        lastLinkNudgeAt = now
        let packetSession = packetSessionID
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRecording, self.mode == "translate", !self.audioInterrupted,
                  self.sendQueue.sync(execute: { self.packetSessionID == packetSession && self.captureID == capture }) else { return }
            self.requestPhoneResumeIfNeeded()
        }
    }

    private func pruneBacklog() {
        let cutoff = ProcessInfo.processInfo.systemUptime - maxBufferedSeconds
        while let chunk = backlog.first, chunk.uptime < cutoff { backlog.removeFirst() }
        if backlog.count > maxBacklogPackets {
            backlog.removeFirst(backlog.count - maxBacklogPackets)
        }
    }

    // sendQueue only. Reuse SAR1; concatenate PCM bodies under the receiver limit.
    private func flushBacklog() {
        pruneBacklog()
        let now = ProcessInfo.processInfo.systemUptime
        if outstandingBatch != nil && now - outstandingBatchSentAt >= linkReplyDeadline {
            // Receipt is unknown: don't replay the old batch and possibly translate it twice.
            // Newer, unsent audio stays in the existing bounded in-memory backlog.
            outstandingBatch = nil
            phoneReceiverReady = false
            reportPhoneAudio(accepted: false, packetSession: packetSessionID)
        }
        guard phoneReceiverReady, outstandingBatch == nil, !backlog.isEmpty,
              WCSession.default.activationState == .activated, WCSession.default.isReachable else { return }
        var packet = Data([0x53, 0x41, 0x52, 0x31])
        var sent: [CapturedChunk] = []
        while let chunk = backlog.first, sent.count < maxBatchChunks,
              packet.count + chunk.data.count - 4 <= 65_536 {
            sent.append(backlog.removeFirst())
            packet.append(contentsOf: chunk.data.dropFirst(4))
        }
        guard !sent.isEmpty else { return }
        let chunks = sent
        let batchID = UUID()
        let packetSession = packetSessionID
        outstandingBatch = batchID
        outstandingBatchSentAt = ProcessInfo.processInfo.systemUptime

        WCSession.default.sendMessageData(packet, replyHandler: { [weak self] reply in
            self?.finishAudioBatch(batchID, packetSession: packetSession, chunks: chunks, reply: reply)
        }, errorHandler: { [weak self] _ in
            self?.finishAudioBatch(batchID, packetSession: packetSession, chunks: chunks, reply: nil)
        })
    }

    private func finishAudioBatch(_ batchID: UUID, packetSession: UUID,
                                  chunks: [CapturedChunk], reply: Data?) {
        let status = reply?.first
        sendQueue.async {
            guard self.packetSessionID == packetSession, self.outstandingBatch == batchID else { return }
            self.outstandingBatch = nil
            if status == 1 {
                let transcript: [String: String]?
                if let reply, reply.count > 1, reply.count <= 8_193 {
                    transcript = (try? JSONSerialization.jsonObject(with: Data(reply.dropFirst()))) as? [String: String]
                } else {
                    transcript = nil
                }
                self.reportPhoneAudio(accepted: true, packetSession: packetSession, transcript: transcript)
                self.flushBacklog()
            } else {
                // Explicit transient/no-receiver or uncertain delivery: keep one
                // short local retry window. Flush again only after phone readiness.
                self.backlog.insert(contentsOf: chunks, at: 0)
                self.pruneBacklog()
                self.phoneReceiverReady = false
                self.reportPhoneAudio(accepted: false, packetSession: packetSession)
            }
        }
    }

    private func reportPhoneAudio(accepted: Bool, packetSession: UUID,
                                  transcript: [String: String]? = nil) {
        DispatchQueue.main.async {
            guard self.isRecording, self.mode == "translate",
                  self.sendQueue.sync(execute: { self.packetSessionID == packetSession }) else { return }
            if accepted {
                if let transcript { self.applyPhoneTranscript(transcript) }
                self.lastPhoneAckAt = ProcessInfo.processInfo.systemUptime
                if !self.isPhoneReceiving {
                    self.isPhoneReceiving = true
                    if self.isMicCapturing && !self.audioInterrupted { self.message = "Micro Apple Watch actif" }
                }
            } else {
                self.isPhoneReceiving = false
                if !self.audioInterrupted {
                    self.message = "Audio conservé brièvement. Reconnexion à l’iPhone…"
                }
                self.requestPhoneResumeIfNeeded()
            }
        }
    }

    private func requestPhoneResumeIfNeeded() {
        guard mode == "translate", (pendingStartMode != nil || isRecording),
              WCSession.default.activationState == .activated else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if resumeProbeID != nil {
            guard now - resumeProbeSentAt >= linkReplyDeadline else { return }
            resumeProbeID = nil
        }
        guard WCSession.default.isCompanionAppInstalled else {
            stop(notifyPhone: false)
            message = "Installe d’abord Local Agent LLM sur l’iPhone jumelé."
            return
        }
        guard now >= nextResumeProbeAt else { return }
        nextResumeProbeAt = now + 3
        let epoch = startEpoch
        let isResume = phoneHasAcceptedStart || Date() >= startDeadline
        let payload: [String: Any] = isResume ? [
            "type": "watch.resume", "mode": "translate",
            "sessionStartedAt": sessionStartedAt.timeIntervalSince1970,
            "requestedAt": Date().timeIntervalSince1970,
            "sourceLanguage": sourceLanguage, "targetLanguage": targetLanguage,
            "voice": phoneVoiceEnabled
        ] : translationStartPayload
        guard WCSession.default.isReachable else {
            requestOpenNotice(payload: payload, allowRelay: true)
            return
        }
        let probeID = UUID()
        resumeProbeID = probeID
        resumeProbeSentAt = now
        WCSession.default.sendMessage(payload, replyHandler: { [weak self] reply in
            DispatchQueue.main.async {
                guard let self, self.startEpoch == epoch, self.resumeProbeID == probeID,
                      self.pendingStartMode != nil || self.isRecording else { return }
                self.resumeProbeID = nil
                if reply["terminal"] as? Bool == true {
                    self.stop(notifyPhone: false)
                    self.message = reply["text"] as? String ?? "La session iPhone est arrêtée."
                    return
                }
                if self.languageChangeFloor == 0 || (reply["languageSnapshotAt"] as? Double ?? 0) > max(self.languageChangeFloor, self.lastTranscriptAt) {
                    self.updateLanguages(from: reply)
                }
                if reply["ready"] as? Bool == true || reply["ready"] == nil {
                    self.phoneHasAcceptedStart = true
                    self.queuedStartTransfer?.cancel()
                    self.queuedStartTransfer = nil
                    self.queuedStartNotice = false
                    self.relayNoticeRequested = false
                    // Older companions return a generic reply, not a readiness
                    // field. Try SAR1 but only show live once an ACK arrives.
                    self.sendQueue.async {
                        self.phoneReceiverReady = true
                        self.flushBacklog()
                    }
                } else if !self.audioInterrupted {
                    self.message = reply["text"] as? String ?? "Ouvre LAM sur l’iPhone pour reprendre."
                    if reply["needsForeground"] as? Bool == true,
                       reply["localNoticeRequested"] as? Bool != true {
                        self.requestOpenNotice(payload: payload, allowRelay: true)
                    }
                }
            }
        }, errorHandler: { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.startEpoch == epoch, self.resumeProbeID == probeID,
                      self.pendingStartMode != nil || self.isRecording else { return }
                self.resumeProbeID = nil
                self.requestOpenNotice(payload: payload, allowRelay: true)
                if !self.audioInterrupted { self.message = "Ouvre LAM sur l’iPhone pour reprendre." }
            }
        })
    }

    func stop(notifyPhone: Bool = true) {
        startEpoch &+= 1
        lastExplicitStopAt = Date().timeIntervalSince1970
        queuedAudioStart = nil
        resumeProbeID = nil
        phoneHasAcceptedStart = false
        lastPhoneAckAt = 0
        isPhoneReceiving = false
        hasStartedCapture = false
        retryStart?.cancel()
        retryStart = nil
        pendingStartMode = nil
        queuedStartTransfer?.cancel()
        queuedStartTransfer = nil
        isStarting = false
        watchdog?.invalidate()
        watchdog = nil
        audioInterrupted = false
        nextRecoveryAt = 0
        if audioEngine.isRunning { audioEngine.stop() }
        if tapInstalled { audioEngine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        sendQueue.sync {
            audioConverter = nil
            captureID = nil
            backlog.removeAll()
            packetSessionID = UUID()
            outstandingBatch = nil
            phoneReceiverReady = false
        }
        isRecording = false
        isMicCapturing = false
        inputLevel = 0
        if !sessionActivationInFlight { try? AVAudioSession.sharedInstance().setActive(false) }
        if notifyPhone, WCSession.isSupported(), WCSession.default.activationState == .activated {
            let session = WCSession.default
            let stopMessage: [String: Any] = ["type": "watch.stop", "mode": mode,
                "sessionStartedAt": sessionStartedAt.timeIntervalSince1970, "stoppedAt": lastExplicitStopAt]
            if mode == "translate" {
                // isReachable is a snapshot. Queue the same dated Stop even when
                // the interactive link is up, so wrist-down/link changes cannot
                // leave the phone translating after a best-effort send.
                session.transferUserInfo(stopMessage)
                if session.isReachable {
                    session.sendMessage(stopMessage, replyHandler: nil, errorHandler: nil)
                }
            } else if session.isReachable {
                session.sendMessage(stopMessage, replyHandler: nil, errorHandler: { _ in
                    session.transferUserInfo(stopMessage)
                })
            } else {
                session.transferUserInfo(stopMessage)
            }
        }
        message = "Micro arrêté"
    }

    func setTranslationLanguages(source: String, target: String) {
        guard canChangeTranslationLanguages, source != target,
              Self.translationLanguages.contains(source), Self.translationLanguages.contains(target),
              WCSession.isSupported(), WCSession.default.isReachable else { return }
        guard source != sourceLanguage || target != targetLanguage else { return }
        let id = UUID()
        let epoch = startEpoch
        let sessionAt = sessionStartedAt.timeIntervalSince1970
        pendingLanguageChange = id
        let request: [String: Any] = [
            "type": "watch.languages", "id": id.uuidString,
            "source": source, "target": target,
            "previousSource": sourceLanguage, "previousTarget": targetLanguage,
            "requestedAt": Date().timeIntervalSince1970, "sessionStartedAt": sessionAt
        ]
        WCSession.default.sendMessage(request, replyHandler: { [weak self] reply in
            DispatchQueue.main.async {
                guard let self, self.pendingLanguageChange == id, self.startEpoch == epoch else { return }
                self.pendingLanguageChange = nil
                guard self.isRecording, self.mode == "translate" else { return }
                guard reply["id"] as? String == id.uuidString,
                      reply["sessionStartedAt"] as? Double == sessionAt,
                      reply["accepted"] as? Bool == true,
                      let changedAt = reply["changedAt"] as? Double, changedAt.isFinite else {
                    self.message = "Langues inchangées. Réessaie."
                    return
                }
                self.languageChangeFloor = max(self.languageChangeFloor, changedAt)
                if self.lastTranscriptAt <= changedAt {
                    self.updateLanguages(from: reply)
                    self.recognizedText = ""
                    self.frenchText = ""
                }
            }
        }, errorHandler: { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.pendingLanguageChange == id, self.startEpoch == epoch else { return }
                self.pendingLanguageChange = nil
                if self.isRecording { self.message = "Changement non confirmé par l’iPhone." }
            }
        })
    }

    func togglePhoneVoice() {
        guard reachable else { return }
        let enabled = !phoneVoiceEnabled
        WCSession.default.sendMessage(["type": "watch.voice", "enabled": enabled], replyHandler: { [weak self] reply in
            DispatchQueue.main.async {
                if let confirmed = reply["enabled"] as? Bool { self?.phoneVoiceEnabled = confirmed }
            }
        }, errorHandler: { [weak self] error in
            DispatchQueue.main.async { self?.message = error.localizedDescription }
        })
    }

    func sceneChanged(_ phase: ScenePhase) {
        let wasActive = sceneIsActive
        sceneIsActive = phase == .active
        if wasActive, !sceneIsActive, isRecording, mode == "translate" {
            // On wrist-down the scene can become inactive before entering background.
            // Nudge the paired transport while we still have execution time. Do not
            // stop or restart a running mic during this transition.
            checkTranslationLink()
        }
        guard phase == .active else { return }
        if pendingStartMode != nil { attemptPendingStart() }
        guard isRecording else { return }
        if mode == "translate" {
            nextRecoveryAt = 0
            recoverCaptureIfNeeded()
            checkTranslationLink()
        } else if !audioEngine.isRunning {
            stop()
            message = "Micro interrompu. Appuie pour reprendre."
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String : Any]) {
        SarahWatchPushRelay.store(applicationContext)
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                 error: Error?) {
        DispatchQueue.main.async {
            self.reachable = state == .activated && session.isReachable
            if self.reachable { self.connectPiano() }
            SarahWatchPushRelay.store(session.receivedApplicationContext)
            if let error = error { self.message = "WatchConnectivity : \(error.localizedDescription)" }
            self.attemptPendingStart()
            self.requestPhoneResumeIfNeeded()
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.reachable = session.isReachable
            if self.reachable { self.connectPiano() }
            else if self.pianoRunning {
                self.pianoRequest = nil
                self.pianoReady = false
                self.pianoStatus = "Liaison iPhone interrompue"
            }
            if !self.isRecording {
                self.attemptPendingStart()
                self.requestPhoneResumeIfNeeded()
                return
            }
            guard self.isRecording else { return }
            if !session.isReachable {
                guard self.mode == "translate" else {
                    self.stop()
                    self.message = "Liaison iPhone interrompue"
                    return
                }
                // Keep the microphone session active; only live transport may be paused.
                self.isPhoneReceiving = false
                self.sendQueue.async { self.phoneReceiverReady = false }
                if !self.audioInterrupted { self.message = "iPhone indisponible · le micro peut continuer." }
            } else if self.mode == "translate" {
                // Reachability alone is not proof of a running receiver.
                self.nextResumeProbeAt = 0
                self.checkTranslationLink()
            }
        }
    }

    private func applyPhoneStop(_ message: [String: Any]) {
        if let stoppedAt = message["stoppedAt"] as? Double,
           stoppedAt < sessionStartedAt.timeIntervalSince1970 { return }
        stop(notifyPhone: false)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard userInfo["type"] as? String == "iphone.stop" else { return }
        DispatchQueue.main.async { self.applyPhoneStop(userInfo) }
    }

    private func updateLanguages(from payload: [String: Any]) {
        let supported = Self.translationLanguages
        if let source = payload["sourceLanguage"] as? String, supported.contains(source) {
            sourceLanguage = source
        }
        if let target = payload["targetLanguage"] as? String, supported.contains(target) {
            targetLanguage = target
        }
    }

    private func applyPhoneTranscript(_ payload: [String: Any]) {
        guard isRecording, mode == "translate" else { return }
        if let timestamp = payload["updatedAt"] as? String, let updatedAt = Double(timestamp) {
            guard updatedAt.isFinite, updatedAt > max(lastTranscriptAt, languageChangeFloor) else { return }
            lastTranscriptAt = updatedAt
        } else if languageChangeFloor > 0 {
            return
        }
        updateLanguages(from: payload)
        recognizedText = payload["he"] as? String ?? ""
        frenchText = payload["fr"] as? String ?? ""
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        DispatchQueue.main.async {
            switch message["type"] as? String {
            case "piano.status", "piano.notes", "piano.expired":
                self.receivePiano(message)
            case "iphone.start":
                if self.isRecording {
                    self.nextResumeProbeAt = 0
                    self.requestPhoneResumeIfNeeded()
                    return
                }
                if let sent = message["requestedAt"] as? Double {
                    guard sent > self.lastExplicitStopAt,
                          abs(Date().timeIntervalSince1970 - sent) < 120 else { return }
                } else {
                    // Compatibility with older companions: never start from their
                    // untimestamped command after Stop, or while the screen is off.
                    guard self.sceneIsActive, self.lastExplicitStopAt == 0 else { return }
                }
                self.start(mode: "translate", phoneRequestedAt: message["requestedAt"] as? Double)
            case "iphone.stop":
                self.applyPhoneStop(message)
            case "phone.transcript":
                self.applyPhoneTranscript(message)
            case "phone.status":
                self.message = message["text"] as? String ?? ""
            default: break
            }
        }
    }
}


// Private pairing information received from the companion over WatchConnectivity.
private enum SarahWatchPushRelay {
    private static let service = "com.sarahia.watchPersonalRelay"
    static func store(_ context: [String: Any]) {
        guard let url = context["sarahPushRelayURL"] as? String, let secret = context["sarahPushRelaySecret"] as? String,
              URL(string: url)?.scheme == "https", secret.utf8.count >= 32 else { return }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "enrollment"]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(secret.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if SecItemAdd(item as CFDictionary, nil) == errSecSuccess {
            UserDefaults.standard.set(url, forKey: "sarahWatchPushRelayURL")
        }
    }
    static func requestStart(completion: @escaping (Bool) -> Void) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "enrollment",
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let key = String(data: data, encoding: .utf8),
              let base = UserDefaults.standard.string(forKey: "sarahWatchPushRelayURL"),
              let url = URL(string: base + "/v1/watch-start"), url.scheme == "https" else {
            completion(false); return
        }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: request) { data, response, error in
            guard error == nil, let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let data, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                completion(false); return
            }
            completion(json["accepted"] as? Bool == true)
        }.resume()
    }
}
