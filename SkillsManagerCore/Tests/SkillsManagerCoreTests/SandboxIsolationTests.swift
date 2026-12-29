import Foundation
import Testing
@testable import SkillsManagerCore

// Sandbox mode (SKILLS_MANAGER_HOME) must never read, change or delete the
// real user's data. These tests use throwaway folders only.

private func makeSandbox() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "sandbox-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func environmentOverrideSandboxesTheApp() {
    let paths = ClaudePaths(environment: ["SKILLS_MANAGER_HOME": "/fake/home"])
    #expect(paths.isSandboxed)
    #expect(paths.home.path == "/fake/home")
}

@Test func withoutOverrideTheAppIsNotSandboxed() {
    let paths = ClaudePaths(environment: [:])
    #expect(!paths.isSandboxed)
    #expect(paths.home.path == FileManager.default.homeDirectoryForCurrentUser.path)
}

@Test func sandboxedUsageHistoryLivesInsideTheSandbox() {
    let paths = ClaudePaths(environment: ["SKILLS_MANAGER_HOME": "/fake/home"])
    #expect(paths.usageStoreFile.path == "/fake/home/Library/Application Support/Skills Manager/usage-events.json")
}

/// Existing histories must keep being found after the path moved into ClaudePaths.
@Test func normalUsageHistoryStaysWhereItAlwaysWas() {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    #expect(ClaudePaths(environment: [:]).usageStoreFile.path
        == base.appending(path: "Skills Manager/usage-events.json").path)
}

@Test func normalModeUsesTheStandardSettings() {
    #expect(ClaudePaths(environment: [:]).makeDefaults() === UserDefaults.standard)
}

/// Removes the throwaway settings a test created.
private func discardSettings(_ paths: ClaudePaths) {
    let suite = paths.sandboxDefaultsSuite
    paths.makeDefaults().removePersistentDomain(forName: suite)
    CFPreferencesAppSynchronize(suite as CFString)
    // The preferences system leaves an empty file behind.
    try? FileManager.default.removeItem(at: FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Preferences/\(suite).plist"))
}

@Test func sandboxedSettingsAreSeparateAndRemembered() throws {
    let home = try makeSandbox()
    let paths = ClaudePaths(home: home)
    defer { discardSettings(paths); try? FileManager.default.removeItem(at: home) }
    let key = "sandboxIsolationTest-\(UUID().uuidString)"

    paths.makeDefaults().set("sandbox", forKey: key)

    #expect(UserDefaults.standard.object(forKey: key) == nil)
    #expect(ClaudePaths(home: home).makeDefaults().string(forKey: key) == "sandbox")
}

@Test func sandboxedSettingsDoNotSeeTheRealOnes() throws {
    let home = try makeSandbox()
    let paths = ClaudePaths(home: home)
    let key = "sandboxIsolationTest-\(UUID().uuidString)"
    UserDefaults.standard.set(["/real/folder"], forKey: key)
    defer {
        UserDefaults.standard.removeObject(forKey: key)
        discardSettings(paths); try? FileManager.default.removeItem(at: home)
    }
    #expect(paths.makeDefaults().object(forKey: key) == nil)
}

@Test func twoSandboxesDoNotShareSettings() throws {
    let a = try makeSandbox(), b = try makeSandbox()
    let first = ClaudePaths(home: a), second = ClaudePaths(home: b)
    defer {
        for paths in [first, second] { discardSettings(paths) }
        for url in [a, b] { try? FileManager.default.removeItem(at: url) }
    }
    first.makeDefaults().set(true, forKey: "recommendationsDismissed")
    #expect(!second.makeDefaults().bool(forKey: "recommendationsDismissed"))
}

@Test func sandboxedInstallCommandsGetTheSandboxAsHome() async throws {
    let home = try makeSandbox()
    defer { try? FileManager.default.removeItem(at: home) }
    let runner = ShellCommandRunner(paths: ClaudePaths(home: home))
    let result = await runner.run(["printenv", "HOME"], timeout: 20)
    #expect(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == home.path)
}

/// These variables point tools at real folders regardless of HOME.
@Test func sandboxedInstallCommandsDropVariablesThatPointAtRealFolders() {
    let base = ["PATH": "/usr/bin", "HOME": "/Users/real", "CLAUDE_CONFIG_DIR": "/Users/real/.claude",
                "XDG_STATE_HOME": "/Users/real/.state", "XDG_CONFIG_HOME": "/Users/real/.config",
                "ZDOTDIR": "/Users/real/.zsh"]
    let env = ShellCommandRunner.environment(base: base, paths: ClaudePaths(home: URL(fileURLWithPath: "/fake/home")))
    #expect(env["HOME"] == "/fake/home")
    #expect(env["PATH"] == "/usr/bin")
    #expect(!env.values.contains { $0.hasPrefix("/Users/real") })
}

@Test func normalInstallCommandsKeepTheUsersEnvironment() {
    let base = ["HOME": "/Users/real", "CLAUDE_CONFIG_DIR": "/Users/real/.claude", "ZDOTDIR": "/Users/real/.zsh"]
    let env = ShellCommandRunner.environment(base: base, paths: ClaudePaths(environment: [:]))
    for (key, value) in base { #expect(env[key] == value) }
}
