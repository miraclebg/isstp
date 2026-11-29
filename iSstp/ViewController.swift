//
//  ViewController.swift
//  iSstp
//
//  Created by Zheng Shao on 2/26/15.
//  Copyright (c) 2015 axot. All rights reserved.
//

import Cocoa

class ViewController: NSViewController, NSTableViewDelegate {

    @IBOutlet dynamic var status: NSTextField!
    @IBOutlet weak var tableView: NSTableView!
    @IBOutlet var arrayController: NSArrayController!
    @IBOutlet weak var deleteBtn: NSButton!
    @IBOutlet weak var editBtn: NSButton!
    @IBOutlet weak var connectBtn: NSButton!

    @objc dynamic var accounts: [Account] = []
    private let ud = UserDefaults.standard
    private var statusTimer: Timer?
    private var connection: Process?
    private var connectionOutput = ""
    private var stopRequested = false
    /// Accounts whose Keychain item exists, to clean up after deletions.
    private var savedAccountIDs = Set<String>()

    override func viewDidLoad() {
        super.viewDidLoad()
        status.stringValue = "Not Connected!"
        loadAccounts()

        tableView.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(stop(_:)),
                                               name: Notification.Name("All Stop"), object: nil)
        updateButtons()
    }

    // MARK: Persistence

    private func loadAccounts() {
        guard let data = ud.data(forKey: "accounts") else { return }
        do {
            let decoded = try NSKeyedUnarchiver.unarchivedObject(
                ofClasses: [NSArray.self, Account.self], from: data) as? [Account]
            accounts = decoded ?? []
        } catch {
            NSLog("iSstp: could not read saved accounts: \(error)")
            return
        }

        var migrated = false
        for account in accounts {
            if let legacy = account.legacyPassword {
                // 1.x stored passwords in UserDefaults; move them to the Keychain.
                account.pass = legacy
                migrated = true
            } else {
                account.pass = Keychain.password(for: account.id) ?? ""
                savedAccountIDs.insert(account.id)
            }
        }
        if migrated {
            saveConfig(self)
        }
    }

    @IBAction func saveConfig(_ sender: AnyObject) {
        view.window?.makeFirstResponder(nil) // commit an edit in progress

        var failures: [String] = []
        for account in accounts {
            do {
                try Keychain.setPassword(account.pass, for: account.id, label: account.display)
                account.clearLegacyPassword()
            } catch {
                failures.append("\(account.display): \(error)")
            }
        }

        let currentIDs = Set(accounts.map(\.id))
        for removed in savedAccountIDs.subtracting(currentIDs) {
            Keychain.deletePassword(for: removed)
        }
        savedAccountIDs = currentIDs

        // Keep the legacy plain-text archive if any password could not be
        // moved, so nothing is lost.
        guard failures.isEmpty else {
            showError("Some passwords could not be saved to the Keychain",
                      failures.joined(separator: "\n"))
            return
        }
        do {
            let data = try NSKeyedArchiver.archivedData(withRootObject: accounts,
                                                        requiringSecureCoding: true)
            ud.set(data, forKey: "accounts")
        } catch {
            showError("Could not save accounts", "\(error)")
        }
    }

    // MARK: Connection

    @IBAction func connect(_ sender: AnyObject) {
        guard arrayController.selectionIndexes.count == 1 else { return }
        if let connection = connection, connection.isRunning {
            status.stringValue = "Already connected or connecting. Disconnect first."
            return
        }
        view.window?.makeFirstResponder(nil)
        guard Helper.ensureInstalled() else {
            status.stringValue = "The helper is not installed."
            return
        }
        guard Helper.currentUserMayConnect else {
            status.stringValue = "Only administrators can connect. Ask an administrator to make your account an admin."
            return
        }

        let account = accounts[arrayController.selectionIndex]
        let useExternal = ud.bool(forKey: "useExtSstpc")
        if useExternal {
            let path = (ud.string(forKey: "sstpcPath") ?? "").trimmingCharacters(in: .whitespaces)
            guard path.hasPrefix("/"),
                  path.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                status.stringValue = "The external sstpc path must be absolute, on a single line."
                return
            }
            if let message = Helper.approveExternalSstpc(path) {
                status.stringValue = message
                return
            }
        }

        status.stringValue = "Trying to connect to \(account.server)..."
        connectionOutput = ""
        stopRequested = false
        do {
            connection = try Helper.connect(
                account: account,
                password: account.pass,
                useExternalSstpc: useExternal,
                output: { [weak self] text in
                    print(text, terminator: "")
                    self?.connectionOutput += text
                },
                exit: { [weak self] code in
                    self?.connectionEnded(code: code)
                })
        } catch {
            status.stringValue = "Could not start the helper: \(error.localizedDescription)"
            return
        }

        statusTimer?.invalidate()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.refreshStatus()
        }
    }

    private func refreshStatus() {
        if let ip = Helper.tunnelAddress() {
            status.stringValue = "Connected to server, your IP is: \(ip)"
        } else if connection?.isRunning != true {
            status.stringValue = "Not Connected!"
        }
    }

    private func connectionEnded(code: Int32) {
        connection = nil
        statusTimer?.invalidate()
        statusTimer = nil

        let output = connectionOutput
        if stopRequested {
            status.stringValue = "Not Connected!"
        } else if output.contains("server certificate failed") {
            status.stringValue = "Verification of the server certificate failed. If the server uses a "
                + "self-signed certificate, enable \"Skipping certificate checks\" in the advanced options."
        } else if let line = output.split(separator: "\n").last(where: { $0.hasPrefix("iSstp helper:") }) {
            status.stringValue = line.replacingOccurrences(of: "iSstp helper: ", with: "")
        } else if code != 0 {
            let last = output.split(separator: "\n").last.map(String.init) ?? "exit code \(code)"
            status.stringValue = "Connection failed: \(last)"
        } else {
            status.stringValue = "Not Connected!"
        }
    }

    @IBAction func stop(_ sender: AnyObject) {
        stopRequested = true
        statusTimer?.invalidate()
        statusTimer = nil
        DispatchQueue.global(qos: .userInitiated).async {
            Helper.disconnect()
        }
        status.stringValue = "Not Connected!"
    }

    // MARK: Table

    @IBAction func deleteBtnPressed(_ sender: AnyObject) {
        arrayController.remove(sender)
        updateButtons()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
    }

    private func updateButtons() {
        let single = arrayController.selectionIndexes.count == 1
        connectBtn.isEnabled = single
        editBtn.isEnabled = single
        deleteBtn.isEnabled = single
    }

    override func prepare(for segue: NSStoryboardSegue, sender: Any?) {
        if segue.identifier == "Advanced Options",
           let options = segue.destinationController as? OptionViewController {
            options.account = accounts[arrayController.selectionIndex]
            options.superViewController = self
        }
    }

    private func showError(_ message: String, _ info: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = info
        alert.runModal()
    }
}
