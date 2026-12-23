import Foundation

/// Everything clip-af keeps is readable by you only: folders are 0700, files 0600.
enum Private {
    static func directory(_ url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    /// Atomic replace: the new file is 0600 before it takes the old one's name.
    static func write(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try directory(dir)
        let temp = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        guard rename(temp.path, url.path) == 0 else {
            let code = errno
            try? FileManager.default.removeItem(at: temp)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    static func append(_ data: Data, to url: URL) throws {
        try directory(url.deletingLastPathComponent())
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
    }

    /// Saving an edit to a file of the user's own (a skill, a command): a symlink stays a
    /// symlink and the file keeps its permissions.
    static func writeInPlace(_ text: String, to url: URL) throws {
        let target = url.resolvingSymlinksInPath()
        let mode = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions]
        try text.write(to: target, atomically: true, encoding: .utf8)
        if let mode { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: target.path) }
    }
}

/// Beside the data when the data folder has been moved (a test run), else in ~/Library/Logs.
/// Never holds anything that was copied: only counts, names of apps and errors.
func logLine(_ s: String) {
    let url = CFG.root == CFG.standardRoot
        ? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/\(CFG.bundleID).log")
        : CFG.root.appendingPathComponent("clip-af.log")
    let line = Data("\(ISO8601DateFormatter().string(from: Date())) \(s)\n".utf8)
    FileHandle.standardError.write(line)
    let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
    guard fd >= 0 else { return }
    try? FileHandle(fileDescriptor: fd, closeOnDealloc: true).write(contentsOf: line)
}
