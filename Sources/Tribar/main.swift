import AppKit
import TribarKit

// Command-line helpers (test fixtures, posting test notifications) exit before the app starts.
if let code = CommandLineTools.run(CommandLine.arguments) {
    exit(code)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
