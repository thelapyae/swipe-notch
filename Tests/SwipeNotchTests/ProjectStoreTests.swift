import Foundation
import XCTest
@testable import SwipeNotch

final class ProjectStoreTests: XCTestCase {
    func testFoldersPersistAndRemovingSelectionFallsBackToHome() async throws {
        try await MainActor.run {
            let suite = "SwipeNotchTests." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: folder)
            }
            let store = ProjectStore(defaults: defaults)
            let normalized = folder.resolvingSymlinksInPath().standardizedFileURL
            store.add(folder)
            store.add(normalized)
            XCTAssertEqual(store.folders, [normalized])
            store.select(normalized, for: .codex)
            let restored = ProjectStore(defaults: defaults)
            XCTAssertEqual(restored.folder(for: .codex), normalized)
            XCTAssertNil(restored.folder(for: .claude))
            let first = TerminalSessionKey(agent: .codex, directory: normalized)
            let duplicate = TerminalSessionKey(agent: .codex, directory: normalized)
            XCTAssertNotEqual(first, duplicate)
            let account = restored.addCodexAccount()
            XCTAssertEqual(account, "Account 1")
            XCTAssertTrue(restored.renameCodexAccount(account, to: "Work"))
            XCTAssertEqual(ProjectStore(defaults: defaults).displayName(for: account), "Work")
            XCTAssertTrue(restored.renameDefaultCodexAccount(to: "Personal"))
            XCTAssertEqual(ProjectStore(defaults: defaults).defaultCodexAccountName, "Personal")
            XCTAssertEqual(ProjectStore.codexHome(for: account), ProjectStore.codexHome(for: "Account 1"))
            XCTAssertEqual(ProjectStore(defaults: defaults).selectedCodexAccount, account)
            XCTAssertNotEqual(first.codexAccount, TerminalSessionKey(agent: .codex, directory: normalized, codexAccount: account).codexAccount)
            restored.selectCodexAccount(nil)
            XCTAssertNil(ProjectStore(defaults: defaults).selectedCodexAccount)
            restored.remove(normalized)
            XCTAssertNil(ProjectStore(defaults: defaults).folder(for: .codex))
        }
    }
}
