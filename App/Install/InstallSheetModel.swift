import Foundation
import Observation
import SkillsManagerCore

/// Orchestrates paste → recognize → verify → install for the Install drop-down.
/// Every network/process step is cancellable; a newer paste always wins.
@MainActor
@Observable
final class InstallSheetModel {
    enum Phase: Equatable {
        case idle
        case looking
        case preview(InstallPreview)
        case unrecognized(String)
        case installing(step: String)
        case success(log: String, installed: [PreviewSkill])
        case failure(message: String, log: String)
    }

    var isInstalling: Bool { if case .installing = phase { true } else { false } }
    /// The paste box shows what was installed, but can't be edited, from
    /// Install until Done.
    var isFieldLocked: Bool {
        switch phase { case .installing, .success: true; default: false }
    }

    var text: String = "" { didSet { if text != oldValue { scheduleRecognition() } } }
    private(set) var phase: Phase = .idle
    var selected: Set<String> = []

    /// Folders the user could pick: valid skills in the current preview.
    var selectableFolders: [String] {
        lastPreview?.skills.filter(\.isValid).map(\.folder) ?? []
    }
    var allSelected: Bool {
        let all = selectableFolders
        return !all.isEmpty && all.allSatisfy { selected.contains($0) }
    }
    func selectAll() { selected.formUnion(selectableFolders) }
    func deselectAll() { selected.subtract(selectableFolders) }
    private(set) var missingTool: String?

    private let paths: ClaudePaths
    private let resolver: InstallResolver
    private let guesser: IntentGuesser
    private let installer: Installer
    private let runner: CommandRunner
    private var recognition: Task<Void, Never>?
    private var generation = 0
    /// The last preview shown, kept alive past a subsequent `.failure` phase
    /// so `retry()` has something to go back to (the computed `preview` is
    /// nil once `phase` moves to `.installing`/`.failure`/`.success`).
    private(set) var lastPreview: InstallPreview?

    init(paths: ClaudePaths, github: GitHubClient, guesser: IntentGuesser, runner: CommandRunner) {
        self.paths = paths
        self.resolver = InstallResolver(github: github, paths: paths)
        self.guesser = guesser
        self.installer = Installer(runner: runner)
        self.runner = runner
    }

    // MARK: recognition

    private func scheduleRecognition() {
        recognition?.cancel()
        generation += 1
        let gen = generation
        let input = text
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            phase = .idle
            missingTool = nil
            return
        }
        phase = .looking
        recognition = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled, gen == self.generation else { return }
            var intent = InstallIntentParser.parse(input)
            if case .unrecognized = intent {
                let guess = await self.guesser.guess(input)
                if case .unrecognized = guess {} else { intent = guess }
            }
            guard !Task.isCancelled, gen == self.generation else { return }
            if case .unrecognized(let diagnosis) = intent { self.phase = .unrecognized(diagnosis); return }
            do {
                let preview = try await self.resolver.resolve(intent)
                guard !Task.isCancelled, gen == self.generation else { return }
                self.selected = Set(preview.skills.filter(\.isPreselected).map(\.folder))
                self.lastPreview = preview
                self.phase = .preview(preview)
                self.missingTool = nil
                await self.checkTools(for: preview.kind, generation: gen)
            } catch let error as InstallError {
                guard gen == self.generation else { return }
                self.phase = .unrecognized(Self.sentence(for: error))
            } catch {
                guard gen == self.generation else { return }
                self.phase = .unrecognized("Couldn't reach GitHub. Check your connection.")
            }
        }
    }

    nonisolated static func sentence(for error: InstallError) -> String {
        switch error {
        case .repoNotFound: "That GitHub repository doesn't exist or is private. Check the link and try again."
        case .noSkills: "That repository doesn't contain any skills (no SKILL.md files)."
        case .rateLimited: "GitHub is rate-limiting requests from this Mac. Try again in a few minutes."
        case .network: "Couldn't reach GitHub. Check your connection."
        case .other(let s): s
        }
    }

    // MARK: preconditions

    func checkTools(for kind: PreviewKind, generation: Int? = nil) async {
        let tool = kind == .skillsRepo ? "npx" : "claude"
        let present = await ToolCheck.resolves(tool, runner: runner)
        if let generation, generation != self.generation { return }
        missingTool = present ? nil : (kind == .skillsRepo
            ? "Node.js is needed to install skills. Install it from nodejs.org, then try again."
            : "Claude Code's command-line tool wasn't found. Install Claude Code, then try again.")
    }

    // MARK: derived

    var preview: InstallPreview? { if case .preview(let p) = phase { p } else { nil } }

    var plannedCommands: [String] {
        guard let preview else { return [] }
        return installer.plan(preview, selectedFolders: orderedSelection(preview)).map { $0.joined(separator: " ") }
    }

    var canInstall: Bool {
        guard let preview, missingTool == nil else { return false }
        switch preview.kind {
        case .skillsRepo: return !selected.isEmpty
        case .plugin: return !preview.isPluginInstalled
        }
    }

    private func orderedSelection(_ preview: InstallPreview) -> [String] {
        preview.skills.map(\.folder).filter { selected.contains($0) }
    }

    // MARK: install

    func install() async {
        guard let preview, canInstall else { return }
        let folders = orderedSelection(preview)
        phase = .installing(step: preview.kind == .skillsRepo ? "Downloading skills…" : "Installing plugin…")
        switch await installer.install(preview, selectedFolders: folders) {
        case .failure(let message, let log):
            phase = .failure(message: message, log: log)
        case .success(let log):
            let installed = await waitForInstalled(preview, folders: folders)
            phase = .success(log: log, installed: installed)
        }
    }

    /// Spec §6: the cheat sheet is read from disk after install. Falls back to
    /// the predicted rows if nothing appears within 3 s.
    private func waitForInstalled(_ preview: InstallPreview, folders: [String]) async -> [PreviewSkill] {
        guard preview.kind == .skillsRepo else { return [] }
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            let present = folders.allSatisfy {
                FileManager.default.fileExists(atPath: paths.personalSkillsDir.appending(path: $0).path)
            }
            if present { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return preview.skills.filter { folders.contains($0.folder) }
    }

    func retry() { if let lastPreview { phase = .preview(lastPreview) } }

    /// A link or command dropped on the window or the panel. It replaces what's
    /// there; a running install is left alone.
    func accept(_ dropped: String) {
        guard !isInstalling else { return }
        if case .success = phase { reset() }
        text = dropped
    }

    func reset() {
        recognition?.cancel()
        generation += 1
        text = ""
        selected = []
        missingTool = nil
        lastPreview = nil
        phase = .idle
    }

    /// Cancels any in-flight recognition/resolve work without disturbing what's
    /// already on screen (unlike `reset()`, which also clears text/phase).
    /// Bumping `generation` makes any already-running closure's checks no-op.
    func cancel() {
        recognition?.cancel()
        generation += 1
    }
}

extension InstallSheetModel.Phase {
    /// Which screen this is, ignoring its details, so only a real change of
    /// screen cross-fades.
    var stage: Int {
        switch self {
        case .idle: 0
        case .looking: 1
        case .preview: 2
        case .unrecognized: 3
        case .installing: 4
        case .success: 5
        case .failure: 6
        }
    }

    var showsList: Bool {
        switch self {
        case .preview(let preview): !preview.skills.isEmpty
        case .success(_, let installed): !installed.isEmpty
        default: false
        }
    }
}
