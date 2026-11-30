//
//  AppDelegate.swift
//  iSstp
//
//  Created by Zheng Shao on 2/26/15.
//  Copyright (c) 2015 axot. All rights reserved.
//

import Cocoa

@main
class AppDelegate: NSObject, NSApplicationDelegate {
    @IBOutlet dynamic var myMenu: NSMenu!
    var statusItem: NSStatusItem?

    override func awakeFromNib() {
        super.awakeFromNib()
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let image = NSImage(named: "statusbar_icon") {
            image.size = NSSize(width: 18, height: 18)
            item.button?.image = image
        } else {
            item.button?.title = "SSTP"
        }
        item.button?.toolTip = "iSstp"
        item.menu = myMenu
        statusItem = item
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        // Writing to the helper's stdin after it exited must not kill the app.
        signal(SIGPIPE, SIG_IGN)
        UserDefaults.standard.register(defaults: [
            "useExtSstpc": false,
            "sstpcPath": "/usr/local/sbin/sstpc",
        ])
        Helper.ensureInstalled()
    }

    func applicationWillTerminate(_ aNotification: Notification) {
    }

    @IBAction func open(_ sender: NSMenuItem) {
        NSApplication.shared.unhide(self)
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: Notification.Name("Window Open"), object: nil)
    }

    @IBAction func quit(_ sender: NSMenuItem) {
        NotificationCenter.default.post(name: Notification.Name("All Stop"), object: nil)
        Helper.disconnect()
        NSApplication.shared.terminate(self)
    }
}
