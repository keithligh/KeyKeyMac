import AppKit
import InputMethodKit

// MARK: - KeyKey.app InputMethodKit Server Delegate (Strict Offline Boundary)

public final class KeyKeyAppDelegate: NSObject, NSApplicationDelegate {
    public var server: IMKServer?
    public var runtime: KeyKeyRuntime?
    public weak var activeController: KeyKeyInputController?

    public let candidatePanel = KeyKeyCandidatePanelController()
    public let floatingBar = KeyKeyFloatingBarController()
    public let floatingInputBuffer = KeyKeyFloatingInputBufferController()
    public let toolTipAndToast = KeyKeyToolTipAndToastController()
    public let symbolPanel = KeyKeySymbolPanelController()
    public let punctuationKeyboard = KeyKeyPunctuationKeyboardController()

    private var globalMouseMonitor: Any?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let dataDir = KeyKeyPlistStore.resolveDataDir()
        let userDir = KeyKeyPlistStore.resolveUserConfigDir()
        let rt = KeyKeyRuntime(dataDir: dataDir, userDir: userDir)
        if !rt.isInitialized {
            NSLog("[KeyKeyMac] Engine runtime initialization failed: %@", rt.lastError)
        }
        self.runtime = rt

        let connName = (Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String)
            ?? "KeyKey_1_Connection"
        let bundleId = Bundle.main.bundleIdentifier ?? "com.keithli.inputmethod.KeyKey"
        self.server = IMKServer(name: connName, bundleIdentifier: bundleId)

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleConfigReload(_:)),
            name: KeyKeyPlistStore.reloadNotificationName,
            object: nil
        )

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            self?.activeController?.cancelPendingShiftTapFromGlobalClick()
            self?.toolTipAndToast.dismissToolTip()
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if let mon = globalMouseMonitor {
            NSEvent.removeMonitor(mon)
            globalMouseMonitor = nil
        }
        DistributedNotificationCenter.default().removeObserver(self)
    }

    public func hideTransientPanels() {
        candidatePanel.hide()
        floatingInputBuffer.hide()
        toolTipAndToast.dismissToolTip()
    }

    public func hideAllPanels() {
        hideTransientPanels()
        floatingBar.hide()
        symbolPanel.hide()
        punctuationKeyboard.hide()
    }

    /// Defers hiding persistent panels one runloop tick so app-to-app switches within KeyKey
    /// stay flicker-free while switching away to ABC / another input source cleanly hides everything.
    public func scheduleDeactivateCleanup() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.activeController == nil else { return }
            self.hideAllPanels()
        }
    }

    @objc private func handleConfigReload(_ note: Notification) {
        runtime?.checkConfigStampsNow(signaled: true)
        activeController?.handleConfigReloadNotification()
    }

    /// Launches standalone `KeyKeyPreferences.app` bundled in `Contents/SharedSupport/KeyKeyPreferences.app`.
    public func launchPreferencesApp(tab: String?) {
        let sharedSupport = URL(fileURLWithPath: Bundle.main.bundlePath)
            .appendingPathComponent("Contents/SharedSupport/KeyKeyPreferences.app")
        let fallback = URL(fileURLWithPath: Bundle.main.bundlePath)
            .deletingLastPathComponent()
            .appendingPathComponent("KeyKeyPreferences.app")
        let appURL = FileManager.default.fileExists(atPath: sharedSupport.path) ? sharedSupport : fallback

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let tab = tab, !tab.isEmpty {
            config.arguments = ["--tab", tab]
            DistributedNotificationCenter.default().postNotificationName(
                KeyKeyPlistStore.openPreferencesTabNotification,
                object: tab,
                userInfo: nil,
                deliverImmediately: true
            )
        }
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, err in
            if let err = err {
                NSLog("[KeyKeyMac] Failed to open KeyKeyPreferences.app: %@", err.localizedDescription)
            }
        }
    }
}
