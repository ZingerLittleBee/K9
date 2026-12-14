import AppKit
import Foundation

@MainActor
final class K9CommandLineTool: ObservableObject {
    enum Status: Equatable, Sendable {
        case unavailable
        case temporaryLocation
        case notInstalled
        case installed
        case linkedElsewhere(String)
        case otherFile
    }

    nonisolated static let linkPath = "/usr/local/bin/k9"

    @Published private(set) var status: Status = .notInstalled
    private var refreshTask: Task<Void, Never>?

    init() {
        refresh()
    }

    var canInstall: Bool {
        switch status {
        case .unavailable, .temporaryLocation:
            return false
        case .notInstalled, .installed, .linkedElsewhere, .otherFile:
            return true
        }
    }

    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            let current = await Task.detached(priority: .utility) {
                Self.currentStatus()
            }.value
            guard !Task.isCancelled, let self else { return }
            if current != self.status {
                self.status = current
            }
        }
    }

    private func refreshSync() {
        refreshTask?.cancel()
        refreshTask = nil
        let current = Self.currentStatus()
        if current != status {
            status = current
        }
    }

    func install() {
        refreshSync()
        guard let helper = K9SocketClient.bundledK9Executable else { return }
        switch status {
        case .unavailable, .temporaryLocation:
            return
        case .installed:
            showMessage(
                String(localized: "The k9 command is already installed"),
                String(localized: "\(Self.linkPath) already runs the k9 tool inside this copy of K9.")
            )
            return
        case .linkedElsewhere(let destination):
            guard confirmReplace(String(localized: "\(Self.linkPath) currently points to \(destination). Replace it with a link to the k9 command inside this copy of K9?")) else { return }
        case .otherFile:
            guard confirmReplace(String(localized: "\(Self.linkPath) is a file that wasn't installed by K9. Replace it with a link to the k9 command inside this copy of K9?")) else { return }
        case .notInstalled:
            break
        }

        let directory = (Self.linkPath as NSString).deletingLastPathComponent
        let command = [
            "/bin/mkdir -p \(Self.shellQuoted(directory))",
            "/bin/ln -sfhF \(Self.shellQuoted(helper)) \(Self.shellQuoted(Self.linkPath))"
        ].joined(separator: " && ")
        let prompt = String(localized: "K9 wants to install the k9 command in \(directory).")
        let source = "do shell script \"\(Self.appleScriptEscaped(command))\" with prompt \"\(Self.appleScriptEscaped(prompt))\" with administrator privileges"

        var errorInfo: NSDictionary?
        _ = NSAppleScript(source: source)?.executeAndReturnError(&errorInfo)
        refreshSync()

        if let errorInfo {
            let code = errorInfo[NSAppleScript.errorNumber] as? Int
            if code == -128 {
                return
            }
            let detail = errorInfo[NSAppleScript.errorMessage] as? String ?? String(localized: "Unknown error")
            showMessage(String(localized: "Couldn't install the k9 command"), detail, style: .warning)
            return
        }
        if status == .installed {
            showMessage(
                String(localized: "The k9 command is installed"),
                String(localized: "Open a new terminal window and run k9 --version to try it.")
            )
        }
    }

    nonisolated static func currentStatus() -> Status {
        guard let helper = K9SocketClient.bundledK9Executable else {
            return .unavailable
        }
        if K9LaunchLocation.isTemporary {
            return .temporaryLocation
        }
        let fm = FileManager.default
        guard let attributes = try? fm.attributesOfItem(atPath: linkPath) else {
            return .notInstalled
        }
        guard attributes[.type] as? FileAttributeType == .typeSymbolicLink,
              let destination = try? fm.destinationOfSymbolicLink(atPath: linkPath)
        else {
            return .otherFile
        }
        let linkDirectory = URL(fileURLWithPath: (linkPath as NSString).deletingLastPathComponent, isDirectory: true)
        let target = URL(fileURLWithPath: destination, relativeTo: linkDirectory).standardizedFileURL
        let helperURL = URL(fileURLWithPath: helper).standardizedFileURL
        if target.path == helperURL.path || target.resolvingSymlinksInPath().path == helperURL.resolvingSymlinksInPath().path {
            return .installed
        }
        return .linkedElsewhere(destination)
    }

    private func confirmReplace(_ message: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Replace the existing k9 command?")
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "Replace"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func showMessage(_ title: String, _ message: String, style: NSAlert.Style = .informational) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        alert.runModal()
    }

    nonisolated static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    nonisolated static func appleScriptEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
