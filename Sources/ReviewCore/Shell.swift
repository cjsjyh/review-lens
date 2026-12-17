import Foundation

public struct ShellResult {
    public let status: Int32
    public let stdout: String
    public let stderr: String
}

public enum ShellError: LocalizedError {
    case notFound(String)
    case failed(command: String, status: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .notFound(let name):
            return "'\(name)' 명령을 찾을 수 없습니다. 설치되어 있는지, PATH에 있는지 확인하세요."
        case .failed(let command, let status, let stderr):
            let msg = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(command) 실행 실패 (exit \(status))\n\(msg)"
        }
    }
}

/// Runs external tools (git, gh, claude).
/// A GUI app launched from Finder does not inherit the login shell PATH,
/// so common install locations are added explicitly.
public enum Shell {
    public static let searchPaths: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths = [
            "\(home)/.local/bin",
            "\(home)/.claude/local",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ]
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for p in envPath.split(separator: ":").map(String.init) where !paths.contains(p) {
                paths.append(p)
            }
        }
        return paths
    }()

    public static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPaths.joined(separator: ":")
        // The claude CLI needs USER to find its stored login; make sure the basics are always set.
        if env["USER"] == nil { env["USER"] = NSUserName() }
        if env["LOGNAME"] == nil { env["LOGNAME"] = NSUserName() }
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        return env
    }

    public static func which(_ name: String) -> String? {
        if name.hasPrefix("/") { return FileManager.default.isExecutableFile(atPath: name) ? name : nil }
        for dir in searchPaths {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    /// Runs a tool and collects its output. `onStdoutLine` receives each stdout line as it arrives.
    public static func run(
        _ tool: String,
        _ args: [String],
        cwd: String? = nil,
        input: String? = nil,
        extraEnv: [String: String] = [:],
        onStdoutLine: ((String) -> Void)? = nil
    ) async throws -> ShellResult {
        guard let exe = which(tool) else { throw ShellError.notFound(tool) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = args
        var env = environment
        for (k, v) in extraEnv { env[k] = v }
        process.environment = env
        if let cwd {
            let abs = cwd.hasPrefix("/") ? cwd
                : (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(cwd)
            process.currentDirectoryURL = URL(fileURLWithPath: (abs as NSString).standardizingPath, isDirectory: true)
        }

        let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = input != nil ? inPipe : FileHandle.nullDevice

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<ShellResult, Error>) in
                do {
                    try process.run()
                } catch {
                    cont.resume(throwing: error)
                    return
                }

                if let input {
                    DispatchQueue.global().async {
                        let handle = inPipe.fileHandleForWriting
                        try? handle.write(contentsOf: Data(input.utf8))
                        try? handle.close()
                    }
                }

                let group = DispatchGroup()
                let lock = NSLock()
                var outData = Data()
                var errData = Data()

                group.enter()
                DispatchQueue.global().async {
                    let handle = outPipe.fileHandleForReading
                    var lineBuffer = Data()
                    while true {
                        let chunk = handle.availableData
                        if chunk.isEmpty { break }
                        lock.lock(); outData.append(chunk); lock.unlock()
                        if let onStdoutLine {
                            lineBuffer.append(chunk)
                            while let nl = lineBuffer.firstIndex(of: 0x0A) {
                                let lineData = lineBuffer[lineBuffer.startIndex..<nl]
                                lineBuffer.removeSubrange(lineBuffer.startIndex...nl)
                                onStdoutLine(String(decoding: lineData, as: UTF8.self))
                            }
                        }
                    }
                    if let onStdoutLine, !lineBuffer.isEmpty {
                        onStdoutLine(String(decoding: lineBuffer, as: UTF8.self))
                    }
                    group.leave()
                }

                group.enter()
                DispatchQueue.global().async {
                    let data = errPipe.fileHandleForReading.readDataToEndOfFile()
                    lock.lock(); errData = data; lock.unlock()
                    group.leave()
                }

                group.notify(queue: .global()) {
                    process.waitUntilExit()
                    lock.lock()
                    let result = ShellResult(
                        status: process.terminationStatus,
                        stdout: String(decoding: outData, as: UTF8.self),
                        stderr: String(decoding: errData, as: UTF8.self)
                    )
                    lock.unlock()
                    cont.resume(returning: result)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// Like `run`, but throws if the exit status is non-zero.
    public static func check(
        _ tool: String, _ args: [String], cwd: String? = nil, input: String? = nil,
        extraEnv: [String: String] = [:]
    ) async throws -> String {
        let r = try await run(tool, args, cwd: cwd, input: input, extraEnv: extraEnv)
        guard r.status == 0 else {
            throw ShellError.failed(command: "\(tool) \(args.prefix(3).joined(separator: " "))", status: r.status, stderr: r.stderr)
        }
        return r.stdout
    }
}
