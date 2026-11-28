import Foundation
import XCTest
@testable import BacktraceCore
@testable import Backtrace

final class BacktraceAppTests: XCTestCase {
    @MainActor
    func testAppearancePreferencePersists() throws {
        let suiteName = "BacktraceTests.Appearance.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = SettingsStore(defaults: defaults)
        XCTAssertEqual(settings.appearance, .system)

        settings.appearance = .dark
        XCTAssertEqual(SettingsStore(defaults: defaults).appearance, .dark)

        settings.appearance = .light
        XCTAssertEqual(SettingsStore(defaults: defaults).appearance, .light)
    }

    @MainActor
    func testSessionTagsPersistMultipleAssignmentsAndStayUnique() throws {
        let suiteName = "BacktraceTests.Tags.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session = testSession(id: "tagged-session")
        let store = SessionStore(settings: SettingsStore(defaults: defaults), defaults: defaults)
        let important = try XCTUnwrap(
            store.createTag(named: "Important", color: .orange, assigningTo: session)
        )
        let followUp = try XCTUnwrap(
            store.createTag(named: "Follow Up", color: .blue, assigningTo: session)
        )

        XCTAssertEqual(Set(store.tags(for: session).map(\.id)), [important.id, followUp.id])

        let duplicate = try XCTUnwrap(
            store.createTag(named: "  important  ", color: .pink, assigningTo: session)
        )
        XCTAssertEqual(duplicate.id, important.id)
        XCTAssertEqual(store.tags.count, 2)

        let restored = SessionStore(settings: SettingsStore(defaults: defaults), defaults: defaults)
        XCTAssertEqual(Set(restored.tags(for: session).map(\.name)), ["Follow Up", "Important"])

        restored.toggleTag(important, for: session)
        XCTAssertEqual(restored.tags(for: session).map(\.id), [followUp.id])
        restored.deleteTag(followUp)
        XCTAssertTrue(restored.tags(for: session).isEmpty)

        let finalStore = SessionStore(settings: SettingsStore(defaults: defaults), defaults: defaults)
        XCTAssertEqual(finalStore.tags.map(\.name), ["Important"])
        XCTAssertTrue(finalStore.tags(for: session).isEmpty)
    }

    @MainActor
    func testClaudeConfigDirectorySettingsPersistAndSeparateAddedFromHidden() throws {
        let suiteName = "BacktraceTests.ClaudeConfig.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = SettingsStore(defaults: defaults)
        settings.addClaudeConfigDirectory(URL(fileURLWithPath: "/tmp/profiles/.claude-work", isDirectory: true))
        settings.addClaudeConfigDirectory(URL(fileURLWithPath: "/tmp/profiles/.claude-work", isDirectory: true))
        XCTAssertEqual(settings.addedClaudeConfigDirectories, ["/tmp/profiles/.claude-work"])

        let restored = SettingsStore(defaults: defaults)
        XCTAssertEqual(restored.addedClaudeConfigDirectories, ["/tmp/profiles/.claude-work"])

        restored.removeClaudeConfigDirectory(
            ClaudeConfigDirectory(
                url: URL(fileURLWithPath: "/tmp/profiles/.claude-work", isDirectory: true),
                source: .added,
                isDefault: false
            )
        )
        XCTAssertTrue(restored.addedClaudeConfigDirectories.isEmpty)
        XCTAssertTrue(restored.hiddenClaudeConfigDirectories.isEmpty)

        // Removing a directory Backtrace resolves on its own hides it instead,
        // because the next scan would otherwise bring it straight back.
        let fromEnvironment = ClaudeConfigDirectory(
            url: URL(fileURLWithPath: "/tmp/profiles/.claude-client", isDirectory: true),
            source: .environment,
            isDefault: false
        )
        restored.removeClaudeConfigDirectory(fromEnvironment)
        XCTAssertEqual(
            SettingsStore(defaults: defaults).hiddenClaudeConfigDirectories,
            ["/tmp/profiles/.claude-client"]
        )

        restored.addClaudeConfigDirectory(fromEnvironment.url)
        XCTAssertTrue(restored.hiddenClaudeConfigDirectories.isEmpty)
        restored.removeClaudeConfigDirectory(fromEnvironment)
        restored.restoreHiddenClaudeConfigDirectories()
        XCTAssertTrue(SettingsStore(defaults: defaults).hiddenClaudeConfigDirectories.isEmpty)
    }

    @MainActor
    func testRefreshQueuesConfigChangesMadeDuringAnActiveScan() async throws {
        let suiteName = "BacktraceTests.RefreshQueue.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = SettingsStore(defaults: defaults)
        let scanner = PausingSessionScanner()
        let store = SessionStore(settings: settings, scanner: scanner, defaults: defaults)
        let initialRefresh = Task { await store.refresh() }
        await scanner.waitUntilFirstScanStarts()

        let added = URL(fileURLWithPath: "/tmp/profiles/.claude-work", isDirectory: true)
        settings.addClaudeConfigDirectory(added)
        await store.refresh()
        await scanner.resumeFirstScan()
        await initialRefresh.value

        let snapshots = await scanner.addedDirectorySnapshots()
        XCTAssertEqual(snapshots, [[], [added.path]])
        XCTAssertEqual(store.claudeConfigDirectories.map(\.url.path), [added.path])
        XCTAssertFalse(store.isScanning)
    }

    private func testSession(id: String) -> AssistantSession {
        AssistantSession(
            assistant: .codex,
            sessionID: id,
            title: "Tagged session",
            summary: nil,
            projectPath: "/tmp",
            gitBranch: nil,
            model: nil,
            createdAt: nil,
            updatedAt: Date(),
            messageCount: nil,
            fileSize: 0,
            sourceURL: URL(fileURLWithPath: "/tmp/\(id).jsonl"),
            sourceFormat: .codexJSONL,
            isArchived: false
        )
    }
}

private actor PausingSessionScanner: SessionScanning {
    private var addedSnapshots: [[String]] = []
    private var firstScanContinuation: CheckedContinuation<Void, Never>?

    func scan(
        addedClaudeConfigDirectories: [String],
        hiddenClaudeConfigDirectories: Set<String>
    ) async -> ScanResult {
        addedSnapshots.append(addedClaudeConfigDirectories)
        if addedSnapshots.count == 1 {
            await withCheckedContinuation { continuation in
                firstScanContinuation = continuation
            }
        }

        let directories = addedClaudeConfigDirectories.map { path in
            ClaudeConfigDirectory(
                url: URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL,
                source: .added,
                isDefault: false
            )
        }
        return ScanResult(
            installations: [],
            sessions: [],
            claudeConfigDirectories: directories,
            warnings: []
        )
    }

    func waitUntilFirstScanStarts() async {
        while addedSnapshots.isEmpty {
            await Task.yield()
        }
    }

    func resumeFirstScan() {
        let continuation = firstScanContinuation
        firstScanContinuation = nil
        continuation?.resume()
    }

    func addedDirectorySnapshots() -> [[String]] {
        addedSnapshots
    }
}
