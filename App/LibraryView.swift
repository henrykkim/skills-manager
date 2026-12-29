import AppKit
import SwiftUI
import UniformTypeIdentifiers
import SkillsManagerCore

enum LibrarySelection: Hashable {
    case entry(String)    // SkillEntry.id
    case plugin(String)   // PluginEntry.id
    case skill(String)    // Skill.id — a skill inside a plugin
    case note(String)     // NoteFile.id
    case needsAttention
}

struct LibraryView: View {
    @Environment(InventoryStore.self) private var store
    @Environment(UsageStore.self) private var usage
    @Environment(SourceUpdatesModel.self) private var sourceUpdates
    @State private var selection: LibrarySelection?
    @State private var searchText = ""
    @State private var expandedPlugins: Set<String> = []
    @State private var builtInExpanded = false
    @State private var expandedNotes: Set<String> = []
    @State private var addFolderMessage: String?
    @State private var showInstall = false
    /// Bumped when ⌘N is pressed while the panel is already open.
    @State private var installFocusRequest = 0
    @State private var dismissedAccessNote = false
    @State private var showRecommendations = false
    @State private var recommendationsModel: RecommendationsModel?
    @State private var installModel = InstallSheetModel(
        paths: ClaudePaths(), github: URLSessionGitHubClient(),
        guesser: FoundationModelsGuesser.isAvailable ? FoundationModelsGuesser() : NoopGuesser(),
        runner: ShellCommandRunner())

    var body: some View {
        // Always-visible sidebar with a hard floor: `navigationSplitViewColumnWidth(min:)`
        // alone isn't honoured on macOS 26/27, and a sidebar narrower than its
        // toolbar content sweeps the title and sort menus into the » overflow.
        // With the sidebar toggle removed, a collapsed sidebar has no way back.
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebar
                .frame(minWidth: 340)
                .navigationSplitViewColumnWidth(min: 340, ideal: 360)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detailView
        }
        .onChange(of: store.scope) { _, _ in
            guard let selection else { return }
            switch selection {
            case .entry(let id):
                if let entry = (library.skills + library.builtIn).first(where: { $0.id == id }),
                   !store.scope.contains(entry) {
                    self.selection = nil
                }
            case .plugin(let id):
                if let entry = library.plugins.first(where: { $0.id == id }),
                   !store.scope.contains(entry) {
                    self.selection = nil
                }
            case .skill(let id):
                if let parent = library.plugins.first(where: { $0.plugin.skills.contains { $0.id == id } }),
                   !store.scope.contains(parent) {
                    self.selection = nil
                }
            case .note, .needsAttention:
                break
            }
        }
        .searchable(text: $searchText, placement: .sidebar, prompt: "Search skills, commands, and projects")
        .navigationTitle("Skills Manager")
        .toolbar {
            sourceUpdatesToolbarItem
            ToolbarItem {
                Button { toggleInstall() } label: { Label("Install", systemImage: "plus") }
                    .help("Install a skill or plugin from a link or command")
            }
        }
        // One sheet modifier: two on the same view can't present at once, so
        // ⌘N during the first-run note would silently do nothing.
        .sheet(item: activeSheet) { sheet in
            switch sheet {
            case .projectAccess:
                ProjectAccessSheet(
                    onContinue: { store.acknowledgeProjectAccess() },
                    onLater: { dismissedAccessNote = true })
            case .recommendations:
                if let recommendationsModel {
                    RecommendationsSheet(model: recommendationsModel) { closeRecommendations() }
                }
            }
        }
        .installPopover(isPresented: $showInstall, focusRequest: installFocusRequest, model: installModel)
        .onReceive(NotificationCenter.default.publisher(for: .showInstallSheet)) { _ in openInstall() }
        .onAppear {
            if recommendationsModel == nil, !store.recommendations.isEmpty {
                recommendationsModel = RecommendationsModel(catalog: store.recommendations, paths: ClaudePaths(),
                                                            github: URLSessionGitHubClient(), runner: ShellCommandRunner())
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showRecommendations)) { _ in showRecommendations = true }
        .onDrop(of: [.url, .plainText], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            if provider.canLoadObject(ofClass: NSURL.self) {
                _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                    guard let url = (object as? NSURL)?.absoluteString else { return }
                    Task { @MainActor in installModel.accept(url); openInstall() }
                }
                return true
            }
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let s = object as? String else { return }
                Task { @MainActor in installModel.accept(s); openInstall() }
            }
            return true
        }
    }

    /// The "What's new" bell, present only while there is something new so
    /// the toolbar is unchanged otherwise. Kept out of the main `.toolbar`
    /// builder: the conditional there pushed the type-checker over its limit.
    @ToolbarContentBuilder
    private var sourceUpdatesToolbarItem: some ToolbarContent {
        if sourceUpdates.isVisible {
            ToolbarItem { SourceUpdatesButton() }
        }
    }

    private enum ActiveSheet: Identifiable {
        case projectAccess, recommendations
        var id: Self { self }
    }

    /// Nothing while the Install panel is open, so the two never stack; a
    /// hidden sheet returns when it closes. Then the first-run access note, then
    /// the Recommended sheet (first launch, or File → Recommended…).
    private var activeSheet: Binding<ActiveSheet?> {
        Binding(
            get: {
                if showInstall { return nil }
                if store.needsProjectAccessNote && !dismissedAccessNote { return .projectAccess }
                if showRecommendations || store.needsRecommendations { return .recommendations }
                return nil
            },
            set: { newValue in
                // Hidden for the Install panel, not dismissed.
                guard newValue == nil, !showInstall else { return }
                if store.needsProjectAccessNote && !dismissedAccessNote { dismissedAccessNote = true }
                else { closeRecommendations() }
            })
    }

    private func openInstall() {
        showInstall = true
        installFocusRequest += 1
    }

    /// The + button closes the panel too, keeping what was pasted. It stays
    /// open during an install, and a finished one starts fresh next time.
    private func toggleInstall() {
        guard showInstall else { openInstall(); return }
        guard !installModel.isInstalling else { return }
        if case .success = installModel.phase { installModel.reset() }
        showInstall = false
    }

    private func closeRecommendations() {
        // A running install must finish; the sheet has no dismiss control then.
        if recommendationsModel?.isInstalling == true { return }
        showRecommendations = false
        recommendationsModel?.reset()
        store.dismissRecommendations()
    }

    private var sidebar: some View {
        let skillList = skillListModel
        let pluginList = pluginListModel
        return List(selection: $selection) {
            if !pluginList.entries.isEmpty {
                Section("Plugins") {
                    // Expandable (spec §5.1): bundled skills are selectable rows
                    // so each gets its full cheat sheet, not just a chip.
                    ForEach(pluginList.entries) { entry in
                        if pluginList.dividerID == entry.id {
                            Divider()
                                .listRowSeparator(.hidden)
                                .selectionDisabled()
                        }
                        // While searching: always expanded so the matching bundled
                        // skill/command is visible; manual toggling is suspended.
                        // When search clears: manual expansion state is restored.
                        DisclosureGroup(isExpanded: Binding(
                            get: { !searchText.isEmpty || expandedPlugins.contains(entry.id) },
                            set: { newValue in
                                guard searchText.isEmpty else { return }
                                if newValue { expandedPlugins.insert(entry.id) } else { expandedPlugins.remove(entry.id) }
                            }
                        )) {
                            ForEach(entry.plugin.skills) { skill in
                                SkillRow(skill: skill).tag(LibrarySelection.skill(skill.id))
                            }
                        } label: {
                            PluginRow(entry: entry, showsUsageHint: usage.isEnabled,
                                     usage: pluginList.summaries[entry.id])
                                .tag(LibrarySelection.plugin(entry.id))
                                .contextMenu { removeAddedProjectItems(roots: projectRoots(of: entry)) }
                        }
                    }
                }
            }
            if !skillList.entries.isEmpty {
                Section("Skills") {
                    ForEach(skillList.entries) { entry in
                        if skillList.dividerID == entry.id {
                            Divider()
                                .listRowSeparator(.hidden)
                                .selectionDisabled()
                        }
                        SkillEntryRow(entry: entry, showsUsageHint: usage.isEnabled,
                                     usage: skillList.summaries[entry.id])
                            .tag(LibrarySelection.entry(entry.id))
                            .contextMenu { removeAddedProjectItems(roots: projectRoots(of: entry)) }
                    }
                }
            }
            if !filteredShared.isEmpty {
                Section("Shared Skills") {
                    ForEach(filteredShared) { skill in
                        SkillRow(skill: skill).tag(LibrarySelection.skill(skill.id))
                    }
                }
            }
            if !filteredNotes.isEmpty {
                Section("Your Notes") {
                    ForEach(filteredNotes) { folder in
                        DisclosureGroup(isExpanded: Binding(
                            get: { !searchText.isEmpty || expandedNotes.contains(folder.id) },
                            set: { if $0 { expandedNotes.insert(folder.id) } else { expandedNotes.remove(folder.id) } }
                        )) {
                            ForEach(folder.files) { file in
                                NoteRow(file: file).tag(LibrarySelection.note(file.id))
                            }
                        } label: {
                            Label(folder.name, systemImage: "folder")
                                .lineLimit(1)
                                .help(folder.url.path)
                                .contextMenu {
                                    Button("Remove from Skills Manager") { store.removeFolder(folder.url) }
                                }
                        }
                    }
                }
            }
            if !filteredBuiltIn.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: Binding(get: { !searchText.isEmpty || builtInExpanded },
                                                        set: { builtInExpanded = $0 })) {
                        ForEach(filteredBuiltIn) { entry in
                            SkillEntryRow(entry: entry).tag(LibrarySelection.entry(entry.id))
                        }
                    } label: {
                        Text("Built into Claude (\(filteredBuiltIn.count))").monospacedDigit()
                    }
                }
            }
            if !store.inventory.issues.isEmpty {
                Section {
                    Label("Needs Attention (\(store.inventory.issues.count))",
                          systemImage: "exclamationmark.triangle")
                        .tag(LibrarySelection.needsAttention)
                }
            }
            if store.scope != .everywhere, hiddenCount > 0 {
                Section {
                    HStack(spacing: Spacing.xs) {
                        Text(hiddenCount == 1 ? "1 item not available in \(scopeName)"
                                              : "\(hiddenCount) items not available in \(scopeName)")
                        Button("Show Everywhere") { store.setScope(.everywhere) }
                            .buttonStyle(.link)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
                }
            }
        }
        .overlay {
            if isEmptyLibrary {
                // Every empty state offers one way forward.
                if searchText.isEmpty {
                    ContentUnavailableView {
                        Label("No Skills Found", systemImage: "sparkles")
                    } description: {
                        Text("Nothing found in ~/.claude or ~/.agents yet.")
                    } actions: {
                        Button("Install a Skill or Plugin") { openInstall() }
                    }
                } else {
                    ContentUnavailableView {
                        Label("No Results", systemImage: "magnifyingglass")
                    } description: {
                        Text("Nothing matches “\(searchText)”.")
                    } actions: {
                        Button("Clear Search") { searchText = "" }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                Button { pickFolder() } label: {
                    Label("Add Folder…", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Whole footer strip is the hit area, not just the label.
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.sm)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Add a project Claude hasn't opened yet, or a folder of markdown notes")
            }
            .background(.bar)
        }
        .alert("Can't Add This Folder", isPresented: Binding(get: { addFolderMessage != nil },
                                                              set: { if !$0 { addFolderMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(addFolderMessage ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .showAddFolder)) { _ in pickFolder() }
        .toolbar { sidebarToolbarContent }
    }

    /// The Mail-style sidebar toolbar's content. `titleMenu` opts out of the
    /// system's per-item capsule background on macOS 26+ so it reads as a
    /// flat title, matching the owner-approved design; `sortMenu` keeps its
    /// capsule, matching Mail's own utility buttons. The flanking spacers
    /// must stay `ToolbarItem { Spacer() }`: `ToolbarSpacer(.flexible)`
    /// collapses the neighbouring menu labels to icon-only on macOS 26+,
    /// which hid the title text entirely.
    @ToolbarContentBuilder
    private var sidebarToolbarContent: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarItem(placement: .navigation) { Spacer() }
            ToolbarItem(placement: .principal) { titleMenu }
                .sharedBackgroundVisibility(.hidden)
            ToolbarItem { Spacer() }
        } else {
            ToolbarItem(placement: .navigation) { Spacer() }
            ToolbarItem(placement: .principal) { titleMenu }
            ToolbarItem { Spacer() }
        }
        ToolbarItem { sortMenu }
    }

    /// The Mail-style title control: a two-line menu label (scope name +
    /// subtitle) that also picks the scope. Sorted projects each show their
    /// own available count so switching scope previews what you'll see.
    private var titleMenu: some View {
        Menu {
            Picker("Scope", selection: Binding(get: { store.scope }, set: { store.setScope($0) })) {
                Text("Everywhere").tag(LibraryScope.everywhere)
                Divider()
                Section("Projects") {
                    ForEach(sortedProjects) { project in
                        let specific = LibraryScope.specificCount(in: library, scope: .project(root: project.root))
                        Text(specific > 0 ? "\(project.displayName)  \(specific)" : project.displayName)
                            .tag(LibraryScope.project(root: project.root))
                    }
                }
                Divider()
                Text("Cowork  \(LibraryScope.specificCount(in: library, scope: .cowork))").tag(LibraryScope.cowork)
            }
            .pickerStyle(.inline)
        } label: {
            VStack(alignment: .center, spacing: 1) {
                HStack(spacing: Spacing.xs) {
                    Text(store.scope.label(projects: store.inventory.projects)).font(.headline)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                Text(titleSubtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .menuIndicator(.hidden)
        .labelStyle(.titleAndIcon)
        .help("Choose which project's skills to show")
        .accessibilityLabel("Showing")
    }

    private var sortedProjects: [Project] {
        store.inventory.projects.sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    private var titleSubtitle: String {
        switch store.scope {
        case .everywhere:
            let skillCount = library.skills.count + library.builtIn.count
            let pluginCount = library.plugins.count
            let projectCount = store.inventory.projects.count
            return "\(skillCount) skills · \(pluginCount) plugins · \(projectCount) projects"
        case .project, .cowork:
            let available = LibraryScope.availableCount(in: library, scope: store.scope)
            let base = "\(available) available"
            guard usage.isEnabled else { return base }
            return "\(base) · sorted by \(usage.sort.label.lowercased())"
        }
    }

    /// The sidebar toolbar's trailing sort control, icon-only so it reads as
    /// chrome rather than competing with the title. Hidden until usage
    /// tracking has something to sort by.
    @ViewBuilder
    private var sortMenu: some View {
        if usage.isEnabled {
            Menu {
                Picker("Sort order", selection: Binding(get: { usage.sort }, set: { usage.sort = $0 })) {
                    ForEach(UsageSort.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                Picker("Count period", selection: Binding(get: { usage.window }, set: { usage.window = $0 })) {
                    ForEach(UsageWindow.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Sort", systemImage: "line.3.horizontal.decrease")
            }
            .labelStyle(.iconOnly)
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        panel.message = "Choose a project folder or a folder of markdown notes."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if store.addFolder(url) == .neither {
            addFolderMessage = "It has no Claude skills and no markdown files. Choose a project folder, or a folder with .md notes in it."
        }
    }

    private var projectNames: [String: String] {
        Dictionary(store.inventory.projects.map { ($0.root.path, $0.displayName) }, uniquingKeysWith: { a, _ in a })
    }

    private var isEmptyLibrary: Bool {
        filteredPlugins.isEmpty && filteredSkills.isEmpty && filteredShared.isEmpty
            && filteredNotes.isEmpty && filteredBuiltIn.isEmpty && store.inventory.issues.isEmpty
    }

    private var scopeName: String { store.scope.label(projects: store.inventory.projects) }
    private var hiddenCount: Int {
        LibraryScope.hiddenCount(in: library, sharedSkills: store.inventory.sharedSkills, scope: store.scope)
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection {
        case .entry(let id):
            if let entry = (library.skills + library.builtIn).first(where: { $0.id == id }) {
                SkillDetailView(skill: entry.skill, parentPlugin: nil, entry: entry,
                                accountLastSynced: store.inventory.accountLastSynced, projectNames: projectNames)
            } else {
                missingSelection
            }
        case .skill(let id):
            if let skill = allSkills.first(where: { $0.id == id }) {
                SkillDetailView(skill: skill, parentPlugin: parentPlugin(of: skill), entry: nil,
                                accountLastSynced: nil, projectNames: projectNames)
            } else {
                missingSelection
            }
        case .plugin(let id):
            if let entry = library.plugins.first(where: { $0.id == id }) {
                PluginDetailView(plugin: entry.plugin, entry: entry)
            } else {
                missingSelection
            }
        case .note(let id):
            if let file = store.inventory.notes.flatMap(\.files).first(where: { $0.id == id }) {
                NoteDetailView(file: file)
            } else {
                missingSelection
            }
        case .needsAttention:
            NeedsAttentionView(issues: store.inventory.issues,
                               removableFolders: Set(store.addedFolders.map(\.path)),
                               onRemove: { store.removeFolder($0) })
        case nil:
            ContentUnavailableView(
                "Select an Item",
                systemImage: "sidebar.left",
                description: Text("Choose a skill or plugin to see how to use it."))
        }
    }

    private var library: Library { store.inventory.library }

    /// Plugin sub-skills and unconnected shared skills (selected via `.skill`).
    private var allSkills: [Skill] {
        store.inventory.sharedSkills + library.plugins.flatMap(\.plugin.skills)
    }

    private func parentPlugin(of skill: Skill) -> Plugin? {
        guard case .plugin(let pluginID) = skill.source else { return nil }
        return library.plugins.first { $0.id == pluginID }?.plugin
    }

    private var missingSelection: some View {
        ContentUnavailableView(
            "Item No Longer Exists",
            systemImage: "questionmark.folder",
            description: Text("It changed on disk — pick another item."))
    }

    // MARK: Removing hand-added projects

    /// Project folders a row's copies live in.
    private func projectRoots(of entry: SkillEntry) -> [URL] {
        entry.locations.compactMap {
            if case .project(let root, _) = $0.skill.source { return root }
            return nil
        }
    }

    private func projectRoots(of entry: PluginEntry) -> [URL] {
        entry.locations.compactMap {
            if case .project(let root) = $0.plugin.scope { return root }
            return nil
        }
    }

    /// Only folders the user added by hand can be removed — the rest come
    /// from Claude's own records. Removing never touches the disk.
    @ViewBuilder
    private func removeAddedProjectItems(roots: [URL]) -> some View {
        let added = Set(store.addedFolders.map(\.path))
        let rootPaths = Set(roots.map(\.path))
        ForEach(store.inventory.projects.filter { added.contains($0.root.path) && rootPaths.contains($0.root.path) }) { project in
            Button("Remove “\(project.displayName)” from Skills Manager") { store.removeFolder(project.root) }
        }
    }

    // MARK: Filtering

    private var filteredPlugins: [PluginEntry] {
        let matching = library.plugins.filter { store.scope.contains($0) && matches($0) }
        guard usage.isEnabled else { return matching }
        return UsageSort.sortedPlugins(matching, by: usage.sort, stats: usage.stats)
    }

    private var filteredSkills: [SkillEntry] {
        let matching = library.skills.filter { store.scope.contains($0) && matches($0) }
        guard usage.isEnabled else { return matching }
        return UsageSort.sorted(matching, by: usage.sort, stats: usage.stats)
    }

    /// Precomputed once per body evaluation: the sorted entries (skills or
    /// plugins), each entry's usage summary (looked up once, not recomputed
    /// per row), and the id of the first never-used entry when both a used
    /// and a never-used group exist under one of the usage sorts — the
    /// divider renders just above it. Shared by the Skills and Plugins
    /// sections.
    private struct UsageListModel<Entry: Identifiable> where Entry.ID == String {
        let entries: [Entry]
        let summaries: [String: UsageSummary]
        let dividerID: String?
    }

    private func usageListModel<Entry: Identifiable>(
        entries: [Entry], summary: (Entry) -> UsageSummary?
    ) -> UsageListModel<Entry> where Entry.ID == String {
        guard usage.isEnabled else { return UsageListModel(entries: entries, summaries: [:], dividerID: nil) }
        var summaries: [String: UsageSummary] = [:]
        summaries.reserveCapacity(entries.count)
        for entry in entries {
            if let s = summary(entry) { summaries[entry.id] = s }
        }
        var dividerID: String?
        if usage.sort == .lastUsed || usage.sort == .mostUsed,
           let firstNeverUsedIndex = entries.firstIndex(where: { summaries[$0.id] == nil }),
           firstNeverUsedIndex > 0 {
            dividerID = entries[firstNeverUsedIndex].id
        }
        return UsageListModel(entries: entries, summaries: summaries, dividerID: dividerID)
    }

    private var skillListModel: UsageListModel<SkillEntry> {
        usageListModel(entries: filteredSkills) { usage.stats.summary(for: $0.skill) }
    }

    private var pluginListModel: UsageListModel<PluginEntry> {
        usageListModel(entries: filteredPlugins) { usage.stats.summary(forPlugin: $0.plugin) }
    }

    private var filteredBuiltIn: [SkillEntry] { library.builtIn.filter { store.scope.contains($0) && matches($0) } }
    private var filteredShared: [Skill] {
        guard store.scope.containsSharedSkill() else { return [] }
        return store.inventory.sharedSkills.filter { matches($0) }
    }
    private var filteredNotes: [NoteFolder] {
        guard !searchText.isEmpty else { return store.inventory.notes }
        let q = searchText.localizedLowercase
        return store.inventory.notes.compactMap { folder in
            let files = folder.files.filter { $0.name.localizedLowercase.contains(q) }
            if folder.name.localizedLowercase.contains(q) { return folder }
            return files.isEmpty ? nil : NoteFolder(url: folder.url, name: folder.name, files: files)
        }
    }

    private func matchesTags(_ tags: [LocationTag]) -> Bool {
        let q = searchText.localizedLowercase
        return tags.contains { $0.label.localizedLowercase.contains(q) }
    }

    private func matches(_ entry: SkillEntry) -> Bool {
        guard !searchText.isEmpty else { return true }
        return matches(entry.skill) || matchesTags(entry.tags)
    }

    private func matches(_ entry: PluginEntry) -> Bool {
        guard !searchText.isEmpty else { return true }
        return matches(entry.plugin) || matchesTags(entry.tags)
    }

    private func matches(_ skill: Skill) -> Bool {
        guard !searchText.isEmpty else { return true }
        let q = searchText.localizedLowercase
        return skill.displayName.localizedLowercase.contains(q)
            || (skill.summary?.localizedLowercase.contains(q) ?? false)
            || Invocation.string(for: skill).localizedLowercase.contains(q)
    }

    private func matches(_ plugin: Plugin) -> Bool {
        guard !searchText.isEmpty else { return true }
        let q = searchText.localizedLowercase
        return plugin.name.localizedLowercase.contains(q)
            || plugin.skills.contains { matches($0) }
            || plugin.commands.contains {
                $0.name.localizedLowercase.contains(q)
                    || ($0.summary?.localizedLowercase.contains(q) ?? false)
                    || $0.invocation.localizedLowercase.contains(q)
            }
    }
}

extension Notification.Name {
    static let showInstallSheet = Notification.Name("SkillsManager.showInstallSheet")
    static let showRecommendations = Notification.Name("SkillsManager.showRecommendations")
    static let showAddFolder = Notification.Name("SkillsManager.showAddFolder")
    static let showSourceUpdates = Notification.Name("SkillsManager.showSourceUpdates")
}
