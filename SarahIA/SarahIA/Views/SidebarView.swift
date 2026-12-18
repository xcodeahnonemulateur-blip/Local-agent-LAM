import Foundation
import SwiftUI
import UIKit

// Dynamic chrome only: document/canvas colors stay exactly as the author saved them.
enum LAMInterfaceColors {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255,
                           alpha: 1)
        })
    }

    static let background = adaptive(0xF6F3F7, 0x121015)
    static let card = adaptive(0xFFFCFF, 0x231F27)
    static let ink = adaptive(0x29232E, 0xF1EAF1)
    static let muted = adaptive(0x6B6470, 0xBDB0BE)
    static let rose = adaptive(0xF0E0EB, 0x483143)
    static let accent = adaptive(0x66475C, 0xE6B9D2)
    static let surface = adaptive(0xEDE8EE, 0x302A34)
    static let error = adaptive(0x942F42, 0xFFB7C0)
}

/// Navigation controls shared by the lightweight and standard homes.
@available(iOS 15.0, *)
enum LAMHomeChrome {
    private static let darkInk = Color(red: 0.965, green: 0.925, blue: 0.954)
    private static let darkSurface = Color(red: 0.188, green: 0.165, blue: 0.204)
    private static let darkSelection = Color(red: 0.306, green: 0.188, blue: 0.270)
    private static let menuRail: CGFloat = 44
    private static let railGap: CGFloat = 8
    private static let headerInset: CGFloat = 12

    /// Keep the mode group on the safe-area midpoint, independently of the menu.
    /// The matching fixed rails prevent the leading control from skewing the center
    /// or overlapping either mode when the available width changes.
    static func centeredHeader<Menu: View, Modes: View>(
        @ViewBuilder _ menu: () -> Menu,
        @ViewBuilder modes: () -> Modes
    ) -> some View {
        HStack(spacing: railGap) {
            menu()
                .frame(width: menuRail, height: menuRail)
            HStack(spacing: 8) { modes() }
                .frame(maxWidth: .infinity, alignment: .center)
            Color.clear
                .frame(width: menuRail, height: menuRail)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, headerInset)
    }

    static func mode(_ title: String, icon: String, selected: Bool, onDarkCanvas: Bool = false,
                     action: @escaping () -> Void) -> some View {
        let color = onDarkCanvas ? darkInk : (selected ? LAMInterfaceColors.ink : LAMInterfaceColors.muted)
        let surface = onDarkCanvas ? (selected ? darkSelection : darkSurface) : (selected ? LAMInterfaceColors.rose : LAMInterfaceColors.surface)
        return Button(action: action) {
            Label(LocalizedStringKey(title), systemImage: icon)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.80)
                .foregroundColor(color)
                .padding(.horizontal, 13)
                .frame(minWidth: 44, minHeight: 44)
                .background(Capsule().fill(surface))
                .overlay(Capsule().strokeBorder(color.opacity(onDarkCanvas ? 0.26 : 0.10)).allowsHitTesting(false))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    static func menu(onDarkCanvas: Bool = false, action: @escaping () -> Void) -> some View {
        let color = onDarkCanvas ? darkInk : LAMInterfaceColors.ink
        return Button(action: action) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(color)
                .frame(width: menuRail, height: menuRail)
                .background(Circle().fill(onDarkCanvas ? darkSurface : LAMInterfaceColors.surface))
                .overlay(Circle().strokeBorder(color.opacity(onDarkCanvas ? 0.26 : 0.10)).allowsHitTesting(false))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ouvrir le menu")
    }
}

// Shared visual language from the approved discussions drawer.
private enum LAMDrawerPalette {
    static let paper = LAMInterfaceColors.background
    static let ink = LAMInterfaceColors.ink
    static let muted = LAMInterfaceColors.muted
    static let rose = LAMInterfaceColors.rose
    static let accent = LAMInterfaceColors.accent
    static let surface = LAMInterfaceColors.surface
}

/// Menu latéral principal de Sarah.
/// Inspiré d'un tiroir de messagerie moderne : titre, recherche, épinglés,
/// récents, puis deux actions fixes en bas. L'interface s'adapte à toutes
/// les largeurs d'iPhone sans tailles rigides.
@available(iOS 15.0, *)
public struct SidebarView: View {
    @ObservedObject var viewModel: ChatViewModel
    @Binding var isShowingSettings: Bool

    private enum Catalog: String, Identifiable {
        case connections, skills, apps
        var id: String { rawValue }
    }

    @State private var catalog: Catalog?
    private enum SkillDestination {
        case translateLive, websiteStudio
    }

    @State private var pendingSkill: SkillDestination?
    @State private var isSearching = true
    @State private var isShowingArchives = false
    @State private var conversationPendingDeletion: Conversation?
    @State private var isShowingDeleteConfirmation = false

    public init(viewModel: ChatViewModel, isShowingSettings: Binding<Bool>) {
        self.viewModel = viewModel
        self._isShowingSettings = isShowingSettings
    }

    public var body: some View {
        GeometryReader { geo in
            let width = max(280, geo.size.width)
            let horizontal = max(16, min(24, width * 0.055))
            let titleSize = max(25, min(31, width * 0.085))
            let rowFont = max(16, min(19, width * 0.052))
            let circleSize = max(48, min(58, width * 0.16))
            let insets = currentSafeAreaInsets

            ZStack(alignment: .bottom) {
                LAMDrawerPalette.paper.ignoresSafeArea()

                VStack(spacing: 0) {
                    header(
                        horizontal: horizontal,
                        titleSize: titleSize,
                        circleSize: circleSize,
                        topInset: insets.top
                    )

                    if isSearching {
                        searchField(horizontal: horizontal)
                            .padding(.top, 8)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if !isShowingArchives {
                        catalogLinks(horizontal: horizontal)
                            .padding(.top, 12)
                    }

                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            if isShowingArchives {
                                archivedHistory(
                                    horizontal: horizontal,
                                    rowFont: rowFont
                                )
                            } else {
                                activeHistory(
                                    horizontal: horizontal,
                                    rowFont: rowFont
                                )
                            }
                        }
                        .padding(.top, 20)
                        .padding(.bottom, 112)
                    }
                }

                footer(
                    horizontal: horizontal,
                    circleSize: circleSize,
                    bottomInset: insets.bottom
                )
            }
        }
        .accessibilityIdentifier("sarah.sidebar")
        .fullScreenCover(item: $catalog, onDismiss: openPendingSkill) { selected in
            NavigationView {
                Group {
                    switch selected {
                    case .apps:
                        LAMAppsHubView()
                    case .connections:
                        ConnectionsSettingsView()
                    case .skills:
                        SkillsSettingsView(
                            openTranslateLive: { requestSkill(.translateLive) },
                            openWebsiteStudio: { requestSkill(.websiteStudio) }
                        )
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Terminé") { catalog = nil }
                    }
                }
            }
            .navigationViewStyle(.stack)
        }
        .confirmationDialog(
            "Supprimer cette discussion ?",
            isPresented: $isShowingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Supprimer", role: .destructive) {
                if let conversationPendingDeletion {
                    viewModel.deleteConversation(conversationPendingDeletion)
                }
                conversationPendingDeletion = nil
            }
            Button("Annuler", role: .cancel) {
                conversationPendingDeletion = nil
            }
        } message: {
            Text("Cette action est définitive.")
        }
    }

    private func requestSkill(_ destination: SkillDestination) {
        HapticService.shared.buttonTap()
        pendingSkill = destination
        catalog = nil
    }

    private func openPendingSkill() {
        guard let destination = pendingSkill else { return }
        pendingSkill = nil
        viewModel.closeDrawer()
        switch destination {
        case .translateLive:
            NotificationCenter.default.post(name: .sarahPresentLiveTranslation, object: nil)
        case .websiteStudio:
            viewModel.isShowingWebsiteBuilder = true
        }
    }

    private func catalogLinks(horizontal: CGFloat) -> some View {
        VStack(spacing: 0) {
            catalogLink(title: "Apps", icon: "square.grid.2x2", tint: LAMDrawerPalette.accent, catalog: .apps)
            catalogLink(title: "Connexions", icon: "at", tint: LAMDrawerPalette.muted, catalog: .connections)
            catalogLink(title: "Skills", icon: "sparkles.rectangle.stack", tint: LAMDrawerPalette.muted, catalog: .skills)
        }
        .background(Color.clear, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, horizontal)
    }

    private func catalogLink(title: String, icon: String, tint: Color, catalog: Catalog) -> some View {
        Button {
            HapticService.shared.buttonTap()
            self.catalog = catalog
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .frame(width: 23)
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(title))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LAMDrawerPalette.ink)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(catalog == .apps ? LAMDrawerPalette.rose : .clear,
                        in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lam.drawer." + catalog.rawValue)
    }

    // MARK: - Header

    private func header(
        horizontal: CGFloat,
        titleSize: CGFloat,
        circleSize: CGFloat,
        topInset: CGFloat
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: isShowingArchives ? "archivebox" : "sparkles")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(LAMDrawerPalette.accent)
                .frame(width: 40, height: 40)
                .background(LAMDrawerPalette.rose, in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(isShowingArchives ? "Archives" : "Sarah"))
                    .font(.system(size: min(23, titleSize), weight: .bold, design: .rounded))
                    .foregroundColor(LAMDrawerPalette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if !isShowingArchives {
                    Text("Local Agent LAM").tracking(0.9).textCase(.uppercase)
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(LAMDrawerPalette.muted)
                }
            }

            Spacer(minLength: 12)

            if isShowingArchives {
                circularButton(
                    systemName: "chevron.left",
                    size: circleSize
                ) {
                    HapticService.shared.buttonTap()
                    withAnimation(.easeInOut(duration: 0.20)) {
                        isShowingArchives = false
                    }
                }
                .accessibilityLabel("Retour aux discussions")
            } else {
                circularButton(
                    systemName: isSearching ? "xmark" : "magnifyingglass",
                    size: circleSize
                ) {
                    HapticService.shared.buttonTap()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        isSearching.toggle()
                        if !isSearching {
                            viewModel.searchQuery = ""
                        }
                    }
                }
                .accessibilityLabel(Text(LocalizedStringKey(isSearching ? "Fermer la recherche" : "Rechercher")))
            }
        }
        .padding(.horizontal, horizontal)
        .padding(.top, max(12, topInset + 8))
        .padding(.bottom, 4)
    }

    private func searchField(horizontal: CGFloat) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(LAMDrawerPalette.muted)

            TextField("Rechercher", text: $viewModel.searchQuery)
                .accessibilityIdentifier("sarah.sidebar.search.field")
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .font(.system(size: 17))
                .foregroundColor(LAMDrawerPalette.ink)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())


            if !viewModel.searchQuery.isEmpty {
                Button {
                    viewModel.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(LAMDrawerPalette.muted)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 48)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LAMDrawerPalette.surface)
                .allowsHitTesting(false)
        )
        .padding(.horizontal, horizontal)
        .accessibilityElement(children: .contain)
    }

    // MARK: - Active conversations

    @ViewBuilder
    private func activeHistory(
        horizontal: CGFloat,
        rowFont: CGFloat
    ) -> some View {
        let pinned = viewModel.filteredPinnedConversations
            .sorted { $0.updatedAt > $1.updatedAt }
        let recent = viewModel.filteredRecentConversations
            .sorted { $0.updatedAt > $1.updatedAt }

        if pinned.isEmpty && recent.isEmpty {
            if viewModel.searchQuery.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Récents")
                        .sectionTitleStyle()

                    Text("Aucune discussion pour le moment.")
                        .font(.system(size: 15))
                        .foregroundColor(LAMDrawerPalette.muted)
                        .padding(.top, 2)
                }
                .padding(.horizontal, horizontal)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Résultats")
                        .sectionTitleStyle()

                    Text("Aucune discussion trouvée.")
                        .font(.system(size: 15))
                        .foregroundColor(LAMDrawerPalette.muted)
                }
                .padding(.horizontal, horizontal)
            }
        } else {
            if !pinned.isEmpty {
                conversationSection(
                    title: "Épinglés",
                    conversations: pinned,
                    horizontal: horizontal,
                    rowFont: rowFont
                )
            }

            if !recent.isEmpty {
                conversationSection(
                    title: "Récents",
                    conversations: recent,
                    horizontal: horizontal,
                    rowFont: rowFont
                )
            }
        }

        if !viewModel.filteredArchivedConversations.isEmpty {
            Button {
                HapticService.shared.buttonTap()
                withAnimation(.easeInOut(duration: 0.2)) {
                    isShowingArchives = true
                }
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: "archivebox")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 24)

                    Text("Archives")
                        .font(.system(size: rowFont, weight: .regular))

                    Spacer()

                    Text("\(viewModel.filteredArchivedConversations.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(LAMDrawerPalette.muted)
                }
                .foregroundColor(LAMDrawerPalette.ink)
                .padding(.horizontal, horizontal)
                .frame(height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
        }
    }

    // MARK: - Archives

    @ViewBuilder
    private func archivedHistory(
        horizontal: CGFloat,
        rowFont: CGFloat
    ) -> some View {
        let archived = viewModel.filteredArchivedConversations
            .sorted { $0.updatedAt > $1.updatedAt }

        if archived.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Archives")
                    .sectionTitleStyle()

                Text("Aucune discussion archivée.")
                    .font(.system(size: 15))
                    .foregroundColor(LAMDrawerPalette.muted)
            }
            .padding(.horizontal, horizontal)
        } else {
            conversationSection(
                title: "Archives",
                conversations: archived,
                horizontal: horizontal,
                rowFont: rowFont
            )
        }
    }

    // MARK: - Sections / rows

    private func conversationSection(
        title: String,
        conversations: [Conversation],
        horizontal: CGFloat,
        rowFont: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey(title))
                .sectionTitleStyle()
                .padding(.horizontal, horizontal)

            VStack(spacing: 3) {
                ForEach(conversations) { conversation in
                    ConversationHistoryRow(
                        conversation: conversation,
                        isSelected: viewModel.currentConversationId == conversation.id,
                        rowFont: rowFont,
                        viewModel: viewModel,
                        onDelete: { requestDeletion(of: conversation) }
                    )
                }
            }
            .padding(.horizontal, max(8, horizontal - 8))
        }
    }

    // MARK: - Bottom bar

    private func footer(
        horizontal: CGFloat,
        circleSize: CGFloat,
        bottomInset: CGFloat
    ) -> some View {
        HStack(spacing: 12) {
            Button {
                HapticService.shared.buttonTap()
                viewModel.startNewChat()
                viewModel.closeDrawer()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 18, weight: .semibold))

                    Text("Nouveau chat")
                        .font(.system(size: 17, weight: .bold))
                }
                .foregroundColor(LAMDrawerPalette.ink)
                .padding(.horizontal, 16)
                .frame(height: circleSize)
                .background(
                    Capsule(style: .continuous)
                        .fill(LAMDrawerPalette.rose)
                )
                .shadow(
                    color: LAMDrawerPalette.accent.opacity(0.13),
                    radius: 14,
                    y: 5
                )
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel("Nouveau chat")

            Spacer()

            circularButton(
                systemName: "gearshape",
                size: circleSize
            ) {
                HapticService.shared.buttonTap()
                viewModel.closeDrawer()
                isShowingSettings = true
            }
            .accessibilityLabel("Réglages")
            .accessibilityIdentifier("sarah.settings.button")
        }
        .padding(.horizontal, horizontal)
        .padding(.top, 10)
        .padding(.bottom, max(10, bottomInset + 4))
        .background(
            LinearGradient(
                colors: [
                    LAMDrawerPalette.paper.opacity(0.0),
                    LAMDrawerPalette.paper.opacity(0.94),
                    LAMDrawerPalette.paper
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }

    private func circularButton(
        systemName: String,
        size: CGFloat,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(LAMDrawerPalette.surface)

                Circle()
                    .stroke(LAMDrawerPalette.ink.opacity(0.08), lineWidth: 1)

                Image(systemName: systemName)
                    .font(.system(size: size * 0.37, weight: .medium))
                    .foregroundColor(LAMDrawerPalette.ink)
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var currentSafeAreaInsets: UIEdgeInsets {
        if #available(iOS 13.0, *) {
            return UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .first(where: { $0.isKeyWindow })?
                .safeAreaInsets ?? .zero
        }
        return UIApplication.shared.keyWindow?.safeAreaInsets ?? .zero
    }

    private func requestDeletion(of conversation: Conversation) {
        conversationPendingDeletion = conversation
        isShowingDeleteConfirmation = true
    }
}

@available(iOS 15.0, *)
private struct ConversationHistoryRow: View {
    let conversation: Conversation
    let isSelected: Bool
    let rowFont: CGFloat

    @ObservedObject var viewModel: ChatViewModel
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            Button {
                HapticService.shared.buttonTap()
                viewModel.selectConversation(conversation)
                viewModel.closeDrawer()
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: "bubble.left")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundColor(isSelected ? LAMDrawerPalette.accent : LAMDrawerPalette.muted)
                        .frame(width: 24)

                    Text(conversation.title)
                        .font(.system(size: rowFont, weight: .regular))
                        .foregroundColor(LAMDrawerPalette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 13)
                .frame(height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())

            Menu {
                rowActions
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(LAMDrawerPalette.muted)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(isSelected ? LAMDrawerPalette.rose : Color.clear)
        )
        .contextMenu {
            rowActions
        }
    }

    @ViewBuilder
    private var rowActions: some View {
        Button {
            viewModel.togglePinConversation(conversation)
        } label: {
            Label(
                conversation.isPinned ? "Désépingler" : "Épingler",
                systemImage: conversation.isPinned ? "pin.slash" : "pin"
            )
        }

        if conversation.isArchived {
            Button {
                viewModel.unarchiveConversation(conversation)
            } label: {
                Label("Désarchiver", systemImage: "tray.and.arrow.up")
            }
        } else {
            Button {
                viewModel.archiveConversation(conversation)
            } label: {
                Label("Archiver", systemImage: "archivebox")
            }
        }

        Divider()

        Button(role: .destructive) {
            onDelete()
        } label: {
            Label("Supprimer", systemImage: "trash")
        }
    }
}

@available(iOS 15.0, *)
private extension View {
    func sectionTitleStyle() -> some View {
        self
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(LAMDrawerPalette.muted)
    }
}

/// Same Apps entry screen on iPhone 7 and newer devices, with no newer navigation APIs.
@available(iOS 15.0, *)
@MainActor
struct LAMAppsHubView: View {
    private let paper = LAMInterfaceColors.background
    private let ink = LAMInterfaceColors.ink
    private let accent = LAMInterfaceColors.accent
    private let rose = LAMInterfaceColors.rose

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Outils de création").tracking(1.4).textCase(.uppercase)
                        .font(.caption2.weight(.bold)).foregroundStyle(accent)
                    Text("Apps").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("Tes outils pour passer d’une idée à une maquette.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }

                NavigationLink(destination: LAMAppStudioView()) {
                    VStack(alignment: .leading, spacing: 0) {
                        cover
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Create App").font(.title2.weight(.bold))
                                Text("Dessine et relie les écrans de ta prochaine application.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .frame(width: 38, height: 38)
                                .background(rose, in: Circle())
                                .accessibilityHidden(true)
                        }
                        .padding(16)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LAMInterfaceColors.card, in: RoundedRectangle(cornerRadius: 22))
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(ink.opacity(0.07), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lam.apps.create-app")
                .accessibilityHint("Ouvre la liste de tes projets de maquette")

                HStack(spacing: 10) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .foregroundStyle(accent)
                        .background(rose, in: RoundedRectangle(cornerRadius: 11))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Avec Raphaël").font(.subheadline.weight(.semibold))
                        Text("Il peut modifier la maquette pendant que tu travailles.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(LAMInterfaceColors.card, in: RoundedRectangle(cornerRadius: 15))
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
            .frame(maxWidth: 480).frame(maxWidth: .infinity)
        }
        .background(paper.ignoresSafeArea())
        .foregroundStyle(ink)
        .navigationTitle("Apps")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("lam.apps.hub")
    }

    private var cover: some View {
        ZStack(alignment: .bottomTrailing) {
            LinearGradient(colors: [LAMInterfaceColors.surface, rose],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            ZStack {
                sketch("Accueil").rotationEffect(.degrees(-11)).offset(x: -31, y: -3)
                sketch("Activité").rotationEffect(.degrees(11)).offset(x: 34, y: 8)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("Aperçu du studio").tracking(0.5).textCase(.uppercase)
                .font(.system(size: 9, weight: .semibold)).foregroundStyle(accent)
                .padding(.vertical, 5).padding(.horizontal, 7)
                .background(LAMInterfaceColors.card, in: Capsule())
                .padding(12)
        }
        .frame(height: 164)
        .clipped()
        .accessibilityHidden(true)
    }

    private func sketch(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(rose).frame(width: 30, height: 8)
            Text(title).font(.system(size: 10, weight: .bold)).foregroundStyle(ink)
            RoundedRectangle(cornerRadius: 7).fill(rose).frame(height: 32)
                .overlay(alignment: .trailing) {
                    Circle().fill(accent.opacity(0.24)).frame(width: 29, height: 29).offset(x: 2, y: 11)
                }.clipped()
            Capsule().fill(accent.opacity(0.23)).frame(width: 43, height: 4)
            Capsule().fill(accent.opacity(0.16)).frame(width: 32, height: 4)
            RoundedRectangle(cornerRadius: 4).fill(accent).frame(width: 49, height: 12)
        }
        .padding(9)
        .frame(width: 94)
        .background(LAMInterfaceColors.card, in: RoundedRectangle(cornerRadius: 13))
        .shadow(color: accent.opacity(0.20), radius: 8, y: 4)
    }
}
