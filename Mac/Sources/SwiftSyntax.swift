import Foundation

@MainActor
final class SwiftSyntax {
    private var process: Process?

    func stop() {
        if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    func check(_ source: Data) async throws {
        try Task.checkCancellation()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rova-syntax-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Input.swift")
        try source.write(to: file)

        // The reviewed file is passed as data to a fixed parser invocation.
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
        compiler.arguments = ["-frontend", "-parse", file.path]
        compiler.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C", "TMPDIR": folder.path]
        compiler.currentDirectoryURL = folder
        compiler.standardInput = FileHandle.nullDevice
        compiler.standardOutput = FileHandle.nullDevice
        compiler.standardError = FileHandle.nullDevice

        process = compiler
        defer { process = nil }
        let timeout = Task {
            try await Task.sleep(for: .seconds(15))
            stop()
        }
        defer { timeout.cancel() }
        let result = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Int32, Bool), Error>) in
            compiler.terminationHandler = { process in
                continuation.resume(returning: (process.terminationStatus, process.terminationReason == .uncaughtSignal))
            }
            do { try compiler.run() }
            catch { continuation.resume(throwing: error) }
        }
        try Task.checkCancellation()
        if result.1 { throw RovaError("The Swift parser exceeded its time limit or exited unexpectedly.") }
        guard result.0 == 0 else {
            throw RovaError("Swift syntax check failed. Run swiftc -frontend -parse in Terminal to see diagnostics.")
        }
    }
}
