import AppKit
import Foundation

struct K9DemoSimulatorScreen {
    let image: NSImage
    let pixelWidth: Int
    let pixelHeight: Int
}

enum K9DemoMode {
    static let homeURL = K9SocketClient.resolveK9HomeURL()
    static let isEnabled = FileManager.default.fileExists(atPath: homeURL.appendingPathComponent("demo.json").path)

    private static let directoryURL = homeURL.appendingPathComponent("demo", isDirectory: true)

    static func unavailableMessage(_ what: String) -> String {
        "K9 demo mode: \(what) is unavailable"
    }

    static func rexReplay(windowId: String) -> Data? {
        guard isEnabled, !windowId.isEmpty else { return nil }
        let url = directoryURL
            .appendingPathComponent("rex", isDirectory: true)
            .appendingPathComponent("\(windowId).ansi")
        return try? Data(contentsOf: url)
    }

    static func simulatorScreen(udid: String) -> K9DemoSimulatorScreen? {
        guard isEnabled, !udid.isEmpty else { return nil }
        let folder = directoryURL.appendingPathComponent("simulators", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil),
              let file = files.first(where: {
                  $0.pathExtension.lowercased() == "png"
                      && $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(udid) == .orderedSame
              }),
              let image = NSImage(contentsOf: file),
              let representation = image.representations.first,
              representation.pixelsWide > 0,
              representation.pixelsHigh > 0
        else {
            return nil
        }
        return K9DemoSimulatorScreen(
            image: image,
            pixelWidth: representation.pixelsWide,
            pixelHeight: representation.pixelsHigh
        )
    }
}
