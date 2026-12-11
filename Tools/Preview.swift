// Loads AmiCopy.saver. Usage:
//   Preview <saver> --png out.png [seconds]   render a frame after N simulated seconds
//   Preview <saver> --wav out.wav [seconds]   render the drive sounds
//   Preview <saver>                            open a window and run it live
import AppKit
import ScreenSaver

let args = CommandLine.arguments
guard args.count >= 2, let bundle = Bundle(path: args[1]), bundle.load(),
      let cls = bundle.principalClass as? ScreenSaverView.Type else {
    print("cannot load saver"); exit(1)
}
let app = NSApplication.shared
let frame = NSRect(x: 0, y: 0, width: 1536, height: 960)
guard let view = cls.init(frame: frame, isPreview: false) else { exit(1) }

if args.count >= 4, args[2] == "--png" {
    let secs = args.count >= 5 ? Double(args[4]) ?? 20 : 20
    view.perform(NSSelectorFromString("simulateWithSeconds:"), with: secs as NSNumber)
    // let the monitor take two samples so CPU deltas exist
    RunLoop.main.run(until: Date().addingTimeInterval(2.3))
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[3]))
    print("wrote \(args[3])")
    exit(0)
}

if args.count >= 4, args[2] == "--wav" {
    let secs = args.count >= 5 ? Double(args[4]) ?? 30 : 30
    view.perform(NSSelectorFromString("renderSoundToWAV:seconds:"), with: args[3] as NSString, with: secs as NSNumber)
    print("wrote \(args[3])")
    exit(0)
}

app.setActivationPolicy(.regular)
let win = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
win.title = "AmiCopy Preview"
win.contentView = view
win.center()
win.makeKeyAndOrderFront(nil)
view.startAnimation()
Timer.scheduledTimer(withTimeInterval: view.animationTimeInterval, repeats: true) { _ in view.animateOneFrame() }
NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: nil) { _ in exit(0) }
app.activate(ignoringOtherApps: true)
app.run()
