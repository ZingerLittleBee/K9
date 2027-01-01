import AppKit
import Foundation

extension Notification.Name {
    static let k9AvatarDidChange = Notification.Name("dev.bybee.k9.avatarDidChange")
}

final class K9AvatarCache: @unchecked Sendable {
    static let shared = K9AvatarCache()

    private static let pixelSize = 128
    private static let freshness: TimeInterval = 7 * 24 * 60 * 60
    private static let failureBackoff: TimeInterval = 10 * 60
    private static let appPaths = ["github-actions": "in/15368", "dependabot": "in/29110"]

    private let memory: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        return cache
    }()
    private let lock = NSLock()
    private var inFlight: [String: Task<NSImage?, Never>] = [:]
    private var failedAt: [String: Date] = [:]
    private var pausedUntil: Date?
    private let directory: URL
    private let session: URLSession

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        directory = caches
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "dev.bybee.k9", isDirectory: true)
            .appendingPathComponent("Avatars", isDirectory: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    static func key(for login: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_[]")
        let name = login.lowercased()
        let account = name.hasPrefix("app/") ? "\(name.dropFirst(4))[bot]" : name
        return String(account.filter { allowed.contains($0) })
    }

    private static func url(for key: String) -> URL? {
        let name = key.hasSuffix("[bot]") ? String(key.dropLast(5)) : key
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard let path = appPaths[name] ?? key.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "https://avatars.githubusercontent.com/\(path)?s=\(pixelSize)")
    }

    func cachedImage(for login: String) -> NSImage? {
        let key = Self.key(for: login)
        guard !key.isEmpty else { return nil }
        return memory.object(forKey: key as NSString)
    }

    func image(for login: String) async -> NSImage? {
        let key = Self.key(for: login)
        guard !key.isEmpty else { return nil }
        if let cached = memory.object(forKey: key as NSString) {
            refreshIfStale(key)
            return cached
        }
        let task: Task<NSImage?, Never> = lock.withLock {
            if let existing = inFlight[key] {
                return existing
            }
            let created = Task.detached(priority: .utility) { [self] in
                await self.load(key)
            }
            inFlight[key] = created
            return created
        }
        let image = await task.value
        lock.withLock {
            inFlight[key] = nil
        }
        return image
    }

    private func fileURL(_ key: String) -> URL {
        directory.appendingPathComponent(key).appendingPathExtension("img")
    }

    private func etagURL(_ key: String) -> URL {
        directory.appendingPathComponent(key).appendingPathExtension("etag")
    }

    private func storedImage(_ key: String) -> NSImage? {
        if let cached = memory.object(forKey: key as NSString) {
            return cached
        }
        guard let data = try? Data(contentsOf: fileURL(key)), let image = NSImage(data: data) else {
            return nil
        }
        memory.setObject(image, forKey: key as NSString)
        return image
    }

    private func load(_ key: String) async -> NSImage? {
        if let image = storedImage(key) {
            refreshIfStale(key)
            return image
        }
        return await download(key, etag: nil)
    }

    private func refreshIfStale(_ key: String) {
        let modified = (try? fileURL(key).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard let modified, Date().timeIntervalSince(modified) > Self.freshness else { return }
        lock.withLock {
            guard inFlight[key] == nil else { return }
            inFlight[key] = Task.detached(priority: .background) { [self] in
                let etag = (try? String(contentsOf: etagURL(key), encoding: .utf8))
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .flatMap { $0.isEmpty ? nil : $0 }
                let image = await download(key, etag: etag)
                lock.withLock {
                    inFlight[key] = nil
                }
                return image
            }
        }
    }

    private func download(_ key: String, etag: String?) async -> NSImage? {
        guard !K9DemoMode.isEnabled else { return nil }
        let mustWait: Bool = lock.withLock {
            if let pausedUntil, Date() < pausedUntil { return true }
            guard let failed = failedAt[key] else { return false }
            return Date().timeIntervalSince(failed) < Self.failureBackoff
        }
        guard !mustWait, let url = Self.url(for: key) else { return storedImage(key) }
        var request = URLRequest(url: url)
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            if http.statusCode == 304 {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: fileURL(key).path)
                lock.withLock {
                    failedAt[key] = nil
                }
                return storedImage(key)
            }
            if http.statusCode == 429 || http.statusCode == 403 {
                let asked = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 0
                lock.withLock {
                    pausedUntil = Date().addingTimeInterval(max(asked, Self.failureBackoff))
                }
            }
            guard http.statusCode == 200, let image = NSImage(data: data) else {
                throw URLError(.cannotDecodeContentData)
            }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: fileURL(key), options: .atomic)
            if let newTag = http.value(forHTTPHeaderField: "ETag"), !newTag.isEmpty {
                try? Data(newTag.utf8).write(to: etagURL(key), options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: etagURL(key))
            }
            let replaced = memory.object(forKey: key as NSString) != nil
            memory.setObject(image, forKey: key as NSString)
            lock.withLock {
                failedAt[key] = nil
            }
            if replaced {
                await MainActor.run {
                    NotificationCenter.default.post(name: .k9AvatarDidChange, object: key)
                }
            }
            return image
        } catch {
            lock.withLock {
                failedAt[key] = Date()
            }
            return storedImage(key)
        }
    }
}
