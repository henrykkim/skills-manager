import AppKit
import SwiftUI
import SkillsManagerCore

/// What's inside the Install drop-down. The heading and paste box stay at the
/// top in every state; what's under them changes, and the buttons follow
/// directly below. `InstallPopoverController` sizes the panel to fit.
struct InstallPanel: View {
    @Bindable var model: InstallSheetModel
    let room: InstallPanelRoom
    let onHeight: (CGFloat) -> Void
    let onClose: () -> Void

    @State private var contentHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0
    @State private var listHeight: CGFloat = 0
    @State private var listLimit = InstallPanelSizing.defaultListHeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var contentRoom: CGFloat { room.maximumHeight - footerHeight }

    var body: some View {
        VStack(spacing: 0) {
            // Clips at the panel's bottom edge while it glides, and scrolls
            // only if everything can't fit on screen.
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("Install a Skill or Plugin")
                        .font(.detailTitle)
                        .accessibilityAddTraits(.isHeader)
                    pasteField
                    if model.phase != .idle {
                        content
                            .id(model.phase.stage)
                            .transition(reduceMotion ? .identity : .opacity.animation(.smooth(duration: 0.2)))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.top, .horizontal], Spacing.xl)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0; fit() }
            }
            .scrollDisabled(contentHeight <= contentRoom + 0.5)
            .scrollBounceBehavior(.basedOnSize)

            footer
                .padding(.horizontal, Spacing.xl)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.xl)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0; fit() }
        }
        .frame(width: InstallPopoverController.width)
        .onChange(of: room.maximumHeight) { fit() }
        .onChange(of: model.phase) { _, phase in announce(phase) }
    }

    private func fit() {
        guard contentHeight > 0, footerHeight > 0 else { return }
        listLimit = InstallPanelSizing.listLimit(
            limit: listLimit, listHeight: model.phase.showsList ? listHeight : 0,
            contentHeight: contentHeight, room: contentRoom)
        onHeight(min(room.maximumHeight, contentHeight + footerHeight))
    }

    /// What changed, for VoiceOver: focus stays in the paste box, so nothing
    /// else would say that a preview appeared or an install finished.
    private func announce(_ phase: InstallSheetModel.Phase) {
        let message: String? = switch phase {
        case .idle, .looking: nil
        case .preview(let p):
            p.skills.isEmpty ? "Found \(p.title)." : "Found \(p.title), \(p.skills.count) \(p.skills.count == 1 ? "skill" : "skills")."
        case .unrecognized(let sentence): sentence
        case .installing(let step): step
        case .success: "Installed."
        case .failure(let message, _): message
        }
        if let message { AccessibilityNotification.Announcement(message).post() }
    }

    private var pasteField: some View {
        PasteField(text: $model.text, isLocked: model.isFieldLocked, label: "Paste a link or install command")
            .frame(height: 48)
            .overlay(alignment: .topLeading) {
                if model.text.isEmpty {
                    Text("Paste a GitHub link, a skills.sh link, or an install command")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(Spacing.md)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .looking:
            HStack(spacing: Spacing.sm) { ProgressView().controlSize(.small); Text("Looking…").foregroundStyle(.secondary) }
                .accessibilityElement(children: .combine)
        case .unrecognized(let sentence):
            warning(sentence)
        case .preview(let preview):
            previewView(preview)
        case .installing(let step):
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if let preview = model.lastPreview { titleRow(preview) }
                ProgressView().progressViewStyle(.linear)
                Text(step).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        case .success(_, let installed):
            successView(installed)
        case .failure(let message, let log):
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if let preview = model.lastPreview { titleRow(preview) }
                warning(message)
                DisclosureGroup("Show Details") {
                    ScrollView { Text(log).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 160)
                }
                .font(.callout)
            }
        }
    }

    private func warning(_ sentence: String) -> some View {
        Label(sentence, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: preview

    private func previewView(_ p: InstallPreview) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            titleRow(p)
            if let summary = p.summary { Text(summary).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let note = p.marketplaceNote { Text(note).font(.callout).foregroundStyle(.secondary) }
            if p.isPluginInstalled { Text("Already installed").font(.callout).foregroundStyle(.secondary) }
            if let missing = model.missingTool { Label(missing, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary) }

            if !p.skills.isEmpty {
                HStack {
                    Text("Skills it will add").textCase(.uppercase).tracking(0.4).font(.cardLabel).foregroundStyle(.secondary)
                    Spacer()
                    Button(model.allSelected ? "Deselect All" : "Select All") {
                        if model.allSelected { model.deselectAll() } else { model.selectAll() }
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                    .disabled(model.selectableFolders.isEmpty)
                }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(p.skills) { skill in
                            skillRow(skill)
                            if skill.id != p.skills.last?.id { Divider() }
                        }
                    }
                }
                .frame(maxHeight: listLimit)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0; fit() }
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.quaternary))
            }

            DisclosureGroup("Command") {
                ForEach(model.plannedCommands, id: \.self) { cmd in
                    Text(cmd)
                        .font(.invocation)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.callout)
        }
    }

    private func titleRow(_ p: InstallPreview) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text(p.title).font(.headline).lineLimit(1).truncationMode(.tail)
            KindBadge(text: p.kind == .plugin ? "Claude Code plugin" : "Skill repository", tint: p.kind == .plugin ? .purple : .gray)
            if let author = p.authorName {
                if let url = p.authorURL { SourceLink(label: author, url: url).lineLimit(1) } else { Text(author).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }

    private func skillRow(_ skill: PreviewSkill) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            // The Toggle's label is the whole VStack below, so clicking or
            // tapping anywhere on the row — name, invocation, or summary —
            // toggles selection, not just the checkbox glyph.
            Toggle(isOn: Binding(
                get: { model.selected.contains(skill.folder) },
                set: { on in if on { model.selected.insert(skill.folder) } else { model.selected.remove(skill.folder) } }
            )) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack(spacing: Spacing.sm) {
                        Text(skill.name).lineLimit(1).truncationMode(.tail)
                        Text(skill.invocation).font(.metadata).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                        if skill.isInstalled { Text("Already installed").font(.metadata).foregroundStyle(.tertiary) }
                        if !skill.isValid { Text("Has a formatting problem").font(.metadata).foregroundStyle(.tertiary) }
                    }
                    if let summary = skill.summary { Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
            }
            .toggleStyle(.checkbox)
            .disabled(!skill.isValid)
            .accessibilityLabel(accessibilityLabel(for: skill))
            DisclosureGroup("View Skill Text") {
                ScrollView { Text(skill.body).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 160)
            }
            .font(.caption)
            .padding(.leading, Spacing.lg + Spacing.xs)
        }
        .padding(Spacing.sm)
        .contentShape(Rectangle())
    }

    /// One combined announcement per row so VoiceOver reads a skill's name,
    /// invocation, and status together instead of as separate stops.
    private func accessibilityLabel(for skill: PreviewSkill) -> String {
        var parts = [skill.name, skill.invocation]
        if skill.isInstalled { parts.append("Already installed") }
        if !skill.isValid { parts.append("Has a formatting problem, can't be selected") }
        if let summary = skill.summary { parts.append(summary) }
        return parts.joined(separator: ". ")
    }

    // MARK: success

    private func successView(_ installed: [PreviewSkill]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Label { Text("Installed") } icon: { Image(systemName: "checkmark.circle").foregroundStyle(.green) }
                .font(.headline)
            if installed.isEmpty {
                Text("Restart Claude Code to load the plugin.").foregroundStyle(.secondary)
            } else {
                Text("Type any of these in Claude Code:").foregroundStyle(.secondary)
                // A repository can add dozens; scroll them like the preview does.
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        ForEach(installed) { skill in InvocationChip(invocation: skill.invocation) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: listLimit)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0; fit() }
                HStack(spacing: Spacing.sm) {
                    Text("Saved in your skills folder").font(.caption).foregroundStyle(.secondary)
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([ClaudePaths().personalSkillsDir])
                    }.buttonStyle(.link).font(.caption)
                }
            }
        }
    }

    // MARK: footer

    private var footer: some View {
        HStack {
            Spacer()
            switch model.phase {
            case .success:
                Button("Done") { onClose() }.keyboardShortcut(.defaultAction)
            case .failure:
                Button("Cancel") { onClose() }.keyboardShortcut(.cancelAction)
                Button("Try Again") { model.retry() }.keyboardShortcut(.defaultAction)
            case .installing:
                Button("Cancel") {}.disabled(true)
                    .accessibilityHint("Installing — please wait")
            default:
                Button("Cancel") { onClose() }.keyboardShortcut(.cancelAction)
                Button("Install") { Task { await model.install() } }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .help("Install (⌘↩)")
                    .disabled(!model.canInstall)
            }
        }
    }
}
