//
//  OptionViewController.swift
//  iSstp
//
//  Created by Zheng Shao on 8/15/15.
//  Copyright (c) 2015 axot. All rights reserved.
//

import Cocoa

class OptionViewController: NSViewController {
    var account: Account?
    weak var superViewController: ViewController?

    @IBOutlet weak var optionText: NSTextField!
    @IBOutlet weak var doesSkipCertWarn: NSButton!

    override func viewWillAppear() {
        super.viewWillAppear()
        preferredContentSize = view.frame.size
        optionText.stringValue = account?.option ?? Account.defaultOptions
        doesSkipCertWarn.state = account?.skipsCertWarning == true ? .on : .off
    }

    @IBAction func saveBtnPressed(_ sender: AnyObject) {
        account?.option = optionText.stringValue
        account?.skipsCertWarning = doesSkipCertWarn.state == .on
        superViewController?.saveConfig(self)
        dismiss(self)
    }

    @IBAction func resetBtnPressed(_ sender: AnyObject) {
        optionText.stringValue = Account.defaultOptions
        doesSkipCertWarn.state = .off
    }
}
