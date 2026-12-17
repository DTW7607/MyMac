import CryptoKit
import Foundation
import RemoteProtocol

public struct LocalOperation: Sendable, Codable, Identifiable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case shortcut = "Shortcut", shell = "Shell (zsh)", python = "Python 3", appleScript = "AppleScript"
    }
    public let id: UUID
    public let name: String
    public let kind: Kind
    public let device: UUID
    public let target: String
    private let digest: Data?
    private let defaultInput: String?
    private let acceptsInput: Bool
    private let returnsOutput: Bool

    var reference: ActionReference { ActionReference(id: id, name: name) }

    public init(name: String, device: UUID, kind: Kind, target: String, defaultInput: String?,
                acceptsInput: Bool, returnsOutput: Bool) throws {
        guard !name.isEmpty, name.utf8.count <= 64, !target.isEmpty,
              (defaultInput?.utf8.count ?? 0) <= 2048 else { throw SecureWireError.malformed }
        self.id = UUID()
        self.name = name
        self.device = device
        self.kind = kind
        self.target = target
        self.defaultInput = defaultInput
        self.acceptsInput = acceptsInput
        self.returnsOutput = returnsOutput
        if kind == .shortcut {
            guard UUID(uuidString: target) != nil else { throw SecureWireError.malformed }
            self.digest = nil
        } else {
            self.digest = Data(SHA256.hash(data: try Self.script(target)))
        }
    }

    private static func script(_ path: String) throws -> Data {
        let url = URL(fileURLWithPath: path)
        let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard path.hasPrefix("/"), properties.isRegularFile == true,
              let size = properties.fileSize, size <= 1_048_576 else { throw SecureWireError.oversized }
        let bytes = try Data(contentsOf: url)
        guard bytes.count <= 1_048_576 else { throw SecureWireError.oversized }
        return bytes
    }

    /// Use an immutable copy of the approved bytes. Untrusted input goes only to stdin.
    func run(_ input: String?) throws -> MacResult {
        guard input == nil || acceptsInput else { return .unauthorized }
        let process = Process()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        if kind == .shortcut {
            guard UUID(uuidString: target) != nil else { return .unauthorized }
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", target, "--input-path", "-", "--output-path", "-", "--output-type", "public.plain-text"]
        } else {
            let data = try Self.script(target)
            guard Data(SHA256.hash(data: data)) == digest else {
                return MacResult(.denied, "Script changed. Authorize it again on the Mac.")
            }
            let path = folder.appendingPathComponent("approved-script")
            try data.write(to: path, options: .withoutOverwriting)
            switch kind {
            case .shell:
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-f", path.path]
            case .python:
                process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                process.arguments = ["-I", path.path]
            case .appleScript:
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = [path.path]
            case .shortcut: return .unauthorized
            }
        }
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"]
        process.currentDirectoryURL = folder
        // Input is bounded to 2 KiB and fits in a fresh pipe. Fill it before
        // launching so a script which exits immediately cannot cause SIGPIPE.
        let stdin = Pipe()
        let bytes = Data((input ?? defaultInput ?? "").utf8)
        guard bytes.count <= 2048 else { throw SecureWireError.oversized }
        try stdin.fileHandleForWriting.write(contentsOf: bytes)
        try stdin.fileHandleForWriting.close()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = returnsOutput ? stdout : FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        try process.run()
        var captured = Data()
        let reader = stdout.fileHandleForReading
        defer { try? reader.close() }
        if returnsOutput { _ = fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK) }
        let deadline = DispatchTime.now() + 12
        while true {
            let finished = done.wait(timeout: .now() + .milliseconds(20)) == .success
            if returnsOutput {
                var buffer = [UInt8](repeating: 0, count: 4096)
                let count = read(reader.fileDescriptor, &buffer, buffer.count)
                if count > 0 { captured.append(contentsOf: buffer.prefix(count)) }
                if captured.count > 2048 {
                    if process.isRunning { process.terminate() }
                    return MacResult(.unknown, "Output exceeds 2 KiB. Check the Mac.")
                }
            }
            if finished { break }
            if DispatchTime.now() >= deadline {
                if process.isRunning { process.terminate() }
                return MacResult(.unknown, "Operation timed out. Check the Mac.")
            }
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            return MacResult(.failed, "Operation exited with status \(process.terminationStatus).")
        }
        var result = MacResult()
        if returnsOutput {
            guard let output = String(data: captured, encoding: .utf8) else {
                return MacResult(.completed, "Output is not UTF-8.")
            }
            result.output = output
        }
        return result
    }
}

extension LocalOperation {
    /// Called only on the serialized Mac control queue.
    static func listShortcuts() throws -> [ActionReference] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        task.arguments = ["list", "--show-identifiers"]
        let output = Pipe()
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        try task.run()
        let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: timeout)
        defer { timeout.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw SecureWireError.malformed }
        var seen = Set<UUID>()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            guard let start = line.lastIndex(of: "("), line.last == ")",
                  let id = UUID(uuidString: String(line[line.index(after: start)...].dropLast())),
                  seen.insert(id).inserted else { return nil }
            let title = line[..<start].trimmingCharacters(in: .whitespaces)
            let name = title.utf8.count > 384 ? String(decoding: title.utf8.prefix(380), as: UTF8.self) + "…" : title
            return ActionReference(id: id, name: name)
        }
    }
}
