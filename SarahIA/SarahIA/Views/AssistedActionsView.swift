import SwiftUI
import UIKit
import MessageUI
#if canImport(AlarmKit)
import AlarmKit
#endif

enum AssistedActionKind: String, CaseIterable, Identifiable {
    case home, sms, whatsApp, appStore, alarm

    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return "Assistance"
        case .sms: return "Préparer un SMS"
        case .whatsApp: return "Partager vers WhatsApp"
        case .appStore: return "Chercher dans l’App Store"
        case .alarm: return "Programmer une alarme"
        }
    }
}

struct AssistedActionsView: View {
    private enum Review {
        case sms(String, String)
        case share(String)
        case appStore(String)
        case alarm(Date)

        var summary: String {
            switch self {
            case let .sms(number, body):
                return "À : \(number)\n\(body)\n\nTu devras toucher Envoyer dans Messages."
            case let .share(body):
                return "\(body)\n\nChoisis WhatsApp et le destinataire dans les écrans iOS."
            case let .appStore(query):
                return "Recherche : \(query)\nL’App Store s’ouvrira. Aucun téléchargement ni achat automatique."
            case let .alarm(date):
                return "Alarme LAM : \(date.formatted(date: .abbreviated, time: .shortened))"
            }
        }
    }

    private struct Draft: Identifiable {
        let id = UUID()
        let number: String?
        let body: String
    }

    @State private var action: AssistedActionKind
    @State private var recipient = ""
    @State private var message: String
    @State private var search: String
    @State private var alarmDate: Date
    @State private var review: Review?
    @State private var draft: Draft?
    @State private var status = ""
    @State private var working = false

    init(initialAction: AssistedActionKind = .home,
         initialAlarmDate: Date? = nil, initialText: String = "") {
        _action = State(initialValue: initialAction)
        _message = State(initialValue: initialAction == .sms || initialAction == .whatsApp ? String(initialText.prefix(3000)) : "")
        _search = State(initialValue: initialAction == .appStore ? String(initialText.prefix(160)) : "")
        _alarmDate = State(initialValue: initialAlarmDate ?? Date().addingTimeInterval(3600))
    }

    var body: some View {
        NavigationView {
            Form {
                if let review {
                    Section {
                        Text(review.summary)
                        Button("Confirmer") { execute(review) }
                        Button("Modifier", role: .cancel) { self.review = nil }
                    } header: {
                        Text("Vérifie avant de continuer")
                    }
                } else if working {
                    ProgressView("Action en cours…")
                } else if action == .home {
                    ForEach(AssistedActionKind.allCases.filter { $0 != .home }) { item in
                        Button(item.title) { status = ""; action = item }
                    }
                } else {
                    editor
                    if action != .alarm || alarmSupported {
                        Button("Vérifier l’action", action: prepare)
                    }
                    Button("Toutes les actions") { status = ""; action = .home }
                }

                if !status.isEmpty {
                    Section { Text(status) }
                }
            }
            .navigationTitle(action.title)
            .sheet(item: $draft) { item in
                if let number = item.number {
                    AssistedMessageComposer(number: number, body: item.body) { result in
                        draft = nil
                        switch result {
                        case .sent: report("Messages indique que l’envoi a été effectué.")
                        case .cancelled: report("SMS annulé. Rien n’a été envoyé.")
                        case .failed: report("Messages n’a pas pu envoyer le SMS.")
                        @unknown default: report("État de l’envoi indisponible.")
                        }
                    }
                } else {
                    AssistedShareComposer(body: item.body) { completed in
                        draft = nil
                        report(completed ? "Partage terminé. LAM ne peut pas vérifier l’envoi dans WhatsApp." : "Partage non terminé.")
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder private var editor: some View {
        switch action {
        case .home:
            EmptyView()
        case .sms, .whatsApp:
            if action == .sms {
                TextField("Numéro du destinataire", text: $recipient)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .accessibilityLabel("Numéro du destinataire")
            } else {
                Text("WhatsApp doit être installé. Tu choisiras l’app et le destinataire après avoir vérifié le texte.")
            }
            Section {
                TextEditor(text: $message)
                    .frame(minHeight: 100)
                    .accessibilityLabel("Texte du message")
            } header: { Text("Message") }
        case .appStore:
            TextField("Nom de l’application", text: $search)
                .textInputAutocapitalization(.never)
                .accessibilityLabel("Nom de l’application à chercher")
        case .alarm:
            if alarmSupported {
                DatePicker("Date et heure de l’alarme", selection: $alarmDate,
                           displayedComponents: [.date, .hourAndMinute])
                Text("Elle sonnera via le système iOS et n’ajoute pas d’alarme à l’app Horloge.")
            } else {
                Text("Les alarmes LAM nécessitent iOS 26 ou une version ultérieure avec AlarmKit. Utilise l’app Horloge sur cet appareil.")
            }
        }
    }

    private var alarmSupported: Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }

    private func prepare() {
        status = ""
        let body = message.trimmingCharacters(in: .whitespacesAndNewlines)
        switch action {
        case .home: break
        case .sms, .whatsApp:
            guard !body.isEmpty, body.count <= 3000 else {
                report("Saisis un message de 1 à 3 000 caractères.")
                return
            }
            if action == .whatsApp {
                review = .share(body)
            } else {
                let allowedSeparators: Set<Character> = [" ", "\u{00a0}", "-", "(", ")", "."]
                let number = recipient.filter { !allowedSeparators.contains($0) }
                let digits = number.hasPrefix("+") ? number.dropFirst() : number[...]
                guard (3...15).contains(digits.count), digits.allSatisfy({ "0123456789".contains($0) }) else {
                    report("Saisis un seul numéro de téléphone valide.")
                    return
                }
                review = .sms(number, body)
            }
        case .appStore:
            let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty, query.count <= 160 else { report("Saisis le nom de l’application."); return }
            review = .appStore(query)
        case .alarm:
            guard alarmSupported, alarmDate.timeIntervalSinceNow > 30 else {
                report("Choisis un horaire à plus de 30 secondes.")
                return
            }
            let rounded = Calendar.current.dateInterval(of: .minute, for: alarmDate)?.start ?? alarmDate
            guard rounded.timeIntervalSinceNow > 30 else { report("Choisis une minute plus tardive."); return }
            review = .alarm(rounded)
        }
    }

    private func execute(_ approved: Review) {
        review = nil
        switch approved {
        case let .sms(number, body):
            guard MFMessageComposeViewController.canSendText() else {
                report("L’envoi de SMS est indisponible sur cet appareil.")
                return
            }
            draft = Draft(number: number, body: body)
        case let .share(body):
            draft = Draft(number: nil, body: body)
        case let .appStore(query):
            var components = URLComponents()
            components.scheme = "itms-apps"
            components.host = "search.itunes.apple.com"
            components.path = "/WebObjects/MZSearch.woa/wa/search"
            components.queryItems = [URLQueryItem(name: "media", value: "software"), URLQueryItem(name: "term", value: query)]
            guard let url = components.url else { report("Impossible de préparer la recherche."); return }
            UIApplication.shared.open(url) { opened in
                DispatchQueue.main.async {
                    report(opened ? "Lien envoyé à l’App Store." : "Lien de recherche indisponible. Recherche ce nom directement dans l’App Store.")
                }
            }
        case let .alarm(date):
            #if canImport(AlarmKit)
            if #available(iOS 26.0, *) {
                working = true
                Task { @MainActor in
                    defer { working = false }
                    do {
                        try await AssistedAlarmScheduler.schedule(at: date)
                        report("Alarme programmée pour le \(date.formatted(date: .abbreviated, time: .shortened)).")
                    } catch AssistedAlarmScheduler.Failure.permission {
                        report("Alarme non programmée. Autorise les alarmes de LAM dans les réglages iOS.")
                    } catch AssistedAlarmScheduler.Failure.past {
                        report("Alarme non programmée : l’heure est passée. Choisis une heure future.")
                    } catch {
                        report("iOS n’a pas pu programmer cette alarme.")
                    }
                }
                return
            }
            #endif
            report("AlarmKit est indisponible sur cet appareil.")
        }
    }

    private func report(_ value: String) {
        status = value
        UIAccessibility.post(notification: .announcement, argument: value)
    }
}

private struct AssistedMessageComposer: UIViewControllerRepresentable {
    let number: String
    let body: String
    let finish: (MessageComposeResult) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }
    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let controller = MFMessageComposeViewController()
        controller.messageComposeDelegate = context.coordinator
        controller.recipients = [number]
        controller.body = body
        return controller
    }
    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let finish: (MessageComposeResult) -> Void
        init(finish: @escaping (MessageComposeResult) -> Void) { self.finish = finish }
        func messageComposeViewController(_ controller: MFMessageComposeViewController,
                                          didFinishWith result: MessageComposeResult) {
            finish(result)
        }
    }
}

private struct AssistedShareComposer: UIViewControllerRepresentable {
    let body: String
    let finish: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [body], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, error in
            DispatchQueue.main.async { finish(completed && error == nil) }
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

#if canImport(AlarmKit)
@available(iOS 26.0, *)
private struct AssistedAlarmMetadata: AlarmMetadata {}

@available(iOS 26.0, *)
@MainActor
private enum AssistedAlarmScheduler {
    enum Failure: Error { case permission, past }

    static func schedule(at date: Date) async throws {
        let manager = AlarmManager.shared
        guard try await manager.requestAuthorization() == .authorized else { throw Failure.permission }
        guard date > Date() else { throw Failure.past }
        let stop = AlarmButton(text: "Arrêter", textColor: .white, systemImageName: "stop.circle")
        let alert = AlarmPresentation.Alert(title: "Alarme LAM", stopButton: stop)
        let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert),
                                         metadata: AssistedAlarmMetadata(), tintColor: .indigo)
        let config = AlarmManager.AlarmConfiguration<AssistedAlarmMetadata>.alarm(schedule: .fixed(date), attributes: attributes)
        _ = try await manager.schedule(id: UUID(), configuration: config)
    }
}
#endif
