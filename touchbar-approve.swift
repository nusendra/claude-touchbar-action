// Claude Code hook: mirrors the pending prompt onto the Touch Bar while the terminal keeps its own.
//   PermissionRequest             -> Deny / Allow buttons
//   PreToolUse on AskUserQuestion -> one button per option, one question after another
// The hook returns at once with no output, so Claude Code still shows its terminal dialog.
// A detached copy of this program shows the Touch Bar and, on a tap, presses the matching
// key in the Rex pane Claude runs in (REX_BLOCK). It closes itself once the dialog is gone.
import AppKit

let env = ProcessInfo.processInfo.environment
let dialogMarker = "esc to cancel"  // footer of every Claude Code permission/question dialog

func run(_ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

// ---- Hook mode: hand the payload to a detached copy and return immediately. ----
let block = env["REX_BLOCK"] ?? ""
if block.isEmpty { exit(0) }  // shortcut: Rex panes only; other terminals need their own key-sending path
if CommandLine.arguments.dropFirst().first != "--bar" {
    let payload = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    var attr: posix_spawnattr_t?
    posix_spawnattr_init(&attr)
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))  // outlive the hook, leave Claude's process group
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    for fd: Int32 in 0...2 { posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0) }
    let exe = CommandLine.arguments[0]
    let argv: [UnsafeMutablePointer<CChar>?] = [strdup(exe), strdup("--bar"), nil]
    let envp: [UnsafeMutablePointer<CChar>?] = (env.merging(["TOUCHBAR_APPROVE_PAYLOAD": payload]) { $1 })
        .map { strdup("\($0)=\($1)") } + [nil]
    var pid: pid_t = 0
    posix_spawn(&pid, exe, &actions, &attr, argv, envp)
    exit(0)
}

// ---- Bar mode ----
let payload = (try? JSONSerialization.jsonObject(with: Data((env["TOUCHBAR_APPROVE_PAYLOAD"] ?? "").utf8))) as? [String: Any] ?? [:]
let event = payload["hook_event_name"] as? String ?? ""
let toolName = payload["tool_name"] as? String ?? "Tool"
let toolInput = payload["tool_input"] as? [String: Any] ?? [:]

// shortcut: captures the whole scrollback each poll; fine for short waits, switch to `rex block stream` if it gets slow.
func screenTail() -> String {
    run(["rex", "capture", "-b", block, "--trim"]).split(separator: "\n").suffix(40).joined(separator: "\n")
}
func dialogOpen() -> Bool { screenTail().contains(dialogMarker) }
func press(_ key: String) { _ = run(["rex", "send-key", "-b", block, key]) }

func summary() -> String {
    for key in ["command", "file_path", "url", "pattern", "path", "prompt", "description"] {
        if let s = toolInput[key] as? String { return s.replacingOccurrences(of: "\n", with: " ") }
    }
    return ""
}

// Private API (same one MTMR/Pock use): the only way to own the Touch Bar from the background.
let touchBarClass: AnyObject = NSTouchBar.self
let presentSel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
let dismissSel = NSSelectorFromString("dismissSystemModalTouchBar:")

final class Screen: NSObject, NSTouchBarDelegate {
    let bar = NSTouchBar()
    let itemID = NSTouchBarItem.Identifier("claude.touchbar.approve")
    let text: String
    let buttons: [(title: String, color: NSColor?)]
    let onTap: (Int) -> Void

    init(text: String, buttons: [(title: String, color: NSColor?)], onTap: @escaping (Int) -> Void) {
        self.text = text
        self.buttons = buttons
        self.onTap = onTap
        super.init()
        bar.delegate = self
        bar.defaultItemIdentifiers = [itemID]
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let label = NSTextField(labelWithString: text)
        label.lineBreakMode = .byTruncatingTail
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 360).isActive = true  // long commands must not push buttons off
        var views: [NSView] = []
        for (i, b) in buttons.enumerated() {
            let button = NSButton(title: b.title, target: self, action: #selector(tapped(_:)))
            button.tag = i
            if let c = b.color { button.bezelColor = c }
            views.append(button)
        }
        let stack = NSStackView(views: views + [label])
        stack.spacing = 8
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = stack
        return item
    }

    @objc func tapped(_ sender: NSButton) {
        hide()
        guard dialogOpen() else { exit(0) }  // answered in the terminal meanwhile: send nothing
        onTap(sender.tag)
    }

    func show() { _ = touchBarClass.perform(presentSel, with: bar, with: nil) }
    func hide() { _ = touchBarClass.perform(dismissSel, with: bar) }
}

var current: Screen?
func present(_ screen: Screen) {
    current = screen
    screen.show()
}

func askPermission() {
    present(Screen(
        text: "\(toolName): \(summary())",
        buttons: [("Deny", .systemRed), ("Allow", .systemGreen)]
    ) { i in
        press(i == 1 ? "1" : "esc")
        exit(0)
    })
}

func askQuestions() {
    let questions = toolInput["questions"] as? [[String: Any]] ?? []

    func ask(_ n: Int) {
        guard n < questions.count else {
            if questions.count > 1 {  // several questions end on a "Submit answers" screen
                Thread.sleep(forTimeInterval: 0.5)
                press("1")
            }
            exit(0)
        }
        let q = questions[n]
        let labels = (q["options"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
        // shortcut: assumes the terminal is still on question n; answering part in the terminal and part here desyncs.
        present(Screen(
            text: q["header"] as? String ?? q["question"] as? String ?? "Question",
            buttons: labels.map { ($0, nil) }
        ) { i in
            press(String(i + 1))  // number keys pick an option; multiSelect gets just this one
            ask(n + 1)
        })
    }
    ask(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
guard touchBarClass.responds(to: presentSel) else { exit(0) }

// Wait up to 5 s for the terminal dialog to appear, then mirror it.
var waited = 0.0
while !dialogOpen() {
    if waited >= 5 { exit(0) }
    Thread.sleep(forTimeInterval: 0.3)
    waited += 0.3
}
if toolName == "AskUserQuestion" {
    if event != "PreToolUse" { exit(0) }  // it also raises PermissionRequest; the PreToolUse copy owns it
    askQuestions()
} else {
    askPermission()
}

// Close the Touch Bar once the dialog is answered in the terminal (or after 10 minutes).
let started = Date()
Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
    if !dialogOpen() || Date().timeIntervalSince(started) > 600 {
        current?.hide()
        exit(0)
    }
}
app.run()
