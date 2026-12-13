import AppKit
import Darwin

enum K9LaunchLocation {
    enum TemporaryKind: Equatable {
        case translocated
        case readOnlyVolume
    }

    private typealias IsTranslocatedURL = @convention(c) (
        CFURL,
        UnsafeMutablePointer<Bool>,
        UnsafeMutablePointer<Unmanaged<CFError>?>?
    ) -> DarwinBoolean

    private static let isTranslocatedURL: IsTranslocatedURL? = {
        guard let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let symbol = dlsym(handle, "SecTranslocateIsTranslocatedURL")
        else {
            return nil
        }
        return unsafeBitCast(symbol, to: IsTranslocatedURL.self)
    }()

    @MainActor private static var hasConfirmed = false

    static var isTemporary: Bool {
        temporaryKind(of: Bundle.main.bundleURL) != nil
    }

    static func temporaryKind(of url: URL) -> TemporaryKind? {
        if isTranslocated(url) {
            return .translocated
        }
        if (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true {
            return .readOnlyVolume
        }
        return nil
    }

    private static func isTranslocated(_ url: URL) -> Bool {
        if let isTranslocatedURL {
            var translocated = false
            if isTranslocatedURL(url as CFURL, &translocated, nil).boolValue, translocated {
                return true
            }
        }
        return url.path.contains("/AppTranslocation/")
    }

    @MainActor
    static func confirmLaunch() -> Bool {
        guard !hasConfirmed else { return true }
        hasConfirmed = true
        #if DEBUG
        return true
        #else
        guard let kind = temporaryKind(of: Bundle.main.bundleURL) else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Move K9 to the Applications folder")
        switch kind {
        case .translocated:
            alert.informativeText = String(localized: "macOS is running K9 from a temporary location. The K9 server and the k9 command stop working when this location goes away, and updates can't be installed. Quit K9, drag it into the Applications folder, and open it from there.")
        case .readOnlyVolume:
            alert.informativeText = String(localized: "K9 is running from a disk image or another read-only volume. The K9 server and the k9 command stop working when it is ejected, and updates can't be installed. Quit K9, drag it into the Applications folder, and open it from there.")
        }
        alert.addButton(withTitle: String(localized: "Quit"))
        alert.addButton(withTitle: String(localized: "Continue Anyway"))
        if alert.runModal() == .alertFirstButtonReturn {
            NSApp.terminate(nil)
            return false
        }
        return true
        #endif
    }
}
