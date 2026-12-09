//
//  TabViewController+FormFieldNavigation.swift
//  DuckDuckGo
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import UIKit
import WebKit

extension TabViewController {

    override var keyCommands: [UIKeyCommand]? {
        // iOS 27 hands Tab in a web form field to the focus system instead of WebKit, so focus would leave the page.
        // The app moves between the page's fields itself while the web view has the keyboard.
        guard #available(iOS 27, *), webView?.containsFirstResponder == true else { return super.keyCommands }
        let commands = [
            UIKeyCommand(input: UIKeyCommand.inputTab, modifierFlags: [], action: #selector(keyboardFocusNextFormField)),
            UIKeyCommand(input: UIKeyCommand.inputTab, modifierFlags: .shift, action: #selector(keyboardFocusPreviousFormField))
        ]
        commands.forEach { $0.wantsPriorityOverSystemBehavior = true }
        return (super.keyCommands ?? []) + commands
    }

    @objc private func keyboardFocusNextFormField() {
        moveFormFieldFocus(forward: true)
    }

    @objc private func keyboardFocusPreviousFormField() {
        moveFormFieldFocus(forward: false)
    }

    private func moveFormFieldFocus(forward: Bool) {
        webView?.callAsyncJavaScript(Self.moveFormFieldFocusScript, arguments: ["forward": forward], in: nil, in: .defaultClient)
    }

    /// Focuses the next or previous text entry field in tab order, the fields the keyboard's arrows step through.
    private static let moveFormFieldFocusScript = """
        let doc = document;
        let active = doc.activeElement;
        while (active && active.tagName === 'IFRAME') {
            let inner = null;
            try { inner = active.contentDocument; } catch (error) {}
            if (!inner) { break; }
            doc = inner;
            active = doc.activeElement;
        }
        const nonTextInputTypes = ['hidden', 'button', 'submit', 'reset', 'image', 'checkbox', 'radio', 'file', 'range', 'color'];
        const isTextEntry = (element) => element.isContentEditable
            || element.tagName === 'TEXTAREA'
            || element.tagName === 'SELECT'
            || (element.tagName === 'INPUT' && !nonTextInputTypes.includes(element.type));
        const isReachable = (element) => !element.disabled
            && element.tabIndex >= 0
            && !element.closest('[inert]')
            && element.getClientRects().length > 0
            && doc.defaultView.getComputedStyle(element).visibility !== 'hidden';
        const fields = Array.from(doc.querySelectorAll('input, textarea, select, [contenteditable]'))
            .filter((element) => isTextEntry(element) && isReachable(element));
        const ordered = fields.filter((element) => element.tabIndex > 0).sort((first, second) => first.tabIndex - second.tabIndex)
            .concat(fields.filter((element) => element.tabIndex === 0));
        const index = ordered.indexOf(active);
        const target = index === -1 ? null : ordered[index + (forward ? 1 : -1)];
        if (!target) { return false; }
        target.focus();
        return true;
        """
}

private extension UIView {

    var containsFirstResponder: Bool {
        isFirstResponder || subviews.contains { $0.containsFirstResponder }
    }

}
