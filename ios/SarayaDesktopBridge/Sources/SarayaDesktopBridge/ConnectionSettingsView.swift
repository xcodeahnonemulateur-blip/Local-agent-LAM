import SwiftUI
import UIKit

/// Present inside Settings > Connexion Desktop in the host iOS app.
public struct SarayaConnectionSettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var model: SarayaConnectionModel
    @State private var scanner: Bool
    @State private var pastedInvitation = ""

    public init(model: SarayaConnectionModel, openScannerOnArrival: Bool = false) {
        self.model = model
        self._scanner = State(initialValue: openScannerOnArrival)
    }

    public var body: some View {
        List {
            if model.pendingRequest != nil {
                Section("Demande de synchronisation") {
                    Text("Saraya Desktop souhaite synchroniser vos données")
                    Button("Synchroniser") { Task { await model.respondToSync(accepted: true) } }.disabled(model.busy)
                    Button("Refuser", role: .cancel) { Task { await model.respondToSync(accepted: false) } }.disabled(model.busy)
                }
            }
            Section {
                Label(model.status, systemImage: model.online ? "desktopcomputer" : "wifi.slash")
                    .accessibilityAddTraits(.updatesFrequently)
                if model.busy {
                    if model.progress > 0 {
                        ProgressView(value: model.progress).accessibilityLabel("Progression de synchronisation")
                    } else { ProgressView("Vérification de l’ordinateur…") }
                }
                if let error = model.error { Text(error).foregroundStyle(.red).accessibilityLabel("Erreur : \(error)") }
            } header: { Text("Connexion locale chiffrée") }

            Section {
                Button { scanner = true } label: { Label("Scanner le code Orbit", systemImage: "viewfinder") }
                    .disabled(model.busy)
                Text("Sur votre PC, ouvrez la connexion téléphone. Cadrez les six anneaux et le A au centre. Les deux appareils doivent être sur le même réseau Wi-Fi. Le code à six anneaux jumelle directement le PC vérifié.")
                    .font(.footnote).foregroundStyle(.secondary)
                DisclosureGroup("Invitation de secours") {
                    TextEditor(text: $pastedInvitation).frame(minHeight: 100)
                        .font(.system(.caption, design: .monospaced)).autocorrectionDisabled()
                        .accessibilityLabel("Contenu de l’invitation de secours Saraya")
                    Button("Vérifier l’invitation") { model.scan(pastedInvitation); pastedInvitation = "" }
                        .disabled(pastedInvitation.isEmpty || model.busy)
                }
            }
            if let invitation = model.invitation {
                Section {
                    Label(invitation.name, systemImage: "desktopcomputer")
                    Text("Associer cet iPhone à cet ordinateur ? Vérifiez que le code scanné est bien affiché sur votre PC.")
                    Text("Empreinte : \(invitation.certificateSha256)")
                        .font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                    Button("Confirmer le jumelage") { Task { await model.confirmPairing() } }
                        .disabled(model.busy)
                    Button("Annuler", role: .cancel) { model.cancelPairing() }.disabled(model.busy)
                } header: { Text("Confirmation de jumelage") }
            }
            Section {
                ForEach(model.desktops) { desktop in
                    VStack(alignment: .leading, spacing: 8) {
                        Label(desktop.name, systemImage: "checkmark.shield")
                        Button("Oublier cet ordinateur", role: .destructive) { model.forgetDesktop(desktop.id) }
                            .disabled(model.busy)
                    }
                }
                if model.desktops.isEmpty { Text("Aucun ordinateur approuvé").foregroundStyle(.secondary) }
                Button("Rechercher les ordinateurs connus") { Task { await model.refresh() } }.disabled(model.busy)
            } header: { Text("Ordinateurs approuvés") }
              footer: { Text("La découverte est automatique lorsque l’app reste ouverte. Aucune conversation n’est transférée sans votre confirmation. Pour révoquer entièrement une association, supprimez aussi l’iPhone dans Saraya Desktop.") }
        }
        .navigationTitle("Connexion Desktop")
        .task { model.start() }
        .onChange(of: scenePhase) { phase in
            if phase == .background { model.stop() }
            else if phase == .active { model.start() }
        }
        .sheet(isPresented: $scanner) {
            if #available(iOS 16, *) {
                NavigationStack { scannerContent }
            } else {
                NavigationView { scannerContent }
                    .navigationViewStyle(.stack)
            }
        }
    }

    private var scannerContent: some View {
        QRScanner { result in
            scanner = false
            switch result {
            case .success(.apple(let seed)): Task { await model.pairFromSixRingScan(seed) }
            case .success(.orbital(let payload)):
                Task { await model.scanOrbital(host: payload.host, port: payload.port,
                    certificatePrefix: payload.certificatePrefix, secret: payload.secret) }
            case .success(.legacyQR(let text)): model.scan(text)
            case .failure(let error): model.error = error.localizedDescription
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .overlay(alignment: .bottom) {
            Text("Cadrez le code circulaire entier")
                .font(.headline).foregroundStyle(.white)
                .padding(.bottom, 24).allowsHitTesting(false)
        }
        .navigationTitle("LAM • Orbit")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { scanner = false } } }
    }
}

private struct OrbitalScannerGuide: View {
    var body: some View {
        GeometryReader { proxy in
            let diameter = max(0, min(proxy.size.width - 80, proxy.size.height * 0.58))
            ZStack {
                OrbitalScannerMask(diameter: diameter).fill(.black.opacity(0.62), style: FillStyle(eoFill: true))
                Circle().stroke(.white.opacity(0.8), lineWidth: 1.5)
                    .frame(width: diameter, height: diameter)
                    .overlay { Circle().stroke(Color(red: 0.53, green: 0.71, blue: 1).opacity(0.55), lineWidth: 6).padding(-5) }
                    .overlay {
                        // The four locators sit outside the data rings. Show them
                        // inside the target so framing only the rings is avoided.
                        ForEach(0..<4) { index in
                            let angle = Double(index) * .pi / 2
                            Circle().stroke(.white.opacity(0.85), lineWidth: 2)
                                .frame(width: 12, height: 12)
                                .offset(x: CGFloat(cos(angle)) * max(0, diameter / 2 - 14),
                                        y: CGFloat(sin(angle)) * max(0, diameter / 2 - 14))
                        }
                    }
                VStack(spacing: 7) {
                    Text("Cadrez le rond entier").font(.headline)
                    Text("Reculez jusqu’à voir le code entier dans le cercle.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                }
                .foregroundStyle(.white).multilineTextAlignment(.center)
                .frame(width: max(0, proxy.size.width - 32))
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2 + diameter / 2 + 52)
                Text("SARAYA").font(.caption.weight(.semibold)).tracking(4)
                    .foregroundStyle(.white.opacity(0.8))
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2 - diameter / 2 - 34)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Cadrez les six anneaux et le A au centre")
        }
    }
}

private struct OrbitalScannerMask: Shape {
    let diameter: CGFloat
    func path(in rect: CGRect) -> Path {
        var path = Path(); path.addRect(rect)
        path.addEllipse(in: CGRect(x: rect.midX - diameter / 2, y: rect.midY - diameter / 2,
                                   width: diameter, height: diameter))
        return path
    }
}

/// Mount once around the app's root content so requests are visible even outside Settings.
public struct SarayaSyncHost<Content: View>: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var model: SarayaConnectionModel
    private let content: Content
    public init(model: SarayaConnectionModel, @ViewBuilder content: () -> Content) {
        self.model = model; self.content = content()
    }
    public var body: some View {
        content
            .disabled(model.busy)
            .task { model.start() }
            .onChange(of: scenePhase) { phase in
                if phase == .active { model.start() } else if phase == .background { model.stop() }
            }
            .background(SyncConsentPresenter(model: model).frame(width: 0, height: 0).accessibilityHidden(true))
            .overlay(alignment: .top) {
                if model.busy && model.progress > 0 {
                    VStack(spacing: 6) { Text(model.status).font(.caption); ProgressView(value: model.progress) }
                        .padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .padding().allowsHitTesting(false)
                }
            }
    }
}

/// UIKit presents from the visible controller, including a Settings or voice sheet.
/// A SwiftUI alert attached behind an already presented sheet can otherwise be hidden.
private struct SyncConsentPresenter: UIViewControllerRepresentable {
    let model: SarayaConnectionModel
    final class Coordinator { var requestID: String? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController(); controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear; return controller
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {
        guard let request = model.pendingRequest else { context.coordinator.requestID = nil; return }
        guard context.coordinator.requestID != request.requestId else { return }
        DispatchQueue.main.async {
            guard model.pendingRequest?.requestId == request.requestId,
                  let root = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                    .first(where: { $0.activationState == .foregroundActive })?.windows
                    .first(where: \.isKeyWindow)?.rootViewController else { return }
            var presenter = root
            while let presented = presenter.presentedViewController { presenter = presented }
            // Heartbeats publish state again, so a permission alert can finish before we retry.
            guard !(presenter is UIAlertController), !presenter.isBeingDismissed else { return }
            let alert = UIAlertController(title: "Saraya Desktop souhaite synchroniser vos données",
                message: "Échanger les conversations, projets, réglages compatibles et pièces jointes avec votre ordinateur approuvé ?",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Synchroniser", style: .default) { _ in
                Task { await model.respondToSync(accepted: true) }
            })
            alert.addAction(UIAlertAction(title: "Refuser", style: .cancel) { _ in
                Task { await model.respondToSync(accepted: false) }
            })
            context.coordinator.requestID = request.requestId
            presenter.present(alert, animated: true)
        }
    }
}
