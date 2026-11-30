//
//  Account.swift
//  iSstp
//
//  Created by Zheng Shao on 2/26/15.
//  Copyright (c) 2015 axot. All rights reserved.
//

import Foundation

/// A saved VPN connection. Everything except the password is archived into
/// UserDefaults; the password lives in the Keychain, keyed by `id`.
@objc(Account)
class Account: NSObject, NSSecureCoding {
    static let supportsSecureCoding = true

    static let certWarnFlag = "--cert-warn"
    static let defaultOptions = "usepeerdns require-mschap-v2 refuse-eap noauth noipdefault defaultroute"

    /// Stable identifier used as the Keychain account name.
    @objc dynamic var id: String = UUID().uuidString

    @objc dynamic var display: String = "Display"
    @objc dynamic var user: String = "Username"
    @objc dynamic var server: String = "Server Name"

    /// Bound to the password column. Never archived; see `Keychain`.
    @objc dynamic var pass: String = ""

    /// Password found in an archive written by iSstp 1.x, which stored it in
    /// plain text. Moved to the Keychain on first load and then cleared.
    private(set) var legacyPassword: String?

    /// "--cert-warn" to ignore certificate errors, "" to verify. Kept as a
    /// string so archives written by earlier versions still decode.
    @objc dynamic var doesSkipCertWarn: String?

    /// pppd options, separated by whitespace.
    @objc dynamic var option: String?

    var skipsCertWarning: Bool {
        get { !(doesSkipCertWarn ?? "").isEmpty }
        set { doesSkipCertWarn = newValue ? Account.certWarnFlag : "" }
    }

    var pppdOptions: [String] {
        (option ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    override init() {
        // New accounts verify the server certificate against the macOS root
        // certificates. Servers with self-signed certificates need
        // "Skipping certificate checks" in the advanced options.
        doesSkipCertWarn = ""
        option = Account.defaultOptions
        super.init()
    }

    required init?(coder: NSCoder) {
        func string(_ key: String) -> String? {
            coder.decodeObject(of: NSString.self, forKey: key) as String?
        }

        super.init()
        id = string("id") ?? UUID().uuidString
        display = string("display") ?? display
        user = string("user") ?? user
        server = string("server") ?? server
        legacyPassword = string("pass")
        // Archives written by 1.x always contain this key, defaulting to on.
        doesSkipCertWarn = string("doesSkipCertWarn") ?? Account.certWarnFlag
        option = string("option") ?? Account.defaultOptions
    }

    func encode(with coder: NSCoder) {
        coder.encode(id, forKey: "id")
        coder.encode(display, forKey: "display")
        coder.encode(user, forKey: "user")
        coder.encode(server, forKey: "server")
        coder.encode(doesSkipCertWarn, forKey: "doesSkipCertWarn")
        coder.encode(option, forKey: "option")
    }

    func clearLegacyPassword() {
        legacyPassword = nil
    }
}
