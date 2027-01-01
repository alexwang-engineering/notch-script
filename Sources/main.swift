import AppKit

let args = CommandLine.arguments
if args.contains("--check") { exit(LogicCheck.run()) }

if let i = args.firstIndex(of: "--render"), i + 2 < args.count {
    _ = NSApplication.shared
    let text = (try? String(contentsOfFile: args[i + 2], encoding: .utf8)) ?? ""
    MainActor.assumeIsolated { Preview.render(to: args[i + 1], text: text) }
    exit(0)
}

if let i = args.firstIndex(of: "--render-frames"), i + 1 < args.count {
    _ = NSApplication.shared
    MainActor.assumeIsolated { Preview.renderFrames(to: args[i + 1]) }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(SelfTest.dir != nil || SelfTest.speechArgs != nil || SelfTest.liveArgs != nil ? .accessory : .regular)
app.run()
