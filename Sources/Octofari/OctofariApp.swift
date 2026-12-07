import AppKit
import OctofariCore

@main
enum OctofariMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.run()
    }
}
