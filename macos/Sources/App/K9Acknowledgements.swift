import AppKit

enum K9Acknowledgements {
    static let repositoryURL = URL(string: "https://github.com/ZingerLittleBee/K9")!

    static var noticesURL: URL? {
        Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt")
    }

    static func openNotices() {
        guard let url = noticesURL else { return }
        NSWorkspace.shared.open(url)
    }

    static func openRepository() {
        NSWorkspace.shared.open(repositoryURL)
    }
}
