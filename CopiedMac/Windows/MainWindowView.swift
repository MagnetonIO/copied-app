import SwiftUI
import SwiftData
import CopiedKit
import OSLog

/// Full management window — three-column layout: Sidebar | Clippings | Detail.
struct MainWindowView: View {
    private let syncProfileLogger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Copied",
        category: "SyncProfile"
    )
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(ClipboardService.self) private var clipboardService
    @Environment(AppState.self) private var appState
    @Environment(SyncMonitor.self) private var syncMonitor
    @Environment(SyncTicker.self) private var syncTicker

    @Query(sort: \ClipList.sortOrder) private var lists: [ClipList]

    // Sidebar counts — mirror the trailing-gray-count treatment used on
    // each user list row so All Clippings, Favorites, and Trash read the
    // same way. Three separate @Query predicates keep SwiftData's
    // observability narrow (no need to refetch the full Clipping array
    // just to count).
    @Query(filter: #Predicate<Clipping> { $0.deleteDate == nil })
    private var activeClippings: [Clipping]
    @Query(filter: #Predicate<Clipping> { $0.deleteDate == nil && $0.isFavorite })
    private var favoriteClippings: [Clipping]
    @Query(filter: #Predicate<Clipping> { $0.deleteDate != nil })
    private var trashedClippings: [Clipping]

    /// Multi-selection set — `List` uses `Set<Element>` to enable
    /// shift-click range-select and ⌘-click multi-select. Detail view
    /// binds to the first element of the set (showing the most recent
    /// focus target); destructive actions operate on the whole set.
    @State private var selectedClippings: Set<Clipping> = []
    @State private var searchText = ""
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    /// Sidebar list management state. We reuse the same "name draft" for
    /// both create and rename flows — only one alert is visible at a time.
    @State private var isNamingNewList = false
    @State private var newListNameDraft = ""
    @State private var renamingList: ClipList?
    @State private var pendingDeleteList: ClipList?
    @State private var hoveringListsHeader = false
    /// Set when the user picks "+ New List…" from a row context menu's
    /// "Add to List" submenu — the alert's Create button reads this to
    /// auto-assign the new list to the originating clipping. Cleared on
    /// cancel + after a successful assign.
    @State private var pendingClippingForListAssignment: Clipping?

    var body: some View {
        let _ = syncTicker.tick
        @Bindable var state = appState
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } content: {
            ClippingListBySelection(
                selection: appState.sidebarSelection,
                searchText: searchText,
                filterKind: appState.filterKind,
                selectedClippings: $selectedClippings,
                onRequestNewList: requestNewListForAssignment
            )
            .onChange(of: appState.sidebarSelection) { _, _ in
                selectedClippings.removeAll()
            }
            .onChange(of: searchText) { _, _ in
                selectedClippings.removeAll()
            }
            .onChange(of: appState.filterKind) { _, _ in
                selectedClippings.removeAll()
            }
            .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 500)
        } detail: {
            detailView
        }
        .searchable(text: $searchText, placement: .sidebar, prompt: "Search all clippings…")
        .toolbar { toolbar }
        .modifier(MainWindowCopyCommands(canCopy: selectedClippings.count == 1) {
            guard let clipping = selectedClippings.first else { return }
            copyClippingToPasteboard(clipping, clipboardService: clipboardService)
        })
        .onAppear {
            syncProfileLogger.log("trigger mainWindow.onAppear")
            // Pick up a pre-seeded query from the URL scheme (copied://search?q=…).
            if !appState.searchText.isEmpty && searchText.isEmpty {
                searchText = appState.searchText
            }
            // Explicit pull on window open — Apple-recommended pattern
            // for "give me current data before continuing."
            Task.detached { await CopiedSyncEngine.shared.fetchChanges(source: "mac.mainWindow.onAppear") }
        }
        .onChange(of: appState.searchText) { _, newValue in
            if newValue != searchText {
                searchText = newValue
            }
        }
        .onChange(of: scenePhase) { _, phase in
            syncProfileLogger.log("trigger mainWindow.scenePhase phase=\(String(describing: phase), privacy: .public)")
            // Window transitioning to active (user clicked back into it
            // from another app) → fetch latest. CKSyncEngine handles
            // its own background cadence; this is the UI-driven nudge.
            if phase == .active {
                Task.detached { await CopiedSyncEngine.shared.fetchChanges(source: "mac.mainWindow.sceneActive") }
            }
        }
        // Release in-memory caches when the main window closes. Without
        // this, every blob field (image / rich-text / HTML) read while the
        // window was open stays pinned in the shared mainContext row cache
        // for the rest of the app's lifetime.
        .onDisappear {
            ThumbnailCache.shared.purge()
            AppIconCache.shared.purge()
            SharedData.container.mainContext.rollback()
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        @Bindable var state = appState
        return List(selection: $state.sidebarSelection) {
            Section("Library") {
                sidebarRow(title: "All Clippings", systemImage: "tray.full", count: activeClippings.count)
                    .tag(SidebarItem.all)

                sidebarRow(title: "Favorites", systemImage: "star", count: favoriteClippings.count)
                    .tag(SidebarItem.favorites)

                sidebarRow(title: "Trash", systemImage: "trash", count: trashedClippings.count)
                    .tag(SidebarItem.trash)
            }

            Section {
                ForEach(lists) { list in
                    HStack {
                        Circle()
                            .fill(Color(hex: list.colorHex))
                            .frame(width: 10, height: 10)
                        Text(list.name)
                        Spacer()
                        Text("\(list.clippingCount)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .tag(SidebarItem.list(list))
                    .contextMenu {
                        Button("Rename") {
                            newListNameDraft = list.name
                            renamingList = list
                        }
                        Button("Delete", role: .destructive) {
                            if list.clippingCount == 0 {
                                list.deleteTrashingClippings(in: modelContext)
                            } else {
                                pendingDeleteList = list
                            }
                        }
                    }
                }
            } header: {
                // Phase 18 — Lists header with trailing "+" button so New
                // List is one click away from the sidebar. `.onHover` makes
                // the plus pop on hover as a secondary affordance.
                HStack(spacing: 4) {
                    Text("Lists")
                    Spacer()
                    Button {
                        newListNameDraft = ""
                        isNamingNewList = true
                    } label: {
                        Image(systemName: "plus.circle")
                            .foregroundStyle(hoveringListsHeader ? Color.accentColor : .secondary)
                            .help("New List")
                    }
                    .buttonStyle(.plain)
                }
                .contentShape(Rectangle())
                .onHover { hoveringListsHeader = $0 }
                .contextMenu {
                    Button("New List…") {
                        newListNameDraft = ""
                        isNamingNewList = true
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Copied")
        // Right-click anywhere in the sidebar (outside a list row) raises
        // the New List prompt. Row-specific context menus (Rename / Delete)
        // intercept the click first because they're declared on the row.
        .contextMenu {
            Button("New List…") {
                newListNameDraft = ""
                isNamingNewList = true
            }
        }
        .alert("New List", isPresented: $isNamingNewList) {
            TextField("List name", text: $newListNameDraft)
            Button("Create") { createList(named: newListNameDraft) }
                .disabled(newListNameDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {
                pendingClippingForListAssignment = nil
            }
        } message: {
            Text("Give your list a name — you can rename it later.")
        }
        .alert(
            "Rename List",
            isPresented: Binding(
                get: { renamingList != nil },
                set: { if !$0 { renamingList = nil } }
            ),
            presenting: renamingList
        ) { list in
            TextField("List name", text: $newListNameDraft)
            Button("Save") {
                let trimmed = newListNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    list.name = trimmed
                    list.modifiedDate = Date()
                    try? modelContext.save()
                }
                renamingList = nil
            }
            .disabled(newListNameDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) { renamingList = nil }
        }
        .confirmationDialog(
            pendingDeleteList.map { "Delete “\($0.name)”?" } ?? "Delete list?",
            isPresented: Binding(
                get: { pendingDeleteList != nil },
                set: { if !$0 { pendingDeleteList = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeleteList
        ) { list in
            Button("Move \(list.clippingCount) to Trash & Delete", role: .destructive) {
                list.deleteTrashingClippings(in: modelContext)
                pendingDeleteList = nil
            }
            Button("Cancel", role: .cancel) { pendingDeleteList = nil }
        } message: { list in
            Text("The \(list.clippingCount) clipping\(list.clippingCount == 1 ? "" : "s") in this list will move to Trash — recoverable from the Trash section.")
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var detailView: some View {
        if selectedClippings.count > 1 {
            ContentUnavailableView(
                "\(selectedClippings.count) Clippings Selected",
                systemImage: "square.stack",
                description: Text("Right-click to apply an action to all selected items.")
            )
        } else if let clipping = selectedClippings.first {
            ClippingDetail(clipping: clipping)
        } else {
            ContentUnavailableView(
                "No Selection",
                systemImage: "doc.text.magnifyingglass",
                description: Text("Select a clipping to view its contents")
            )
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            newListToolbarButton
            listFilterMenu
            contentFilterMenu
        }
        .copiedCompactBackground()

        ToolbarItemGroup(placement: .primaryAction) {
            HStack(spacing: 4) {
                Circle()
                    .fill(clipboardService.isMonitoring ? .green : .red)
                    .frame(width: 8, height: 8)
                Text(clipboardService.isMonitoring ? "Monitoring" : "Paused")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                clipboardService.isMonitoring ? clipboardService.stop() : clipboardService.start()
            } label: {
                Image(systemName: clipboardService.isMonitoring ? "pause.circle" : "play.circle")
            }
            .copiedToolbarControl()
            .help(clipboardService.isMonitoring ? "Pause Monitoring" : "Resume Monitoring")
        }
        .copiedCompactBackground()
    }

    private var newListToolbarButton: some View {
        Button {
            newListNameDraft = ""
            isNamingNewList = true
        } label: {
            Label("New List", systemImage: "folder.badge.plus")
        }
        .help("New List")
        .copiedToolbarControl()
    }

    private var listFilterMenu: some View {
        Menu {
            Button {
                newListNameDraft = ""
                isNamingNewList = true
            } label: {
                Label("New List…", systemImage: "folder.badge.plus")
            }

            Divider()

            sidebarSelectionButton(title: "All Clippings", systemImage: "tray.full", item: .all)
            sidebarSelectionButton(title: "Favorites", systemImage: "star", item: .favorites)
            sidebarSelectionButton(title: "Trash", systemImage: "trash", item: .trash)

            if !lists.isEmpty {
                Divider()
                ForEach(lists) { list in
                    sidebarSelectionButton(
                        title: list.name,
                        systemImage: "folder",
                        item: .list(list)
                    )
                }
            }
        } label: {
            Image(systemName: listFilterIcon)
        }
        .help("Library Filter")
        .menuStyle(.borderlessButton)
        .controlSize(.small)
    }

    private var contentFilterMenu: some View {
        Menu {
            Button {
                appState.filterKind = nil
            } label: {
                HStack {
                    Text("All Types")
                    if appState.filterKind == nil { Image(systemName: "checkmark") }
                }
            }

            Divider()

            ForEach(ClippingExternalOpenSupport.filterKinds, id: \.self) { kind in
                Button {
                    appState.filterKind = kind
                } label: {
                    HStack {
                        Text(contentKindTitle(kind))
                        if appState.filterKind == kind { Image(systemName: "checkmark") }
                    }
                }
            }
        } label: {
            Image(systemName: appState.filterKind != nil
                  ? "line.3.horizontal.decrease.circle.fill"
                  : "line.3.horizontal.decrease.circle")
        }
        .help("Type Filter")
        .menuStyle(.borderlessButton)
        .controlSize(.small)
    }

    @ViewBuilder
    private func sidebarSelectionButton(
        title: String,
        systemImage: String,
        item: SidebarItem
    ) -> some View {
        Button {
            appState.sidebarSelection = item
        } label: {
            HStack {
                Label(title, systemImage: systemImage)
                if sidebarSelectionMatches(item) { Image(systemName: "checkmark") }
            }
        }
    }

    private var listFilterIcon: String {
        switch appState.sidebarSelection {
        case .all: return "tray.full"
        case .favorites: return "star"
        case .trash: return "trash"
        case .list: return "folder"
        }
    }

    private func sidebarSelectionMatches(_ item: SidebarItem) -> Bool {
        switch (appState.sidebarSelection, item) {
        case (.all, .all), (.favorites, .favorites), (.trash, .trash):
            return true
        case (.list(let selected), .list(let candidate)):
            return selected.listID == candidate.listID
        default:
            return false
        }
    }

    private func contentKindTitle(_ kind: ContentKind) -> String {
        switch kind {
        case .richText: return "Rich Text"
        case .html: return "HTML"
        default: return kind.rawValue.capitalized
        }
    }

    /// Library-row layout matching the Lists rows: leading icon + title
    /// with a trailing muted count. The `Label` we were using before
    /// didn't reserve trailing space, so counts looked off-balance next
    /// to the ClipList rows.
    @ViewBuilder
    private func sidebarRow(title: String, systemImage: String, count: Int) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func createList(named rawName: String) {
        guard let list = ClipboardService.createList(named: rawName, in: modelContext) else { return }
        // If a row context-menu queued a clipping for assignment (Fix 4),
        // auto-assign it to the freshly-created list and clear the queue.
        if let target = pendingClippingForListAssignment {
            target.list = list
            target.persist()
            pendingClippingForListAssignment = nil
        }
    }

    /// Closure handed to each child list view's `clippingContextMenuContent`
    /// so the per-row "+ New List…" path can trigger this view's existing
    /// naming alert with the originating clipping queued for assignment.
    private var requestNewListForAssignment: (Clipping) -> Void {
        { clipping in
            pendingClippingForListAssignment = clipping
            newListNameDraft = ""
            isNamingNewList = true
        }
    }
}

/// Registers the selected clipping with the native responder chain, so text
/// editors still handle Copy themselves when they own keyboard focus.
struct MainWindowCopyCommands: ViewModifier {
    let canCopy: Bool
    let copy: () -> Void

    func body(content: Content) -> some View {
        content
            .background(MainWindowCopyResponder(canCopy: canCopy, copy: copy)
                .frame(width: 0, height: 0))
            .onKeyPress("c", phases: .down) { press in
                guard press.modifiers == .control, canCopy else { return .ignored }
                copy()
                return .handled
            }
    }
}

private struct MainWindowCopyResponder: NSViewRepresentable {
    let canCopy: Bool
    let copy: () -> Void

    func makeNSView(context: Context) -> CopyResponderAnchor {
        CopyResponderAnchor()
    }

    func updateNSView(_ view: CopyResponderAnchor, context: Context) {
        view.copyResponder.canCopy = canCopy
        view.copyResponder.copySelection = copy
    }

    static func dismantleNSView(_ view: CopyResponderAnchor, coordinator: ()) {
        view.detach()
    }

    final class CopyResponderAnchor: NSView {
        let copyResponder = SelectionCopyResponder()
        private weak var attachedWindow: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window else { return }
            copyResponder.nextResponder = window.nextResponder
            window.nextResponder = copyResponder
            attachedWindow = window
        }

        func detach() {
            if attachedWindow?.nextResponder === copyResponder {
                attachedWindow?.nextResponder = copyResponder.nextResponder
            }
            copyResponder.nextResponder = nil
            attachedWindow = nil
        }
    }

    final class SelectionCopyResponder: NSResponder, NSUserInterfaceValidations {
        var canCopy = false
        var copySelection: (() -> Void)?

        @objc func copy(_ sender: Any?) {
            guard canCopy else { return }
            copySelection?()
        }

        override func responds(to selector: Selector!) -> Bool {
            if selector == #selector(NSText.copy(_:)) { return canCopy }
            return super.responds(to: selector)
        }

        func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            item.action == #selector(NSText.copy(_:)) && canCopy
        }
    }
}

// MARK: - Clipping List filtered by sidebar selection

/// Pinned items always sort to the top of any clippings list — popover, main
/// window, iOS — so a user-pinned reference snippet is one click away
/// regardless of its `addDate` rank.
private extension Array where Element == Clipping {
    var pinnedFirst: [Clipping] {
        let pinned = self.filter { $0.isPinned }
        let unpinned = self.filter { !$0.isPinned }
        return pinned + unpinned
    }

    func matchingContentKind(_ kind: ContentKind?) -> [Clipping] {
        guard let kind else { return self }
        return filter { $0.contentKind == kind }
    }
}

struct ClippingListBySelection: View {
    let selection: SidebarItem
    let searchText: String
    let filterKind: ContentKind?
    @Binding var selectedClippings: Set<Clipping>
    /// Forwarded into each child's `clippingContextMenuContent` so the
    /// per-row "Add to List → + New List…" path can trigger the parent
    /// MainWindowView's naming alert with this clipping queued.
    let onRequestNewList: (Clipping) -> Void

    var body: some View {
        switch selection {
        case .all:
            AllClippingsList(
                searchText: searchText,
                filterKind: filterKind,
                selectedClippings: $selectedClippings,
                onRequestNewList: onRequestNewList
            )
        case .favorites:
            FavoritesClippingsList(
                searchText: searchText,
                filterKind: filterKind,
                selectedClippings: $selectedClippings,
                onRequestNewList: onRequestNewList
            )
        case .trash:
            TrashClippingsList(
                searchText: searchText,
                filterKind: filterKind,
                selectedClippings: $selectedClippings,
                onRequestNewList: onRequestNewList
            )
        case .list(let list):
            ListClippingsList(
                list: list,
                searchText: searchText,
                filterKind: filterKind,
                selectedClippings: $selectedClippings,
                onRequestNewList: onRequestNewList
            )
        }
    }
}

/// Reveal the selected model by its stable row ID after lazy row measurement,
/// rather than relying only on the native table's estimated row positions.
private struct MainWindowSelectionScrollAnchor: ViewModifier {
    let items: [Clipping]
    @Binding var selection: Set<Clipping>

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .onChange(of: Set(selection.map(\.persistentModelID))) { _, selected in
                    guard selected.count == 1, let id = selected.first,
                          items.contains(where: { $0.persistentModelID == id }) else { return }
                    // A nil anchor performs the minimum scroll needed, without
                    // recentering rows that are already inside the viewport.
                    proxy.scrollTo(id)
                }
        }
    }
}

// MARK: - All Clippings

private struct AllClippingsList: View {
    let searchText: String
    let filterKind: ContentKind?
    @Binding var selectedClippings: Set<Clipping>
    let onRequestNewList: (Clipping) -> Void
    @Environment(\.modelContext) private var modelContext
    @Environment(ClipboardService.self) private var clipboardService

    @Query(
        filter: #Predicate<Clipping> { $0.deleteDate == nil },
        sort: \Clipping.addDate,
        order: .reverse
    )
    private var allClippings: [Clipping]

    @Query(sort: \ClipList.sortOrder) private var availableLists: [ClipList]

    // Limit to 200 items to prevent materializing thousands of model objects
    private var clippings: ArraySlice<Clipping> { allClippings.prefix(200) }

    var body: some View {
        clippingList(Array(clippings), emptyTitle: "No Clippings", emptyIcon: "clipboard")
    }

    private func clippingList(_ items: [Clipping], emptyTitle: String, emptyIcon: String) -> some View {
        let searched = searchText.isEmpty ? items : items.filter {
            $0.text?.localizedCaseInsensitiveContains(searchText) == true ||
            $0.title?.localizedCaseInsensitiveContains(searchText) == true ||
            $0.url?.localizedCaseInsensitiveContains(searchText) == true
        }
        let filtered = searched.matchingContentKind(filterKind).pinnedFirst
        return List(filtered, selection: $selectedClippings) { clipping in
            ClippingRow(clipping: clipping)
                .handlesClippingRowClicks(clipping, selection: $selectedClippings)
                .tag(clipping)
                .contextMenu {
                    clippingContextMenuContent(
                        for: clipping,
                        clipboardService: clipboardService,
                        modelContext: modelContext,
                        inTrash: false,
                        availableLists: availableLists,
                        onRequestNewList: onRequestNewList
                    )
                    multiSelectMenuContent(
                        clickedRow: clipping,
                        selection: selectedClippings,
                        modelContext: modelContext,
                        inTrash: false
                    )
                }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .modifier(MainWindowSelectionScrollAnchor(items: filtered, selection: $selectedClippings))
        .onDeleteCommand {
            for c in selectedClippings { c.moveToTrash() }
            selectedClippings.removeAll()
        }
        .background {
            permanentDeleteShortcut(selected: selectedClippings, modelContext: modelContext)
            selectAllShortcut(items: filtered, selection: $selectedClippings)
        }
        .overlay {
            if filtered.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: emptyIcon)
            }
        }
    }
}

// MARK: - Favorites

private struct FavoritesClippingsList: View {
    let searchText: String
    let filterKind: ContentKind?
    @Binding var selectedClippings: Set<Clipping>
    let onRequestNewList: (Clipping) -> Void
    @Environment(\.modelContext) private var modelContext
    @Environment(ClipboardService.self) private var clipboardService

    @Query(
        filter: #Predicate<Clipping> { $0.isFavorite && $0.deleteDate == nil },
        sort: \Clipping.addDate,
        order: .reverse
    )
    private var clippings: [Clipping]

    @Query(sort: \ClipList.sortOrder) private var availableLists: [ClipList]

    var body: some View {
        let searched = searchText.isEmpty ? clippings : clippings.filter {
            $0.text?.localizedCaseInsensitiveContains(searchText) == true ||
            $0.title?.localizedCaseInsensitiveContains(searchText) == true
        }
        let filtered = searched.matchingContentKind(filterKind).pinnedFirst
        List(filtered, selection: $selectedClippings) { clipping in
            ClippingRow(clipping: clipping)
                .handlesClippingRowClicks(clipping, selection: $selectedClippings)
                .tag(clipping)
                .contextMenu {
                    clippingContextMenuContent(
                        for: clipping,
                        clipboardService: clipboardService,
                        modelContext: modelContext,
                        inTrash: false,
                        availableLists: availableLists,
                        onRequestNewList: onRequestNewList
                    )
                    multiSelectMenuContent(
                        clickedRow: clipping,
                        selection: selectedClippings,
                        modelContext: modelContext,
                        inTrash: false
                    )
                }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .modifier(MainWindowSelectionScrollAnchor(items: filtered, selection: $selectedClippings))
        .onDeleteCommand {
            for c in selectedClippings { c.moveToTrash() }
            selectedClippings.removeAll()
        }
        .background {
            permanentDeleteShortcut(selected: selectedClippings, modelContext: modelContext)
            selectAllShortcut(items: filtered, selection: $selectedClippings)
        }
        .overlay {
            if filtered.isEmpty {
                ContentUnavailableView("No Favorites", systemImage: "star",
                    description: Text("Right-click a clipping and choose Favorite"))
            }
        }
    }
}

// MARK: - Trash

private struct TrashClippingsList: View {
    let searchText: String
    let filterKind: ContentKind?
    @Binding var selectedClippings: Set<Clipping>
    let onRequestNewList: (Clipping) -> Void
    @Environment(\.modelContext) private var modelContext
    @Environment(ClipboardService.self) private var clipboardService

    @Query(
        filter: #Predicate<Clipping> { $0.deleteDate != nil },
        sort: \Clipping.deleteDate,
        order: .reverse
    )
    private var clippings: [Clipping]

    @Query(sort: \ClipList.sortOrder) private var availableLists: [ClipList]

    var body: some View {
        let searched = searchText.isEmpty ? clippings : clippings.filter {
            $0.text?.localizedCaseInsensitiveContains(searchText) == true
        }
        let filtered = searched.matchingContentKind(filterKind).pinnedFirst
        List(filtered, selection: $selectedClippings) { clipping in
            HStack {
                ClippingRow(clipping: clipping)
                Spacer()
                Button("Restore") {
                    clipping.restore()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .handlesClippingRowClicks(clipping, selection: $selectedClippings)
            .tag(clipping)
            .contextMenu {
                clippingContextMenuContent(
                    for: clipping,
                    clipboardService: clipboardService,
                    modelContext: modelContext,
                    inTrash: true,
                    availableLists: availableLists,
                    onRequestNewList: onRequestNewList
                )
                multiSelectMenuContent(
                    clickedRow: clipping,
                    selection: selectedClippings,
                    modelContext: modelContext,
                    inTrash: true
                )
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .modifier(MainWindowSelectionScrollAnchor(items: filtered, selection: $selectedClippings))
        .onDeleteCommand {
            for c in selectedClippings { c.hardDelete(in: modelContext) }
            selectedClippings.removeAll()
        }
        .background {
            permanentDeleteShortcut(selected: selectedClippings, modelContext: modelContext)
            selectAllShortcut(items: filtered, selection: $selectedClippings)
        }
        .toolbar {
            ToolbarItem(placement: .destructiveAction) {
                Button("Empty Trash", role: .destructive) {
                    for clip in clippings { clip.hardDelete(in: modelContext) }
                }
                .disabled(clippings.isEmpty)
            }
        }
        .overlay {
            if filtered.isEmpty {
                ContentUnavailableView("Trash is Empty", systemImage: "trash")
            }
        }
    }
}

// MARK: - List-specific

private struct ListClippingsList: View {
    let list: ClipList
    let searchText: String
    let filterKind: ContentKind?
    @Binding var selectedClippings: Set<Clipping>
    let onRequestNewList: (Clipping) -> Void
    @Environment(\.modelContext) private var modelContext
    @Environment(ClipboardService.self) private var clipboardService

    @Query private var clippings: [Clipping]
    @Query(sort: \ClipList.sortOrder) private var availableLists: [ClipList]

    init(
        list: ClipList,
        searchText: String,
        filterKind: ContentKind?,
        selectedClippings: Binding<Set<Clipping>>,
        onRequestNewList: @escaping (Clipping) -> Void
    ) {
        self.list = list
        self.searchText = searchText
        self.filterKind = filterKind
        self._selectedClippings = selectedClippings
        self.onRequestNewList = onRequestNewList

        let listID = list.listID
        _clippings = Query(
            filter: #Predicate<Clipping> {
                $0.deleteDate == nil && $0.list?.listID == listID
            },
            sort: [SortDescriptor(\Clipping.addDate, order: .reverse)]
        )
    }

    var body: some View {
        let searched = searchText.isEmpty ? clippings : clippings.filter {
            $0.text?.localizedCaseInsensitiveContains(searchText) == true
        }
        let filtered = searched.matchingContentKind(filterKind).pinnedFirst
        List(filtered, selection: $selectedClippings) { clipping in
            ClippingRow(clipping: clipping)
                .handlesClippingRowClicks(clipping, selection: $selectedClippings)
                .tag(clipping)
                .contextMenu {
                    clippingContextMenuContent(
                        for: clipping,
                        clipboardService: clipboardService,
                        modelContext: modelContext,
                        inTrash: false,
                        availableLists: availableLists,
                        onRequestNewList: onRequestNewList
                    )
                    multiSelectMenuContent(
                        clickedRow: clipping,
                        selection: selectedClippings,
                        modelContext: modelContext,
                        inTrash: false
                    )
                }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .modifier(MainWindowSelectionScrollAnchor(items: filtered, selection: $selectedClippings))
        .onDeleteCommand {
            for c in selectedClippings { c.moveToTrash() }
            selectedClippings.removeAll()
        }
        .background {
            permanentDeleteShortcut(selected: selectedClippings, modelContext: modelContext)
            selectAllShortcut(items: filtered, selection: $selectedClippings)
        }
        .overlay {
            if filtered.isEmpty {
                ContentUnavailableView("Empty List", systemImage: "folder",
                    description: Text("Drag clippings here to organize them"))
            }
        }
    }
}

// MARK: - Context menu

/// Writes `clipping` to the general pasteboard. Mirrors `PopoverView.copyToClipboard(_:)`
/// minus the popover-local bookkeeping (selectedIndex/searchResults reset, `closePopover`).
@MainActor
private func copyClippingToPasteboard(
    _ clipping: Clipping,
    clipboardService: ClipboardService
) {
    // Blob fields go through ephemeral contexts so the bytes don't pin in
    // the main window's mainContext row cache after the pasteboard write.
    let id = clipping.clippingID
    let imageData = clipping.hasImage
        ? ClipboardService.readBlob(
           in: SharedData.container, clippingID: id, key: \Clipping.imageData
        )
        : nil
    let richTextData = clipping.hasRichText
        ? ClipboardService.readBlob(
           in: SharedData.container, clippingID: id, key: \Clipping.richTextData
        )
        : nil
    let htmlData = clipping.hasHTML
        ? ClipboardService.readBlob(
           in: SharedData.container, clippingID: id, key: \Clipping.htmlData
        )
        : nil

    clipboardService.writeToPasteboard { pasteboard in
        if let text = clipping.text { pasteboard.setString(text, forType: .string) }
        if let url = clipping.url { pasteboard.setString(url, forType: .URL) }
        if let imageData,
           let pngData = ClipboardService.pngDataForPasteboard(imageData) {
            pasteboard.setData(pngData, forType: .png)
        }
        if let richTextData {
            pasteboard.setData(richTextData, forType: clipping.richTextPasteboardType)
        }
        if let htmlData {
            pasteboard.setData(htmlData, forType: .html)
        }
    }
    clipping.markUsed()
}

/// Context-menu items shared across the four main-window list views. Keyboard shortcuts
/// attached to the Buttons fire from the list even when the menu is closed, as long as
/// the List holds focus (which `List(selection:)` claims on row click).
@MainActor
@ViewBuilder
private func clippingContextMenuContent(
    for clipping: Clipping,
    clipboardService: ClipboardService,
    modelContext: ModelContext,
    inTrash: Bool,
    availableLists: [ClipList],
    onRequestNewList: @escaping (Clipping) -> Void
) -> some View {
    Button("Copy") {
        copyClippingToPasteboard(clipping, clipboardService: clipboardService)
    }
    if let text = clipping.text, !text.isEmpty {
        Button("Copy as Plain Text") {
            clipboardService.writeToPasteboard { pasteboard in
                pasteboard.setString(text, forType: .string)
            }
            clipping.markUsed()
        }
    }
    // Gate on `hasRichText` only — the actual blob is read on click via
    // an ephemeral context so the bytes don't pin in the mainContext row
    // cache just because the menu was instantiated.
    if clipping.hasRichText {
        Button("Copy as Rich Text") {
            guard let rtf = ClipboardService.readBlob(
                in: SharedData.container,
                clippingID: clipping.clippingID,
                key: \Clipping.richTextData
            ) else { return }
            clipboardService.writeToPasteboard { pasteboard in
                pasteboard.setData(rtf, forType: clipping.richTextPasteboardType)
            }
            clipping.markUsed()
        }
    }
    if clipping.hasHTML {
        Button("Copy as HTML") {
            guard let html = ClipboardService.readBlob(
                in: SharedData.container,
                clippingID: clipping.clippingID,
                key: \Clipping.htmlData
            ) else { return }
            clipboardService.writeToPasteboard { pasteboard in
                pasteboard.setData(html, forType: .html)
            }
            clipping.markUsed()
        }
    }
    if let openTitle = ClippingExternalOpenSupport.actionTitle(for: clipping) {
        Divider()
        Button(openTitle) {
            _ = ClippingExternalOpenSupport.open(clipping, in: SharedData.container)
        }
    }
    Divider()
    Button(clipping.isFavorite ? "Unfavorite" : "Favorite") {
        clipping.isFavorite.toggle()
        clipping.persist()
    }
    Button(clipping.isPinned ? "Unpin" : "Pin") {
        clipping.isPinned.toggle()
        clipping.persist()
    }
    // Parity with the popover row's COP-99 list-picker icon. Trash rows
    // skip the submenu — assigning a trashed clipping to a list would
    // lift it out of trash silently, surprising the user.
    if !inTrash {
        Menu("Add to List") {
            Button {
                onRequestNewList(clipping)
            } label: {
                Label("New List…", systemImage: "folder.badge.plus")
            }
            if !availableLists.isEmpty {
                Divider()
                ForEach(availableLists) { list in
                    Button {
                        clipping.list = list
                        clipping.persist()
                    } label: {
                        HStack {
                            Text(list.name)
                            if clipping.list?.listID == list.listID {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
            if clipping.list != nil {
                Divider()
                Button(role: .destructive) {
                    clipping.list = nil
                    clipping.persist()
                } label: {
                    Label("Remove from List", systemImage: "folder.badge.minus")
                }
            }
        }
    }
    Divider()
    if inTrash {
        Button("Restore") { clipping.restore() }
        Button("Delete Permanently", role: .destructive) {
            clipping.hardDelete(in: modelContext)
        }
    } else {
        Button("Move to Trash", role: .destructive) { clipping.moveToTrash() }
        Button("Delete Permanently", role: .destructive) {
            clipping.hardDelete(in: modelContext)
        }
    }
}

/// Extra menu items that only appear when the user has a multi-
/// selection and right-clicks on one of the selected rows. Lets you
/// right-click any row in a ⌘/⇧-selected set to trash / delete the
/// whole set in one go, matching Finder / Mail semantics.
@MainActor
@ViewBuilder
private func multiSelectMenuContent(
    clickedRow: Clipping,
    selection: Set<Clipping>,
    modelContext: ModelContext,
    inTrash: Bool
) -> some View {
    if selection.count > 1, selection.contains(clickedRow) {
        Divider()
        // Single bulk action per Finder/Mail conventions:
        // - In Trash view: permanent delete (the only valid destructive
        //   action on already-trashed rows).
        // - Elsewhere: move-to-trash (the ⌫ standard; hard delete stays
        //   reserved for individual rows via ⌃⌫ or per-row context menu).
        //
        // Snapshot selection into an Array first so the @Query re-fetch
        // after the first mutation can't shrink the set mid-loop. For
        // hard-delete, capture clippingIDs before ctx.delete() since the
        // model reference becomes invalid after.
        if inTrash {
            Button("Delete \(selection.count) Clippings", role: .destructive) {
                let items = Array(selection)
                let ids = items.map(\.clippingID)
                for c in items { modelContext.delete(c) }
                try? modelContext.save()
                for id in ids {
                    CopiedSyncEngine.shared.enqueueDelete(
                        recordID: CopiedSyncEngine.clippingRecordID(id)
                    )
                }
            }
        } else {
            Button("Delete \(selection.count) Clippings", role: .destructive) {
                let items = Array(selection)
                let now = Date()
                for c in items {
                    c.deleteDate = now
                    c.modifiedDate = now
                }
                try? modelContext.save()
                for c in items {
                    CopiedSyncEngine.shared.enqueueChange(
                        recordID: CopiedSyncEngine.clippingRecordID(c.clippingID)
                    )
                }
            }
        }
    }
}

/// Hidden focusable button that claims the ⌃⌫ shortcut for the List it's backgrounded on.
/// `.onDeleteCommand` on the List handles plain ⌫; this covers the ⌃⌫ variant (permanent delete).
@MainActor
@ViewBuilder
private func permanentDeleteShortcut(
    selected: Set<Clipping>,
    modelContext: ModelContext
) -> some View {
    Button("") {
        for c in selected { c.hardDelete(in: modelContext) }
    }
    .keyboardShortcut(.delete, modifiers: .control)
    .frame(width: 0, height: 0)
    .opacity(0)
    .accessibilityHidden(true)
    .disabled(selected.isEmpty)
}

/// Hidden focusable button that claims ⌘A and selects every visible
/// row. SwiftUI's `List(selection:)` with `Set<Element>` does NOT
/// implement ⌘A natively (unlike AppKit's NSTableView), so we inject
/// it with a zero-size button whose keyboardShortcut is picked up by
/// the responder chain. Placed inside each list's `.background { ... }`.
@MainActor
@ViewBuilder
private func selectAllShortcut(
    items: [Clipping],
    selection: Binding<Set<Clipping>>
) -> some View {
    Button("") {
        selection.wrappedValue = Set(items)
    }
    .keyboardShortcut("a", modifiers: .command)
    .frame(width: 0, height: 0)
    .opacity(0)
    .accessibilityHidden(true)
    .disabled(items.isEmpty)
}

private extension View {
    func handlesClippingRowClicks(
        _ clipping: Clipping,
        selection: Binding<Set<Clipping>>
    ) -> some View {
        contentShape(Rectangle())
            .onTapGesture(count: 2) {
                selection.wrappedValue = [clipping]
                _ = ClippingExternalOpenSupport.open(clipping, in: SharedData.container)
            }
            .onTapGesture {
                if NSEvent.modifierFlags.contains(.command) {
                    if selection.wrappedValue.contains(clipping) {
                        selection.wrappedValue.remove(clipping)
                    } else {
                        selection.wrappedValue.insert(clipping)
                    }
                } else {
                    selection.wrappedValue = [clipping]
                }
            }
    }
}

// MARK: - Color Helper

extension Color {
    init(hex: Int) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}
