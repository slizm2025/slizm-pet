import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SantaStateStore()
    private var controller: SantaWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let ctrl = SantaWindowController(store: store)
        self.controller = ctrl
        store.start()
        ctrl.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
        store.stop()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    PetPreferences.migrate()
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
