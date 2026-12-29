import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct CommandResult: Sendable, Equatable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool
    public init(status: Int32, stdout: String, stderr: String, timedOut: Bool) {
        self.status = status; self.stdout = stdout; self.stderr = stderr; self.timedOut = timedOut
    }
    public var combinedOutput: String { [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n") }
}

public protocol CommandRunner: Sendable {
    func run(_ argv: [String], timeout: TimeInterval) async -> CommandResult
}

/// Lock-protected flag set by the timeout work item and read from the process's
/// termination handler. Swift 6 strict concurrency won't let a `@Sendable`
/// closure capture `DispatchWorkItem` (it isn't `Sendable`), so the timeout
/// signal is carried through this small `@unchecked Sendable` box instead of
/// inspecting `timer.isCancelled` inside `terminationHandler`.
private final class TimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func markTimedOut() { lock.lock(); flag = true; lock.unlock() }
    var didTimeOut: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}

/// Thread-safe byte accumulator fed by a pipe's `readabilityHandler`. A pipe's
/// kernel buffer is ~64 KB; a child that writes more than that before exiting
/// blocks on write until something drains the pipe, so we must read
/// continuously while the process runs rather than only once at exit.
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ chunk: Data) { lock.lock(); data.append(chunk); lock.unlock() }
    func drain() -> Data { lock.lock(); defer { lock.unlock() }; return data }
}

/// Runs argv through the user's login shell so `npx`/`claude` resolve exactly
/// as in Terminal. Spinners suppressed via NO_COLOR/CI/TERM.
/// In sandbox mode the commands get the sandbox as their home folder, so an
/// install can't change the user's real skills and plugins.
public struct ShellCommandRunner: CommandRunner {
    private let paths: ClaudePaths

    public init(paths: ClaudePaths = ClaudePaths()) { self.paths = paths }

    static func environment(base: [String: String], paths: ClaudePaths) -> [String: String] {
        var env = base
        env["NO_COLOR"] = "1"; env["CI"] = "1"; env["TERM"] = "dumb"; env["FORCE_COLOR"] = "0"
        guard paths.isSandboxed else { return env }
        env["HOME"] = paths.home.path
        // These would send `claude`, `npx skills` or zsh back to real folders.
        for key in env.keys where key == "CLAUDE_CONFIG_DIR" || key == "ZDOTDIR" || key.hasPrefix("XDG_") {
            env[key] = nil
        }
        return env
    }

    public func run(_ argv: [String], timeout: TimeInterval) async -> CommandResult {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lic", argv.map(Self.quote).joined(separator: " ")]
            process.environment = Self.environment(base: ProcessInfo.processInfo.environment, paths: paths)
            let out = Pipe(), err = Pipe()
            process.standardOutput = out; process.standardError = err
            process.standardInput = FileHandle.nullDevice

            let timedOutFlag = TimeoutFlag()
            let timer = DispatchWorkItem {
                if process.isRunning {
                    timedOutFlag.markTimedOut()
                    process.terminate()
                    // Escalate to SIGKILL if the process ignores SIGTERM (or is
                    // stuck, e.g. a daemonised child keeps the parent's group
                    // alive). Checked again after the grace period so a process
                    // that exits promptly from terminate() is left alone.
                    DispatchQueue.global().asyncAfter(deadline: .now() + 5.0) {
                        if process.isRunning {
                            kill(process.processIdentifier, SIGKILL)
                        }
                    }
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)

            // A pipe's kernel buffer is ~64 KB; a child that writes more than that
            // before exiting blocks on write until the pipe is drained. Reading only
            // once in terminationHandler (via readDataToEndOfFile) is too late for
            // that case — the child never reaches exit, so terminationHandler never
            // fires, and the call hangs until the timeout. Draining continuously via
            // readabilityHandler while the process runs avoids that.
            let outBuffer = OutputBuffer()
            let errBuffer = OutputBuffer()
            // Signaled once each pipe's readabilityHandler observes EOF (an empty
            // read), so terminationHandler can wait for "all output drained"
            // instead of racing readDataToEndOfFile against data that hasn't
            // arrived yet.
            let outEOF = DispatchSemaphore(value: 0)
            let errEOF = DispatchSemaphore(value: 0)
            out.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty { handle.readabilityHandler = nil; outEOF.signal() } else { outBuffer.append(chunk) }
            }
            err.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty { handle.readabilityHandler = nil; errEOF.signal() } else { errBuffer.append(chunk) }
            }

            process.terminationHandler = { p in
                // Note: we deliberately don't call timer.cancel() here — Swift 6
                // strict concurrency forbids a `@Sendable` closure (terminationHandler)
                // from capturing `DispatchWorkItem`, which isn't Sendable. Letting the
                // timer fire after a normal exit is harmless: it checks
                // process.isRunning (false by then) and no-ops.
                //
                // EOF normally arrives promptly: we close our own copy of each
                // pipe's write end right after `run()` below, so once the child
                // (and any non-daemonised descendants) exit and close theirs,
                // the read end sees EOF. A daemonised grandchild that inherited
                // the write end can still hold it open indefinitely though, so
                // this wait is bounded rather than calling readDataToEndOfFile
                // (which would block forever in that case) or waiting unbounded
                // on the semaphore. Both waits share one absolute deadline (not
                // two independent 1 s relative waits) so a hang on stdout
                // doesn't cost stderr its own extra second on top.
                let drainDeadline = DispatchTime.now() + 1.0
                _ = outEOF.wait(timeout: drainDeadline)
                _ = errEOF.wait(timeout: drainDeadline)
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                let o = String(decoding: outBuffer.drain(), as: UTF8.self)
                let e = String(decoding: errBuffer.drain(), as: UTF8.self)
                continuation.resume(returning: CommandResult(status: p.terminationStatus, stdout: o, stderr: e, timedOut: timedOutFlag.didTimeOut))
            }
            do {
                try process.run()
                // The child has its own dup'd copies of the pipe fds; closing
                // ours here means the read end can see EOF as soon as every
                // process holding a write-end copy (the child and any of its
                // own non-daemonised children) closes it, rather than waiting
                // on us to also drop our reference at some later point.
                try? out.fileHandleForWriting.close()
                try? err.fileHandleForWriting.close()
            } catch {
                timer.cancel()
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                continuation.resume(returning: CommandResult(status: 127, stdout: "", stderr: error.localizedDescription, timedOut: false))
            }
        }
    }

    static func quote(_ s: String) -> String {
        if s.range(of: #"^[A-Za-z0-9_./:@=,+-]+$"#, options: .regularExpression) != nil { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Preconditions (spec §6): is a tool on the login-shell PATH?
public enum ToolCheck {
    public static func resolves(_ tool: String, runner: CommandRunner) async -> Bool {
        await runner.run(["command", "-v", tool], timeout: 10).status == 0
    }
}
