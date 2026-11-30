//
//  Helper.swift
//  iSstp
//

import Cocoa

/// Installs and talks to the setuid helper (see helper.c and install.sh).
enum Helper {
    static let installDir = "/Library/PrivilegedHelperTools/iSstp"
    static let helperPath = installDir + "/helper"
    static let sstpcPath = installDir + "/sstpc"
    /// Root-owned file holding the external sstpc an administrator approved.
    static let externalConfigPath = installDir + "/external-sstpc"

    private static var resources: String { Bundle.main.resourcePath! }

    // MARK: Installation

    /// gid of the macOS "admin" group, which alone may run the helper.
    private static let adminGroupID = 80

    /// True when the installed helper and sstpc are exactly the ones bundled
    /// with this version of the app, and the helper is setuid root and
    /// executable only by the admin group (root:admin 4750).
    static var isInstalled: Bool {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: helperPath),
              (attrs[.ownerAccountID] as? NSNumber)?.intValue == 0,
              (attrs[.groupOwnerAccountID] as? NSNumber)?.intValue == adminGroupID,
              let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue,
              perms & 0o7777 == 0o4750 else {
            return false
        }
        return fm.contentsEqual(atPath: helperPath, andPath: resources + "/helper")
            && fm.contentsEqual(atPath: sstpcPath, andPath: resources + "/sstpc")
    }

    /// Asks for an administrator password and runs install.sh as root with
    /// the given arguments. Returns nil on success, or an error message.
    @discardableResult
    static func install(_ arguments: [String] = []) -> String? {
        let script = resources + "/install.sh"
        func appleScriptString(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let quoted = ([script] + arguments).map { "quoted form of \(appleScriptString($0))" }
        let source = "do shell script \"/bin/sh \" & "
            + quoted.joined(separator: " & \" \" & ")
            + " with administrator privileges"

        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error = error {
            if (error[NSAppleScript.errorNumber] as? Int) == -128 {
                return "Installation was cancelled."
            }
            return error[NSAppleScript.errorMessage] as? String ?? "Installation failed."
        }
        return nil
    }

    /// Whether the current user may run the installed helper (admin group).
    static var currentUserMayConnect: Bool {
        access(helperPath, X_OK) == 0
    }

    /// The external sstpc path an administrator approved, if any.
    static var approvedExternalSstpc: String? {
        guard let text = try? String(contentsOfFile: externalConfigPath, encoding: .utf8) else {
            return nil
        }
        let path = text.trimmingCharacters(in: .newlines)
        return path.isEmpty ? nil : path
    }

    /// Makes sure an administrator approved running `path` as root, asking
    /// for approval if needed. Returns nil on success, or an error message.
    static func approveExternalSstpc(_ path: String) -> String? {
        guard path.hasPrefix("/"),
              path.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            return "The external sstpc path must be absolute, on a single line."
        }
        if approvedExternalSstpc == path { return nil }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Allow iSstp to run \(path) as root?"
        alert.informativeText = """
            The external sstpc runs with root privileges. Approve it only if \
            you trust this binary and every library it loads. You will be \
            asked for an administrator password.
            """
        alert.addButton(withTitle: "Approve")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else {
            return "The external sstpc was not approved."
        }
        return install(["set-external", path])
    }

    /// Installs the helper if needed, explaining why first. Returns true when
    /// the helper is ready to use.
    @discardableResult
    static func ensureInstalled() -> Bool {
        if isInstalled { return true }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "iSstp needs to install its helper"
        alert.informativeText = """
            Connecting a VPN requires root privileges. iSstp installs a small \
            helper and the sstpc client into \(installDir). You will be asked \
            for an administrator password.
            """
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        if let message = install() {
            let failure = NSAlert()
            failure.alertStyle = .warning
            failure.messageText = "The helper was not installed"
            failure.informativeText = message
            failure.runModal()
            return false
        }
        return isInstalled
    }

    // MARK: Connection

    /// Starts sstpc through the helper. `output` is called on the main queue
    /// with each chunk of output, `exit` once with the exit status.
    static func connect(account: Account,
                        password: String,
                        useExternalSstpc: Bool,
                        output: @escaping (String) -> Void,
                        exit: @escaping (Int32) -> Void) throws -> Process {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: helperPath)
        task.arguments = [
            "start",
            useExternalSstpc ? "external" : "bundled",
            account.skipsCertWarning ? "1" : "0",
            account.user,
            account.server,
        ] + account.pppdOptions

        let input = Pipe()
        let out = Pipe()
        task.standardInput = input
        task.standardOutput = out
        task.standardError = out

        try task.run()
        // The password goes over a pipe so it is not in the helper's argv.
        // (sstpc itself only accepts --password and scrubs it right after parsing.)
        // If the helper already exited (e.g. rejected an option) the write
        // fails with EPIPE; its error message still arrives on `out`.
        try? input.fileHandleForWriting.write(contentsOf: Data((password + "\n").utf8))
        try? input.fileHandleForWriting.close()

        // One reader delivers every output chunk and then the exit status, in
        // that order, so the caller always sees the final error message.
        Thread.detachNewThread {
            let reader = out.fileHandleForReading
            while case let data = reader.availableData, !data.isEmpty {
                let text = String(decoding: data, as: UTF8.self)
                DispatchQueue.main.async { output(text) }
            }
            task.waitUntilExit()
            let status = task.terminationStatus
            DispatchQueue.main.async { exit(status) }
        }
        return task
    }

    static func disconnect() {
        guard FileManager.default.fileExists(atPath: helperPath) else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: helperPath)
        task.arguments = ["stop"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
    }

    /// IPv4 address of the first ppp interface that is up, if any.
    static func tunnelAddress() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard String(cString: ifa.ifa_name).hasPrefix("ppp"),
                  ifa.ifa_flags & UInt32(IFF_UP) != 0,
                  let addr = ifa.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: host)
            }
        }
        return nil
    }
}
