// FH Writing Coach — shows your AI assistant's grammar corrections as story
// cards in a small floating panel, so you can practise and tick them off.
//
// Works with Claude Code and OpenAI Codex. The same binary also runs as their hook:
//   FHWritingCoach --fh-coach-claude          Claude Code Stop hook (JSON on stdin)
//   FHWritingCoach --fh-coach-codex '<json>'  Codex notify program (JSON as last argument)
//   FHWritingCoach --setup | --uninstall      connect / disconnect every installed assistant

import AppKit
import SwiftUI
import ServiceManagement
import CryptoKit
import Combine

let appName = "FH Writing Coach"
let claudeFlag = "--fh-coach-claude"
let codexFlag = "--fh-coach-codex"
let legacyMarkers = ["--grammar-coach-capture", "grammar_capture.py"]

// MARK: - Paths

let fm = FileManager.default
let home = fm.homeDirectoryForCurrentUser
let dataDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(appName)
let correctionsFile = dataDir.appendingPathComponent("corrections.jsonl")
let doneFile = dataDir.appendingPathComponent("done.json")
var exePath: String { Bundle.main.executablePath ?? "/Applications/\(appName).app/Contents/MacOS/FHWritingCoach" }

// MARK: - Model

struct Correction: Codable, Identifiable, Equatable {
    let id: String
    let ts: Int
    let original: String
    let better: String
    let tip: String
    var source: String?
}

func loadCorrections() -> [Correction] {
    guard let text = try? String(contentsOf: correctionsFile, encoding: .utf8) else { return [] }
    let dec = JSONDecoder()
    return text.split(separator: "\n").compactMap { try? dec.decode(Correction.self, from: Data($0.utf8)) }
}

// MARK: - Capturing corrections

func cleanLine(_ s: String) -> String {
    s.replacingOccurrences(of: "**", with: "")
        .replacingOccurrences(of: "`", with: "")
        .trimmingCharacters(in: .whitespaces)
        .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
        .trimmingCharacters(in: .whitespaces)
}

func firstMatch(_ pattern: String, in text: String) -> String? {
    guard let re = try? NSRegularExpression(pattern: pattern),
          let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) else { return nil }
    return String(text[r])
}

/// Pulls the "✏️ Better:" / "💡" lines out of a reply and saves them.
func saveCorrection(reply: String, original: String, sessionKey: String, source: String) {
    guard let raw = firstMatch(#"✏️\s*(?:\*\*)?\s*Better:?\s*(?:\*\*)?:?\s*(.+)"#, in: reply) else { return }
    let better = cleanLine(raw)
    guard !better.isEmpty else { return }
    let tip = firstMatch(#"💡\s*(.+)"#, in: reply).map(cleanLine) ?? ""
    let digest = Insecure.SHA1.hash(data: Data((sessionKey + better).utf8))
    let id = String(digest.map { String(format: "%02x", $0) }.joined().prefix(16))
    if loadCorrections().contains(where: { $0.id == id }) { return }

    let rec = Correction(id: id, ts: Int(Date().timeIntervalSince1970),
                         original: String(original.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600)),
                         better: better, tip: tip, source: source)
    guard var line = try? JSONEncoder().encode(rec) else { return }
    line.append(0x0A)
    try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
    if let fh = try? FileHandle(forWritingTo: correctionsFile) {
        fh.seekToEndOfFile(); fh.write(line); try? fh.close()
    } else {
        try? line.write(to: correctionsFile)
    }
}

func textOf(_ content: Any?) -> String {
    if let s = content as? String { return s }
    if let blocks = content as? [[String: Any]] {
        return blocks.filter { ($0["type"] as? String) == "text" }
            .compactMap { $0["text"] as? String }.joined(separator: "\n")
    }
    return ""
}

/// Claude Code Stop hook: JSON on stdin with transcript_path (and, in newer versions, last_assistant_message).
func captureClaude() {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let hook = try? JSONSerialization.jsonObject(with: input) as? [String: Any] else { return }
    var userText = "", assistantText = ""
    if let path = hook["transcript_path"] as? String,
       let raw = try? String(contentsOfFile: path, encoding: .utf8) {
        for line in raw.split(separator: "\n").reversed() {
            guard let e = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            let msg = e["message"] as? [String: Any] ?? [:]
            let role = (msg["role"] as? String) ?? (e["type"] as? String) ?? ""
            let content = msg["content"]
            if role == "assistant", assistantText.isEmpty {
                assistantText = textOf(content)
            } else if role == "user", userText.isEmpty {
                if let blocks = content as? [[String: Any]],
                   blocks.contains(where: { ($0["type"] as? String) == "tool_result" }) { continue }
                let t = textOf(content).trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && !t.hasPrefix("<") { userText = t }
            }
            if !userText.isEmpty && !assistantText.isEmpty { break }
        }
    }
    var reply = (hook["last_assistant_message"] as? String) ?? ""
    if reply.isEmpty { reply = assistantText }
    saveCorrection(reply: reply, original: userText,
                   sessionKey: hook["session_id"] as? String ?? "", source: "Claude Code")
}

/// Codex notify: JSON as the last argument, e.g.
/// {"type":"agent-turn-complete","turn-id":"…","input-messages":["…"],"last-assistant-message":"…"}
func captureCodex(_ json: String) {
    guard let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
          (obj["type"] as? String ?? "agent-turn-complete") == "agent-turn-complete" else { return }
    let reply = obj["last-assistant-message"] as? String ?? ""
    let original = (obj["input-messages"] as? [String])?.last ?? ""
    let key = (obj["thread-id"] as? String) ?? (obj["turn-id"] as? String) ?? ""
    saveCorrection(reply: reply, original: original, sessionKey: key, source: "Codex")
}

// MARK: - The instruction every assistant gets

let instructions = """
English is not my first language and I want to improve it. At the start of every reply:

1. If my message has grammar, spelling or wording mistakes, show a short corrected version of it, exactly in this format:
   > ✏️ **Better:** "<my message, corrected>"
   > 💡 <one short tip about the main mistake>
2. If my message is already correct, skip this part entirely (no "your grammar is fine" note).
3. Keep it short: one or two corrected sentences and one tip, never a long lesson. Ignore casual style, missing capitals and dictation typos unless they change the meaning.
4. Then do what I asked as normal. The grammar note never replaces or delays the actual work.
"""

let blockStart = "<!-- fh-writing-coach -->", blockEnd = "<!-- /fh-writing-coach -->"
let instructionBlock = "\n\(blockStart)\n## Grammar hint first\n\(instructions)\(blockEnd)\n"

func addInstructions(to file: URL) throws {
    let existing = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    guard !existing.contains("✏️ **Better:**") else { return }
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (existing + instructionBlock).write(to: file, atomically: true, encoding: .utf8)
}

func removeInstructions(from file: URL) throws {
    guard var md = try? String(contentsOf: file, encoding: .utf8) else { return }
    for (s, e) in [(blockStart, blockEnd), ("<!-- grammar-coach -->", "<!-- /grammar-coach -->")] {
        if let a = md.range(of: s), let b = md.range(of: e, range: a.upperBound..<md.endIndex) {
            md.removeSubrange(a.lowerBound..<b.upperBound)
        }
    }
    try md.write(to: file, atomically: true, encoding: .utf8)
}

func commandExists(_ names: [String]) -> Bool {
    names.contains { fm.isExecutableFile(atPath: $0) }
}

// MARK: - Assistants

struct CoachError: LocalizedError {
    let errorDescription: String?
    init(_ m: String) { errorDescription = m }
}

protocol Assistant {
    var name: String { get }
    var isInstalled: Bool { get }
    var isConnected: Bool { get }
    func connect() throws
    func disconnect() throws
}

struct ClaudeCode: Assistant {
    let name = "Claude Code"
    let dir = home.appendingPathComponent(".claude")
    var settings: URL { dir.appendingPathComponent("settings.json") }
    var instructionsFile: URL { dir.appendingPathComponent("CLAUDE.md") }

    var isInstalled: Bool {
        fm.fileExists(atPath: dir.path) || commandExists([
            home.appendingPathComponent(".local/bin/claude").path, "/opt/homebrew/bin/claude", "/usr/local/bin/claude"])
    }

    func readSettings() throws -> [String: Any] {
        guard let data = try? Data(contentsOf: settings), !data.isEmpty else { return [:] }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CoachError("~/.claude/settings.json isn't valid JSON, so \(appName) didn't change it. Fix that file and try again.")
        }
        return obj
    }

    func writeSettings(_ s: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: settings, options: .atomic)
    }

    /// Our Stop hook entries, including ones from earlier versions of this app.
    func stripOurs(_ stop: [[String: Any]]) -> [[String: Any]] {
        stop.compactMap { group in
            var g = group
            let hooks = (g["hooks"] as? [[String: Any]] ?? []).filter {
                let cmd = $0["command"] as? String ?? ""
                return !(([claudeFlag] + legacyMarkers).contains { cmd.contains($0) })
            }
            if hooks.isEmpty { return nil }
            g["hooks"] = hooks
            return g
        }
    }

    var isConnected: Bool {
        guard let s = try? readSettings(),
              let stop = (s["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]] else { return false }
        return stop.contains { ($0["hooks"] as? [[String: Any]] ?? []).contains {
            let cmd = $0["command"] as? String ?? ""
            return cmd.contains(claudeFlag) && cmd.contains(exePath)
        } }
    }

    func connect() throws {
        var s = try readSettings()
        var hooks = s["hooks"] as? [String: Any] ?? [:]
        var stop = stripOurs(hooks["Stop"] as? [[String: Any]] ?? [])
        let quoted = "'" + exePath.replacingOccurrences(of: "'", with: "'\\''") + "'"
        stop.append(["hooks": [["type": "command", "command": "\(quoted) \(claudeFlag)", "timeout": 10]]])
        hooks["Stop"] = stop
        s["hooks"] = hooks
        try writeSettings(s)
        try addInstructions(to: instructionsFile)
    }

    func disconnect() throws {
        var s = try readSettings()
        if var hooks = s["hooks"] as? [String: Any] {
            let stop = stripOurs(hooks["Stop"] as? [[String: Any]] ?? [])
            if stop.isEmpty { hooks.removeValue(forKey: "Stop") } else { hooks["Stop"] = stop }
            if hooks.isEmpty { s.removeValue(forKey: "hooks") } else { s["hooks"] = hooks }
            try writeSettings(s)
        }
        try removeInstructions(from: instructionsFile)
    }
}

struct Codex: Assistant {
    let name = "Codex"
    let dir = home.appendingPathComponent(".codex")
    var config: URL { dir.appendingPathComponent("config.toml") }
    var instructionsFile: URL { dir.appendingPathComponent("AGENTS.md") }

    var isInstalled: Bool {
        fm.fileExists(atPath: dir.path) || commandExists([
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
            home.appendingPathComponent(".local/bin/codex").path,
            home.appendingPathComponent(".npm-global/bin/codex").path])
    }

    func lines() -> [String] {
        ((try? String(contentsOf: config, encoding: .utf8)) ?? "").components(separatedBy: "\n")
    }

    /// Index of the top-level `notify = …` line (before any [table]).
    func notifyIndex(_ ls: [String]) -> Int? {
        for (i, l) in ls.enumerated() {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") { return nil }
            if t.hasPrefix("notify") && t.dropFirst("notify".count).trimmingCharacters(in: .whitespaces).hasPrefix("=") { return i }
        }
        return nil
    }

    var isConnected: Bool {
        let ls = lines()
        guard let i = notifyIndex(ls) else { return false }
        return ls[i].contains(codexFlag) && ls[i].contains(exePath)
    }

    func connect() throws {
        var ls = lines()
        let esc = exePath.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let ours = "notify = [\"\(esc)\", \"\(codexFlag)\"]"
        if let i = notifyIndex(ls) {
            guard ls[i].contains(codexFlag) else {
                throw CoachError("Codex already runs another program after each reply (the \"notify\" line in ~/.codex/config.toml). Codex allows only one, so \(appName) didn't replace it.")
            }
            ls[i] = ours
        } else {
            ls.insert(ours, at: 0)
        }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try ls.joined(separator: "\n").write(to: config, atomically: true, encoding: .utf8)
        try addInstructions(to: instructionsFile)
    }

    func disconnect() throws {
        var ls = lines()
        if let i = notifyIndex(ls), ls[i].contains(codexFlag) {
            ls.remove(at: i)
            try ls.joined(separator: "\n").write(to: config, atomically: true, encoding: .utf8)
        }
        try removeInstructions(from: instructionsFile)
    }
}

let assistants: [Assistant] = [ClaudeCode(), Codex()]

// MARK: - Store

final class Store: ObservableObject {
    @Published var pending: [Correction] = []
    @Published var index = 0
    private var done: Set<String>
    var onChange: ((_ newArrived: Bool) -> Void)?

    init() {
        if let d = try? Data(contentsOf: doneFile), let ids = try? JSONDecoder().decode([String].self, from: d) {
            done = Set(ids)
        } else { done = [] }
        reload(initial: true)
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.reload() }
    }

    var current: Correction? { pending.indices.contains(index) ? pending[index] : nil }

    func reload(initial: Bool = false) {
        let newPending = loadCorrections().filter { !done.contains($0.id) }
        guard newPending != pending else { return }
        let arrived = newPending.contains { n in !pending.contains(n) }
        let currentID = current?.id
        pending = newPending
        index = pending.firstIndex { $0.id == currentID } ?? min(index, max(0, pending.count - 1))
        onChange?(arrived && !initial)
    }

    func markDone() {
        guard let c = current else { return }
        done.insert(c.id)
        try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(Array(done)).write(to: doneFile)
        pending.remove(at: index)
        if index >= pending.count { index = max(0, pending.count - 1) }
        onChange?(false)
    }

    func next() { if index < pending.count - 1 { index += 1 } }
    func prev() { if index > 0 { index -= 1 } }
}

// MARK: - Corner

enum Corner: String, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
    var title: String {
        switch self {
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }
    var isTop: Bool { self == .topLeft || self == .topRight }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    static var saved: Corner {
        get { Corner(rawValue: UserDefaults.standard.string(forKey: "corner") ?? "") ?? .bottomLeft }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "corner") }
    }
}

let cardWidth: CGFloat = 380
let screenMargin: CGFloat = 20

// MARK: - Card view

struct CardView: View {
    @ObservedObject var store: Store
    var scroll: Bool
    var corner: Corner
    var onClose: () -> Void
    var onCorner: (Corner) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if scroll {
                ScrollView { content.padding(.trailing, 6) }
                    .frame(maxHeight: .infinity)
            } else {
                content
            }
            footer
        }
        .padding(14)
        .frame(width: cardWidth)
        .frame(maxHeight: scroll ? .infinity : nil, alignment: .top)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 3) {   // story-style progress
                ForEach(0..<max(store.pending.count, 1), id: \.self) { i in
                    Capsule().fill(i <= store.index ? Color.white.opacity(0.9) : Color.white.opacity(0.25))
                        .frame(height: 3)
                }
            }
            HStack(spacing: 8) {
                Text("✏️ Writing Coach").font(.system(size: 12, weight: .semibold))
                Text("\(store.index + 1) of \(store.pending.count)")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                if let src = store.current?.source {
                    Text(src).font(.system(size: 10)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                Spacer()
                Menu {
                    ForEach(Corner.allCases, id: \.self) { c in
                        Button((c == corner ? "✓ " : "    ") + c.title) { onCorner(c) }
                    }
                } label: {
                    Image(systemName: "rectangle.split.2x2").font(.system(size: 11))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Move the card to another corner")
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                }.buttonStyle(.plain).foregroundStyle(.secondary).help("Hide until the next correction")
            }
        }
    }

    @ViewBuilder var content: some View {
        if let c = store.current {
            VStack(alignment: .leading, spacing: 10) {
                if !c.original.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("YOU WROTE").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        Text(c.original).font(.system(size: 12)).foregroundStyle(.secondary)
                            .lineLimit(scroll ? nil : 4)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("BETTER").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.green)
                    Text(c.better).font(.system(size: 14, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                if !c.tip.isEmpty {
                    Text("💡 " + c.tip).font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var footer: some View {
        HStack {
            Button { store.prev() } label: { Image(systemName: "chevron.left") }
                .disabled(store.index == 0)
            Button { store.next() } label: { Image(systemName: "chevron.right") }
                .disabled(store.index >= store.pending.count - 1)
            Spacer()
            Button { store.markDone() } label: {
                Label("Got it", systemImage: "checkmark").font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent).tint(.green)
        }
    }
}

// MARK: - Panel

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let store = Store()
    var panel: FloatingPanel!
    var hosting: NSHostingView<CardView>!
    var statusItem: NSStatusItem!
    var userHid = false
    var corner = Corner.saved
    var placing = false
    var snapTimer: Timer?
    var watcher: AnyCancellable?

    func makeCard(scroll: Bool) -> CardView {
        CardView(store: store, scroll: scroll, corner: corner,
                 onClose: { [weak self] in self?.userHid = true; self?.panel.orderOut(nil) },
                 onCorner: { [weak self] c in self?.setCorner(c) })
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu(); menu.delegate = self
        statusItem.menu = menu

        hosting = NSHostingView(rootView: makeCard(scroll: false))
        panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: cardWidth, height: 220),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.delegate = self

        store.onChange = { [weak self] arrived in self?.refresh(newArrived: arrived) }
        watcher = store.objectWillChange.sink { [weak self] in   // re-fit after next / previous / got it
            DispatchQueue.main.async { self?.layoutPanel(animate: false) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.layoutPanel(animate: false)
        }
        refresh(newArrived: false)

        if !assistants.contains(where: { $0.isConnected }) {
            DispatchQueue.main.async { self.offerSetup(firstRun: true) }
        }
    }

    /// Size the card to its content, never taller than the screen (long cards scroll),
    /// pinned to the chosen corner.
    func layoutPanel(animate: Bool) {
        guard store.current != nil, let screen = panel.screen ?? NSScreen.main else { return }
        let f = screen.visibleFrame
        let available = f.height - 2 * screenMargin
        let natural = NSHostingView(rootView: makeCard(scroll: false)).fittingSize.height
        let scroll = natural > available
        let height = min(natural, available)
        hosting.rootView = makeCard(scroll: scroll)
        let x = corner.isLeft ? f.minX + screenMargin : f.maxX - screenMargin - cardWidth
        let y = corner.isTop ? f.maxY - screenMargin - height : f.minY + screenMargin
        placing = true
        panel.setFrame(NSRect(x: x, y: y, width: cardWidth, height: height), display: true, animate: animate)
        placing = false
    }

    func setCorner(_ c: Corner) {
        corner = c
        Corner.saved = c
        layoutPanel(animate: true)
    }

    // After the user drags the card, snap it to the nearest corner.
    func windowDidMove(_ notification: Notification) {
        guard !placing else { return }
        snapTimer?.invalidate()
        snapTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
            guard let self, NSEvent.pressedMouseButtons == 0 else { return }
            t.invalidate()
            guard let screen = self.panel.screen ?? NSScreen.main else { return }
            let f = screen.visibleFrame, p = self.panel.frame
            let top = p.midY > f.midY, left = p.midX < f.midX
            self.setCorner(top ? (left ? .topLeft : .topRight) : (left ? .bottomLeft : .bottomRight))
        }
    }

    func refresh(newArrived: Bool) {
        let count = store.pending.count
        statusItem.button?.title = count > 0 ? "✏️ \(count)" : "✏️"
        if count == 0 { panel.orderOut(nil); return }
        if newArrived { userHid = false }
        layoutPanel(animate: false)
        if !userHid && !panel.isVisible { panel.orderFrontRegardless() }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let n = store.pending.count
        menu.addItem(withTitle: n > 0 ? "Show corrections (\(n))" : "No corrections to practise 🎉",
                     action: n > 0 ? #selector(showPanel) : nil, keyEquivalent: "").target = self

        let pos = NSMenuItem(title: "Card position", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for c in Corner.allCases {
            let item = NSMenuItem(title: c.title, action: #selector(cornerPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = c.rawValue
            item.state = c == corner ? .on : .off
            sub.addItem(item)
        }
        pos.submenu = sub
        menu.addItem(pos)

        menu.addItem(.separator())
        let header = NSMenuItem(title: "Assistants", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for (i, a) in assistants.enumerated() {
            if a.isConnected {
                let item = NSMenuItem(title: "\(a.name): connected", action: nil, keyEquivalent: "")
                item.state = .on
                let s = NSMenu()
                let d = NSMenuItem(title: "Disconnect \(a.name)…", action: #selector(disconnectTapped(_:)), keyEquivalent: "")
                d.target = self; d.tag = i
                s.addItem(d)
                item.submenu = s
                menu.addItem(item)
            } else if a.isInstalled {
                let item = NSMenuItem(title: "Connect \(a.name)…", action: #selector(connectTapped(_:)), keyEquivalent: "")
                item.target = self; item.tag = i
                menu.addItem(item)
            } else {
                menu.addItem(withTitle: "\(a.name): not installed", action: nil, keyEquivalent: "")
            }
        }
        menu.addItem(withTitle: "Using the ChatGPT app?…", action: #selector(chatGPTHelp), keyEquivalent: "").target = self

        menu.addItem(.separator())
        let login = NSMenuItem(title: "Open at login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc func cornerPicked(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let c = Corner(rawValue: raw) { setCorner(c) }
    }
    @objc func showPanel() { userHid = false; refresh(newArrived: false); panel.orderFrontRegardless() }

    func alert(_ title: String, _ text: String, buttons: [String] = ["OK"]) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        buttons.forEach { a.addButton(withTitle: $0) }
        return a.runModal()
    }

    func offerSetup(firstRun: Bool) {
        let found = assistants.filter { $0.isInstalled && !$0.isConnected }
        guard !found.isEmpty else {
            if firstRun {
                _ = alert("No assistant found",
                          "\(appName) works with Claude Code and OpenAI Codex. Install one of them, then choose Connect from the ✏️ menu bar icon.")
            }
            return
        }
        let names = found.map(\.name).joined(separator: " and ")
        let r = alert("Connect \(appName) to \(names)?", """
        For each assistant this adds:

        • A short instruction (in CLAUDE.md for Claude Code, AGENTS.md for Codex) asking it to start each reply with a corrected version of your message and a tip.
        • A small hook that saves each correction so it shows up in your cards.

        Everything stays on your Mac. You can undo it any time from the ✏️ menu.
        """, buttons: ["Connect", firstRun ? "Not Now" : "Cancel"])
        guard r == .alertFirstButtonReturn else { return }
        connect(found)
    }

    func connect(_ list: [Assistant]) {
        var errors: [String] = []
        for a in list {
            do { try a.connect() } catch { errors.append("\(a.name): \(error.localizedDescription)") }
        }
        if errors.isEmpty {
            _ = alert("All set ✏️", "Start a new conversation in \(list.map(\.name).joined(separator: " or ")). Whenever your message has a mistake, a card will show the correction. Choose its corner from the ✏️ menu, or drag it.")
        } else {
            _ = alert("Some connections didn't work", errors.joined(separator: "\n\n"))
        }
    }

    @objc func connectTapped(_ sender: NSMenuItem) {
        let a = assistants[sender.tag]
        guard alert("Connect \(a.name)?", "Adds the grammar instruction and a small hook to \(a.name)'s settings.",
                    buttons: ["Connect", "Cancel"]) == .alertFirstButtonReturn else { return }
        connect([a])
    }

    @objc func disconnectTapped(_ sender: NSMenuItem) {
        let a = assistants[sender.tag]
        guard alert("Disconnect \(a.name)?", "Removes \(appName)'s instruction and hook from \(a.name). Your saved corrections stay.",
                    buttons: ["Disconnect", "Cancel"]) == .alertFirstButtonReturn else { return }
        do { try a.disconnect() } catch { _ = alert("Couldn't disconnect", error.localizedDescription) }
    }

    @objc func chatGPTHelp() {
        let r = alert("ChatGPT app", """
        The ChatGPT app doesn't let other apps see its replies, so its corrections can't appear in these cards.

        You can still have ChatGPT correct you inside the chat: copy the instruction, then paste it in ChatGPT under Settings → Personalization → Custom instructions.

        For cards on your screen, use Codex (OpenAI's coding assistant) or Claude Code.
        """, buttons: ["Copy Instruction", "Close"])
        if r == .alertFirstButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(instructions, forType: .string)
        }
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { _ = alert("Couldn't change Open at login", error.localizedDescription) }
    }
}

// MARK: - Entry

let args = CommandLine.arguments
if args.contains(claudeFlag) { captureClaude(); exit(0) }
if let i = args.firstIndex(of: codexFlag) {
    if i + 1 < args.count { captureCodex(args[args.count - 1]) }
    exit(0)
}
if args.contains("--setup") || args.contains("--uninstall") {
    let on = args.contains("--setup")
    var failed = false
    for a in assistants where on ? a.isInstalled : true {
        do { try on ? a.connect() : a.disconnect(); print("\(a.name): \(on ? "connected" : "disconnected")") }
        catch { print("\(a.name): \(error.localizedDescription)"); failed = true }
    }
    exit(failed ? 1 : 0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
