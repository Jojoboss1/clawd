import AppKit

// Debug helpers that render images and exit, so visuals can be checked without clicking around.
//   Clawd --contact-sheet ~/Desktop/clawd-emotions.png
if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--contact-sheet" {
    let url = URL(fileURLWithPath: (CommandLine.arguments[2] as NSString).expandingTildeInPath)
    ContactSheet.write(to: url)
    exit(0)
}
if CommandLine.arguments.count >= 2, CommandLine.arguments[1] == "--bench" {
    StageBench.run()
    exit(0)
}
if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--layer-check" {
    LayerCheck.write(to: URL(fileURLWithPath: (CommandLine.arguments[2] as NSString).expandingTildeInPath))
    exit(0)
}
if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--icon-art" {
    Snapshots.writeIconArt(to: URL(fileURLWithPath: (CommandLine.arguments[2] as NSString).expandingTildeInPath))
    exit(0)
}
if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--snapshots" {
    let dir = URL(fileURLWithPath: (CommandLine.arguments[2] as NSString).expandingTildeInPath, isDirectory: true)
    // A real app run loop: SwiftUI and AppKit rendering expect one.
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
        await Snapshots.write(to: dir)
        exit(0)
    }
    app.run()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
