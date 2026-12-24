import Foundation

public enum K9SplitDirection: String, Equatable, Sendable {
    case horizontal
    case vertical
}

public indirect enum K9TerminalSplitNode: Equatable, Sendable {
    case leaf(paneId: String)
    case split(
        id: String,
        direction: K9SplitDirection,
        ratio: Double,
        before: K9TerminalSplitNode,
        after: K9TerminalSplitNode
    )

    public var leafPaneIds: [String] {
        switch self {
        case .leaf(let paneId):
            return [paneId]
        case .split(_, _, _, let before, let after):
            return before.leafPaneIds + after.leafPaneIds
        }
    }

    public var paneCount: Int {
        switch self {
        case .leaf:
            return 1
        case .split(_, _, _, let before, let after):
            return before.paneCount + after.paneCount
        }
    }

    public var firstLeafPaneId: String {
        switch self {
        case .leaf(let paneId):
            return paneId
        case .split(_, _, _, let before, _):
            return before.firstLeafPaneId
        }
    }

    public var lastLeafPaneId: String {
        switch self {
        case .leaf(let paneId):
            return paneId
        case .split(_, _, _, _, let after):
            return after.lastLeafPaneId
        }
    }

    public func contains(paneId: String) -> Bool {
        switch self {
        case .leaf(let id):
            return id == paneId
        case .split(_, _, _, let before, let after):
            return before.contains(paneId: paneId) || after.contains(paneId: paneId)
        }
    }

    public func splitting(
        paneId: String,
        newPaneId: String,
        direction: K9SplitDirection,
        splitId: String = UUID().uuidString,
        ratio: Double = 0.5
    ) -> K9TerminalSplitNode {
        let clampedRatio = Self.clampRatio(ratio)
        switch self {
        case .leaf(let id):
            guard id == paneId else { return self }
            return .split(
                id: splitId,
                direction: direction,
                ratio: clampedRatio,
                before: .leaf(paneId: id),
                after: .leaf(paneId: newPaneId)
            )
        case .split(let id, let existingDirection, let existingRatio, let before, let after):
            if before.contains(paneId: paneId) {
                return .split(
                    id: id,
                    direction: existingDirection,
                    ratio: existingRatio,
                    before: before.splitting(
                        paneId: paneId,
                        newPaneId: newPaneId,
                        direction: direction,
                        splitId: splitId,
                        ratio: clampedRatio
                    ),
                    after: after
                )
            }
            if after.contains(paneId: paneId) {
                return .split(
                    id: id,
                    direction: existingDirection,
                    ratio: existingRatio,
                    before: before,
                    after: after.splitting(
                        paneId: paneId,
                        newPaneId: newPaneId,
                        direction: direction,
                        splitId: splitId,
                        ratio: clampedRatio
                    )
                )
            }
            return self
        }
    }

    public func removing(paneId: String) -> (node: K9TerminalSplitNode?, fallbackFocusPaneId: String?) {
        switch self {
        case .leaf(let id):
            if id == paneId {
                return (nil, nil)
            }
            return (self, nil)
        case .split(let id, let direction, let ratio, let before, let after):
            if before.contains(paneId: paneId) {
                let result = before.removing(paneId: paneId)
                guard let nextBefore = result.node else {
                    return (after, after.firstLeafPaneId)
                }
                return (
                    .split(id: id, direction: direction, ratio: ratio, before: nextBefore, after: after),
                    result.fallbackFocusPaneId ?? after.firstLeafPaneId
                )
            }
            if after.contains(paneId: paneId) {
                let result = after.removing(paneId: paneId)
                guard let nextAfter = result.node else {
                    return (before, before.lastLeafPaneId)
                }
                return (
                    .split(id: id, direction: direction, ratio: ratio, before: before, after: nextAfter),
                    result.fallbackFocusPaneId ?? before.lastLeafPaneId
                )
            }
            return (self, nil)
        }
    }

    public func updatingRatio(splitId: String, ratio: Double) -> K9TerminalSplitNode {
        let clampedRatio = Self.clampRatio(ratio)
        switch self {
        case .leaf:
            return self
        case .split(let id, let direction, let existingRatio, let before, let after):
            if id == splitId {
                return .split(
                    id: id,
                    direction: direction,
                    ratio: clampedRatio,
                    before: before,
                    after: after
                )
            }
            let updatedBefore = before.updatingRatio(splitId: splitId, ratio: clampedRatio)
            let updatedAfter = after.updatingRatio(splitId: splitId, ratio: clampedRatio)
            if updatedBefore == before && updatedAfter == after {
                return self
            }
            return .split(
                id: id,
                direction: direction,
                ratio: existingRatio,
                before: updatedBefore,
                after: updatedAfter
            )
        }
    }

    public func boundaryBlockIds(
        forSplitId splitId: String
    ) -> (beforeBlockId: String, afterBlockId: String, direction: K9SplitDirection)? {
        switch self {
        case .leaf:
            return nil
        case .split(let id, let direction, _, let before, let after):
            if id == splitId {
                return (before.lastLeafPaneId, after.firstLeafPaneId, direction)
            }
            if let found = before.boundaryBlockIds(forSplitId: splitId) {
                return found
            }
            return after.boundaryBlockIds(forSplitId: splitId)
        }
    }

    public func mappingLeaves(_ transform: (String) -> String) -> K9TerminalSplitNode {
        switch self {
        case .leaf(let paneId):
            return .leaf(paneId: transform(paneId))
        case .split(let id, let direction, let ratio, let before, let after):
            return .split(
                id: id,
                direction: direction,
                ratio: ratio,
                before: before.mappingLeaves(transform),
                after: after.mappingLeaves(transform)
            )
        }
    }

    static func clampRatio(_ ratio: Double) -> Double {
        guard ratio.isFinite else { return 0.5 }
        return min(max(ratio, 0.05), 0.95)
    }
}

public struct K9TerminalTabLayout: Equatable, Sendable {
    public var root: K9TerminalSplitNode
    public var focusedPaneId: String
    public var zoomedPaneId: String?

    public init(
        root: K9TerminalSplitNode,
        focusedPaneId: String,
        zoomedPaneId: String? = nil
    ) {
        self.root = root
        self.focusedPaneId = root.contains(paneId: focusedPaneId) ? focusedPaneId : root.firstLeafPaneId
        if let zoomedPaneId, root.contains(paneId: zoomedPaneId) {
            self.zoomedPaneId = zoomedPaneId
        } else {
            self.zoomedPaneId = nil
        }
    }

    public init(singlePaneId: String) {
        self.root = .leaf(paneId: singlePaneId)
        self.focusedPaneId = singlePaneId
        self.zoomedPaneId = nil
    }

    public var paneCount: Int {
        root.paneCount
    }

    public var leafPaneIds: [String] {
        root.leafPaneIds
    }
}

struct RexWindowLayoutSnapshot: Equatable, Sendable {
    let windowId: String
    let root: K9TerminalSplitNode
    let focusedBlockId: String
    let zoomedBlockId: String?
    let revision: Int?

    var blockIds: [String] {
        root.leafPaneIds
    }

    static func parse(from view: [String: Any], windowId: String) -> RexWindowLayoutSnapshot? {
        let windows = view["windows"] as? [[String: Any]] ?? []
        guard let window = windows.first(where: { $0["window_id"] as? String == windowId }) else {
            return nil
        }
        return parse(windowValue: window, revision: RexJSON.int(view["revision"]))
    }

    static func parse(windowValue window: [String: Any], revision: Int? = nil) -> RexWindowLayoutSnapshot? {
        guard let windowId = window["window_id"] as? String, !windowId.isEmpty else {
            return nil
        }
        let layers = window["layers"] as? [[String: Any]] ?? []
        let tiledLayer = layers.first(where: { ($0["kind"] as? String) == "tiled" }) ?? layers.first
        let parsedRoot: K9TerminalSplitNode? = {
            if let layoutObject = tiledLayer?["layout"] as? [String: Any],
               let node = parseLayoutNode(layoutObject)
            {
                return node
            }
            if let focused = window["focused_block_id"] as? String, !focused.isEmpty {
                return .leaf(paneId: focused)
            }
            if let blocks = tiledLayer?["blocks"] as? [[String: Any]],
               let firstBlock = blocks.first(where: { ($0["block_id"] as? String)?.isEmpty == false }),
               let blockId = firstBlock["block_id"] as? String
            {
                return .leaf(paneId: blockId)
            }
            return nil
        }()
        guard let root = parsedRoot else { return nil }

        let focusedCandidate = window["focused_block_id"] as? String
        let focusedBlockId: String = {
            if let focusedCandidate, !focusedCandidate.isEmpty, root.contains(paneId: focusedCandidate) {
                return focusedCandidate
            }
            return root.firstLeafPaneId
        }()

        let zoomedCandidate = (window["tiled_zoomed_block_id"] as? String)
            ?? (window["zoomed_block_id"] as? String)
        let zoomedBlockId: String? = {
            if let zoomedCandidate, !zoomedCandidate.isEmpty, root.contains(paneId: zoomedCandidate) {
                return zoomedCandidate
            }
            return nil
        }()

        return RexWindowLayoutSnapshot(
            windowId: windowId,
            root: root,
            focusedBlockId: focusedBlockId,
            zoomedBlockId: zoomedBlockId,
            revision: revision
        )
    }

    static func allBlockIds(in window: [String: Any]) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        if let snapshot = parse(windowValue: window) {
            for blockId in snapshot.blockIds where !blockId.isEmpty && seen.insert(blockId).inserted {
                result.append(blockId)
            }
        }
        for layer in window["layers"] as? [[String: Any]] ?? [] {
            for block in layer["blocks"] as? [[String: Any]] ?? [] {
                if let blockId = block["block_id"] as? String, !blockId.isEmpty, seen.insert(blockId).inserted {
                    result.append(blockId)
                }
            }
        }
        if let focused = window["focused_block_id"] as? String, !focused.isEmpty, seen.insert(focused).inserted {
            result.append(focused)
        }
        return result
    }

    private static func parseLayoutNode(_ object: [String: Any]) -> K9TerminalSplitNode? {
        if let blockId = object["block_id"] as? String, !blockId.isEmpty {
            return .leaf(paneId: blockId)
        }
        if let split = object["split"] as? [String: Any] {
            let splitId = (split["split_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
            let rawDirection = split["direction"] as? String
            let direction: K9SplitDirection = rawDirection == "vertical" ? .vertical : .horizontal
            let ratio = K9TerminalSplitNode.clampRatio(doubleValue(split["ratio"]) ?? 0.5)
            let before = (split["before"] as? [String: Any]).flatMap(parseLayoutNode)
            let after = (split["after"] as? [String: Any]).flatMap(parseLayoutNode)
            if let before, let after {
                return .split(
                    id: splitId,
                    direction: direction,
                    ratio: ratio,
                    before: before,
                    after: after
                )
            }
            return before ?? after
        }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            return number.doubleValue
        }
        if let double = value as? Double {
            return double
        }
        return nil
    }
}

enum K9TerminalPathNormalizer {
    static func normalizeWorkingDirectory(_ raw: String?, expandsTilde: Bool = true) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let extractedPath: String
        if trimmed.lowercased().hasPrefix("file://") {
            if let url = URL(string: trimmed), url.isFileURL {
                extractedPath = url.path
            } else {
                let withoutScheme = String(trimmed.dropFirst("file://".count))
                guard let slashIndex = withoutScheme.firstIndex(of: "/") else {
                    return nil
                }
                let rawPath = String(withoutScheme[slashIndex...])
                extractedPath = rawPath.removingPercentEncoding ?? rawPath
            }
        } else if expandsTilde, trimmed == "~" || trimmed.hasPrefix("~/") {
            extractedPath = (trimmed as NSString).expandingTildeInPath
        } else {
            extractedPath = trimmed
        }

        guard extractedPath.hasPrefix("/") else { return nil }
        if extractedPath.count > 1, extractedPath.hasSuffix("/") {
            var result = extractedPath
            while result.count > 1, result.hasSuffix("/") {
                result.removeLast()
            }
            return result
        }
        return extractedPath
    }

    static func abbreviatingHome(in path: String, home rawHome: String? = nil) -> String {
        let home = normalizeWorkingDirectory(rawHome)
            ?? normalizeWorkingDirectory(NSHomeDirectory())
            ?? NSHomeDirectory()
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    static func normalizeLocalDirectory(_ raw: String?) -> String? {
        guard let path = normalizeWorkingDirectory(raw) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return path
    }
}
