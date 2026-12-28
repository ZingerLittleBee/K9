import Foundation
import Observation

@Observable
@MainActor
public final class ProjectDraftCenter {
    public private(set) var drafts: [String: ProjectDocumentDraft] = [:]
    public private(set) var provider: String?
    public private(set) var lostProjectIds: Set<String> = []
    public private(set) var pendingDismissals: Set<String> = []
    public var openEditorProjectId: String?
    public var openPanelRequest: String?
    private var notesByProject: [String: String] = [:]

    @ObservationIgnored private var observedStatus: [String: (jobId: String, status: String)] = [:]
    @ObservationIgnored private var observedServer: String?
    @ObservationIgnored private var dismissing: Set<String> = []

    public static let notesLimit = 8000

    private static let scaffoldOutline =
        "## What the product is ## Repositories and how they relate ## Cross-repository contracts ## Conventions"

    public init() {}

    public func notes(for projectId: String) -> String {
        if let value = notesByProject[projectId] {
            return value
        }
        guard !K9DemoMode.isEnabled else { return "" }
        return UserDefaults.standard.string(forKey: Self.notesKey(projectId)) ?? ""
    }

    public func setNotes(_ value: String, for projectId: String) {
        guard notes(for: projectId) != value else { return }
        notesByProject[projectId] = value
        guard !K9DemoMode.isEnabled else { return }
        if value.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.notesKey(projectId))
        } else {
            UserDefaults.standard.set(value, forKey: Self.notesKey(projectId))
        }
    }

    public func clearNotes(for projectId: String) {
        notesByProject[projectId] = ""
        guard !K9DemoMode.isEnabled else { return }
        UserDefaults.standard.removeObject(forKey: Self.notesKey(projectId))
    }

    public func clearLost(_ projectId: String) {
        lostProjectIds.remove(projectId)
    }

    public static func notesTooLong(_ notes: String) -> Bool {
        notes.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > notesLimit
    }

    public static func isScaffoldOnly(_ text: String) -> Bool {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard let regex = try? NSRegularExpression(pattern: "<!--([\\s\\S]*?)-->") else { return false }
        let range = NSRange(normalized.startIndex..., in: normalized)
        let outside = regex.stringByReplacingMatches(in: normalized, range: range, withTemplate: "")
        guard outside.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return regex.matches(in: normalized, range: range).allSatisfy { match in
            guard let bodyRange = Range(match.range(at: 1), in: normalized) else { return false }
            return isScaffoldComment(String(normalized[bodyRange]))
        }
    }

    private static func isScaffoldComment(_ body: String) -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("Shared project document for") {
            return true
        }
        return trimmed.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression) == scaffoldOutline
    }

    private static func notesKey(_ projectId: String) -> String {
        "k9.projectDraftNotes.\(projectId)"
    }

    func observe(_ incoming: ServerSnapshot, store: K9Store) {
        let server = "\(incoming.pid)|\(incoming.startedAt)"
        let restarted = observedServer != nil && observedServer != server
        observedServer = server
        let existing = Set((incoming.projects ?? []).map(\.id))
        var byProject: [String: ProjectDocumentDraft] = [:]
        for draft in incoming.projectDrafts {
            byProject[draft.projectId] = draft
        }
        for (projectId, seen) in observedStatus where seen.status == "running" {
            if let current = byProject[projectId], current.jobId == seen.jobId {
                guard current.isReady || current.isFailed, openEditorProjectId != projectId else { continue }
                let name = incoming.projects?.first(where: { $0.id == projectId })?.name ?? projectId
                store.noticeMessage = current.isReady
                    ? String(localized: "The document draft for “\(name)” is ready. Open it in Settings › Projects.")
                    : String(localized: "Couldn't draft the document for “\(name)”.")
            } else if restarted, existing.contains(projectId) {
                lostProjectIds.insert(projectId)
            }
        }
        for jobId in pendingDismissals where !dismissing.contains(jobId) {
            if let job = incoming.projectDrafts.first(where: { $0.jobId == jobId }) {
                if !job.isRunning {
                    store.dismissProjectDraft(projectId: job.projectId, jobId: jobId)
                }
            } else {
                pendingDismissals.remove(jobId)
            }
        }
        observedStatus = byProject.mapValues { (jobId: $0.jobId, status: $0.status) }
        if drafts != byProject {
            drafts = byProject
        }
        if provider != incoming.projectDraftProvider {
            provider = incoming.projectDraftProvider
        }
    }

    func forgetObserved(_ projectId: String) {
        observedStatus[projectId] = nil
    }

    func beginDismissal(_ jobId: String) {
        dismissing.insert(jobId)
        pendingDismissals.insert(jobId)
    }

    func endDismissal(_ jobId: String, succeeded: Bool) {
        dismissing.remove(jobId)
        if succeeded, !drafts.values.contains(where: { $0.jobId == jobId }) {
            pendingDismissals.remove(jobId)
        }
    }
}

extension K9Store {
    public var projectDraftProvider: String? {
        projectDraftCenter.provider
    }

    public func projectDraft(for projectId: String) -> ProjectDocumentDraft? {
        projectDraftCenter.drafts[projectId]
    }

    public func startProjectDraft(projectId: String, notes: String, currentText: String) async -> ProjectDocumentDraft? {
        var payload: [String: JSONValue] = [
            "project_id": .string(projectId),
            "current_text": .string(currentText)
        ]
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNotes.isEmpty {
            payload["notes"] = .string(trimmedNotes)
        }
        let failure = String(localized: "Couldn't start the draft.")
        do {
            let response = try await client.send(action: .draftProjectDocument, payload: payload, timeoutSeconds: 15.0)
            if response.ok == true, let draft = response.data?["draft"]?.decoded(as: ProjectDocumentDraft.self) {
                return draft
            }
            errorMessage = K9Failure.message(failure, reason: response.error)
            return nil
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return nil
        }
    }

    public func stopProjectDraft(projectId: String) async {
        let failure = String(localized: "Couldn't stop the draft.")
        do {
            let response = try await client.send(
                action: .stopProjectDocumentDraft,
                payload: ["project_id": .string(projectId)],
                timeoutSeconds: 10.0
            )
            if response.ok != true {
                errorMessage = K9Failure.message(failure, reason: response.error)
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
    }

    public func loadProjectDraftResult(projectId: String, jobId: String) async -> ProjectDocumentDraftResult? {
        let failure = String(localized: "Couldn't load the draft.")
        do {
            let response = try await client.send(
                action: .getProjectDocumentDraft,
                payload: ["project_id": .string(projectId), "job_id": .string(jobId)],
                timeoutSeconds: 15.0
            )
            if response.ok == true,
               let result = response.data?.decoded(as: ProjectDocumentDraftResult.self),
               result.text != nil {
                return result
            }
            errorMessage = K9Failure.message(failure, reason: response.error)
            return nil
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return nil
        }
    }

    public func dismissProjectDraft(projectId: String, jobId: String) {
        let center = projectDraftCenter
        center.forgetObserved(projectId)
        center.beginDismissal(jobId)
        Task {
            var succeeded = false
            do {
                let response = try await client.send(
                    action: .dismissProjectDocumentDraft,
                    payload: ["project_id": .string(projectId), "job_id": .string(jobId)],
                    timeoutSeconds: 15.0
                )
                succeeded = response.ok == true
            } catch {
                succeeded = false
            }
            center.endDismissal(jobId, succeeded: succeeded)
        }
    }
}
