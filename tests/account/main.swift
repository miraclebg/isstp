// Tests for Account archiving and migration from iSstp 1.x archives.
//
// Run: tests/account_test.sh

import Foundation

var failures = 0
func check(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition {
        failures += 1
        print("FAIL (line \(line)): \(message)")
    }
}

/// Mirrors the NSCoding layout written by iSstp 1.x, which included the
/// password and used NSKeyedArchiver(forWritingWith:) / archivedData(withRootObject:).
class LegacyAccount: NSObject, NSCoding {
    var values: [String: String?]
    init(_ values: [String: String?]) { self.values = values }
    required init?(coder: NSCoder) { fatalError() }
    func encode(with coder: NSCoder) {
        for (key, value) in values { coder.encode(value, forKey: key) }
    }
}

func legacyArchive(_ accounts: [LegacyAccount]) -> Data {
    let archiver = NSKeyedArchiver(requiringSecureCoding: false)
    archiver.setClassName("Account", for: LegacyAccount.self)
    archiver.encode(accounts, forKey: NSKeyedArchiveRootObjectKey)
    archiver.finishEncoding()
    return archiver.encodedData
}

func decode(_ data: Data) throws -> [Account] {
    try NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSArray.self, Account.self], from: data) as? [Account] ?? []
}

// 1.x archive with every field
do {
    let data = legacyArchive([LegacyAccount([
        "display": "Office", "user": "alice", "pass": "s3cret", "server": "vpn.example.com",
        "doesSkipCertWarn": "--cert-warn", "option": "usepeerdns noauth",
    ])])
    let accounts = try decode(data)
    check(accounts.count == 1, "decodes one account")
    let a = accounts[0]
    check(a.display == "Office" && a.user == "alice" && a.server == "vpn.example.com", "decodes basic fields")
    check(a.legacyPassword == "s3cret", "exposes the 1.x plain-text password for migration")
    check(a.pass == "", "does not put the legacy password straight into pass")
    check(a.skipsCertWarning, "keeps cert-warn setting")
    check(a.pppdOptions == ["usepeerdns", "noauth"], "splits pppd options")
    check(UUID(uuidString: a.id) != nil, "assigns an id to legacy accounts")

    // Re-archiving must not contain the password any more.
    a.pass = "s3cret"
    a.clearLegacyPassword()
    let resaved = try NSKeyedArchiver.archivedData(withRootObject: accounts, requiringSecureCoding: true)
    check(resaved.range(of: Data("s3cret".utf8)) == nil, "new archive does not contain the password")
    let again = try decode(resaved)
    check(again[0].id == a.id, "id survives a round trip")
    check(again[0].legacyPassword == nil, "no legacy password after re-saving")
    check(again[0].skipsCertWarning, "cert-warn survives a round trip")
} catch {
    check(false, "unexpected error: \(error)")
}

// 1.0 archive without the cert-warn/option keys: 1.x defaulted cert-warn on
do {
    let data = legacyArchive([LegacyAccount([
        "display": "Old", "user": "bob", "pass": "pw", "server": "old.example.com",
    ])])
    let a = try decode(data)[0]
    check(a.skipsCertWarning, "missing cert-warn key keeps the 1.x default (on)")
    check(a.option == Account.defaultOptions, "missing option key gets default options")
} catch {
    check(false, "unexpected error: \(error)")
}

// New accounts verify certificates by default
do {
    let a = Account()
    check(!a.skipsCertWarning, "new accounts verify the server certificate")
    check(a.pass.isEmpty, "new accounts have no password")
    a.skipsCertWarning = true
    check(a.doesSkipCertWarn == "--cert-warn", "toggling cert-warn writes the 1.x flag string")
    a.option = "  usepeerdns\n\tmtu   1400 "
    check(a.pppdOptions == ["usepeerdns", "mtu", "1400"], "splits on any whitespace")
}

print(failures == 0 ? "account tests passed" : "\(failures) account test(s) failed")
exit(failures == 0 ? 0 : 1)
