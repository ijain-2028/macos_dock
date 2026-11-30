import AppKit
import DockCore
import SwiftUI
import UniformTypeIdentifiers

/// Result of reading a config to import, shown in the preview sheet before anything is applied.
struct ImportSession: Identifiable {
    let id = UUID()
    let source: String
    var config: DockConfig?
    var decodeError: String?
    var issues: [ValidationIssue] = []

    var errors: [ValidationIssue] { issues.filter { $0.severity == .error } }
    var warnings: [ValidationIssue] { issues.filter { $0.severity == .warning } }
    var canApply: Bool { config != nil && errors.isEmpty }

    /// decode (accepting Markdown-wrapped JSON) → migrate → validate against this Mac.
    static func from(text: String, source: String) -> ImportSession {
        do {
            let config = try ConfigCodec.decode(text: text)
            return ImportSession(source: source, config: config, issues: ConfigValidator.validate(config, environment: .live))
        } catch {
            return ImportSession(source: source, decodeError: ConfigCodec.describe(error))
        }
    }
}

struct AgentSettings: View {
    @Environment(AppModel.self) private var model
    @State private var session: ImportSession?
    @State private var toast: String?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Design your dock with an AI agent", systemImage: "sparkles").font(.title3.bold())
                    StepRow(n: 1, text: "Download the Agent Kit. It has the instructions, schema, examples, your installed apps and your current config.")
                    StepRow(n: 2, text: "Give it to any agent (Claude, ChatGPT…) and describe the dock you want.")
                    StepRow(n: 3, text: "Import the agent's reply below. You'll see a preview, and your current config is backed up first.")
                }
                .padding(.vertical, 6)
            }
            Section("1 · Agent Kit") {
                HStack {
                    Button { saveAgentKit() } label: { Label("Download Agent Kit…", systemImage: "arrow.down.doc.fill") }
                        .buttonStyle(.borderedProminent)
                    Button { copyAgentKit() } label: { Label("Copy to Clipboard", systemImage: "doc.on.clipboard") }
                    Spacer()
                    Button("Save JSON Schema…") { saveSchema() }.buttonStyle(.link)
                }
            }
            Section("3 · Import") {
                HStack {
                    Button { importFromFile() } label: { Label("Import Config File…", systemImage: "square.and.arrow.down") }
                        .buttonStyle(.borderedProminent)
                    Button { importFromClipboard() } label: { Label("Paste Agent Reply", systemImage: "doc.on.clipboard.fill") }
                }
                Text("Accepts a .json file, or the agent's whole reply (.md or .txt). The JSON block is found automatically.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Export") {
                HStack {
                    Button("Export Current Config…") { exportConfig() }
                    Button("Open Examples") { showExamples() }
                }
            }
            if let toast {
                Section { Label(toast, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $session) { s in
            ImportPreviewView(session: s) { mode in
                if let config = s.config { model.applyImport(config, mode: mode) }
                session = nil
                flash("Imported from \(s.source)")
            } onCancel: { session = nil }
            .environment(model)
        }
    }

    // MARK: Actions

    private func kitText() -> String {
        AgentKit.makeDocument(current: model.config, installedApps: InstalledApps.scan())
    }

    private func saveAgentKit() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "GlassDock-Agent-Kit.md"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try kitText().write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            flash("Agent Kit saved")
        } catch {
            flash("Couldn't save: \(error.localizedDescription)")
        }
    }

    private func copyAgentKit() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(kitText(), forType: .string)
        flash("Agent Kit copied. Paste it into your agent, then describe your dock.")
    }

    private func saveSchema() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "dock-config.schema.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? Embedded.schemaJSON.write(to: url, atomically: true, encoding: .utf8)
    }

    private func importFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText, UTType(filenameExtension: "md") ?? .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            session = ImportSession(source: url.lastPathComponent, decodeError: "Couldn't read the file as text.")
            return
        }
        session = .from(text: text, source: url.lastPathComponent)
    }

    private func importFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            session = ImportSession(source: "clipboard", decodeError: "The clipboard is empty. Copy the agent's reply first.")
            return
        }
        session = .from(text: text, source: "clipboard")
    }

    private func exportConfig() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "glassdock-config.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? ConfigCodec.encode(model.config) else { return }
        try? data.write(to: url)
        flash("Exported \(url.lastPathComponent)")
    }

    private func showExamples() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("GlassDock Examples", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for e in Embedded.examples { try? e.json.write(to: dir.appendingPathComponent(e.name), atomically: true, encoding: .utf8) }
        NSWorkspace.shared.open(dir)
    }

    private func flash(_ message: String) {
        withAnimation { toast = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { withAnimation { if toast == message { toast = nil } } }
    }
}

private struct StepRow: View {
    let n: Int
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.system(size: 12, weight: .bold))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor.opacity(0.25)))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Shows what an import will do before applying it.
struct ImportPreviewView: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let onApply: (ImportMode) -> Void
    let onCancel: () -> Void
    @State private var mode: ImportMode = .replaceAll

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import from \(session.source)").font(.title2.bold())

            if let error = session.decodeError {
                Label(error, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                Text("Tip: send this error back to your agent and ask it to fix the config.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let incoming = session.config {
                Picker("How to apply", selection: $mode) {
                    ForEach(ImportMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                GroupBox("Changes") {
                    let merged = ConfigMerge.apply(incoming, to: model.config, mode: mode)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(ConfigDiff.summarize(from: model.config, to: merged), id: \.self) { line in
                            Text(line)
                                .font(.system(.callout, design: .monospaced))
                                .foregroundStyle(line.hasPrefix("+") ? .green : line.hasPrefix("-") ? .red : .primary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox("Incoming profiles") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(incoming.profiles) { p in
                            HStack(spacing: 8) {
                                Image(systemName: p.symbol).foregroundStyle(p.effectiveTint ?? .accentColor).frame(width: 20)
                                Text(p.name).bold()
                                ScrollView(.horizontal) {
                                    HStack(spacing: 4) {
                                        ForEach(p.items) { item in miniIcon(item) }
                                    }
                                }
                                .scrollIndicators(.never)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !session.issues.isEmpty {
                    GroupBox("\(session.errors.count) errors · \(session.warnings.count) warnings") {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(session.issues) { issue in
                                    Label {
                                        Text("\(issue.path): \(issue.message)").font(.callout).textSelection(.enabled)
                                    } icon: {
                                        Image(systemName: issue.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                            .foregroundStyle(issue.severity == .error ? .red : .orange)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 160)
                    }
                }
            }

            HStack {
                Text("A backup of your current config is saved before applying.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button("Apply") { onApply(mode) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!session.canApply)
            }
        }
        .padding(22)
        .frame(width: 620)
    }

    @ViewBuilder private func miniIcon(_ item: DockItem) -> some View {
        switch item.content {
        case .app(let a): Image(nsImage: IconCache.icon(bundleId: a.bundleId)).resizable().frame(width: 22, height: 22)
        case .folder(let f): Image(nsImage: IconCache.icon(path: f.expandedPath)).resizable().frame(width: 22, height: 22)
        case .widget(let w): Image(systemName: ItemRow.widgetSymbol(w.kind)).frame(width: 22, height: 22)
        case .url(let l): Image(systemName: l.symbol ?? "globe").frame(width: 22, height: 22)
        case .separator: Divider().frame(height: 18)
        case .trash: Image(systemName: "trash").frame(width: 22, height: 22)
        case .profileSwitcher: Image(systemName: "square.stack.3d.up.fill").frame(width: 22, height: 22)
        case .spacer, .runningApps: Color.clear.frame(width: 8, height: 22)
        }
    }
}
