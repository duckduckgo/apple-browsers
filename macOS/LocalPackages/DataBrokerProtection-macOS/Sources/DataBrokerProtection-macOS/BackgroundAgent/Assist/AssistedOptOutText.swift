//
//  AssistedOptOutText.swift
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

import Foundation

enum AssistedOptOutText {
    static let agentInControl = NSLocalizedString("pir.assisted.status.agent", bundle: .module,
                                                 value: "DuckDuckGo is filling in the form",
                                                 comment: "Status while DuckDuckGo fills in a removal form.")

    static func waitingForBroker(_ brokerName: String) -> String {
        let format = NSLocalizedString("pir.assisted.status.waiting-for-broker", bundle: .module,
                                      value: "Waiting for %@",
                                      comment: "Status after DuckDuckGo sent the removal request, while it waits for the data broker to confirm it. %@ is the data broker name.")
        return String(format: format, brokerName)
    }

    static let waitingForYou = NSLocalizedString("pir.assisted.status.user", bundle: .module,
                                                 value: "DuckDuckGo needs your help",
                                                 comment: "Status while the user completes a removal step.")

    static let finished = NSLocalizedString("pir.assisted.status.finished", bundle: .module,
                                                 value: "Finished",
                                                 comment: "Status after the removal request is submitted.")

    static let stopped = NSLocalizedString("pir.assisted.status.failed", bundle: .module,
                                                 value: "Stopped",
                                                 comment: "Status after an assisted removal stopped on an error.")

    static let experimentalNote = NSLocalizedString("pir.assisted.experimental-note", bundle: .module,
                                                 value: "Got feedback on this process? Good or bad, we'd love to hear from you.",
                                                 comment: "Feedback prompt on the finished assisted removal panel, followed by a Send Feedback link.")

    static let sendFeedback = NSLocalizedString("pir.assisted.send-feedback", bundle: .module,
                                                 value: "Send Feedback",
                                                 comment: "Inline link after the feedback prompt. Opens the feedback form in the browser.")

    static func removingFrom(_ brokerName: String) -> String {
        let format = NSLocalizedString("pir.assisted.removing-from", bundle: .module,
                                      value: "Removing your info from %@",
                                      comment: "Window and panel title. %@ is the data broker name.")
        return String(format: format, brokerName)
    }

    static let pauseSubtitle = NSLocalizedString("pir.assisted.ready.subtitle", bundle: .module,
                                                 value: "Please don't click the form while we fill it in. We'll pause if we need your help.",
                                                 comment: "Panel subtitle while DuckDuckGo works on the removal.")

    static func confirmingSubtitle(_ brokerName: String) -> String {
        let format = NSLocalizedString("pir.assisted.confirming.subtitle", bundle: .module,
                                      value: "%@ is sending a confirmation email. This can take a few minutes.",
                                      comment: "Panel subtitle after DuckDuckGo sent the removal request, while the data broker sends its confirmation email. %@ is the data broker name.")
        return String(format: format, brokerName)
    }

    static let userSubtitle = NSLocalizedString("pir.assisted.user.subtitle", bundle: .module,
                                                 value: "We can't continue without your help. See details below.",
                                                 comment: "Panel subtitle when user input is needed.")

    static func submittedTo(_ brokerName: String) -> String {
        let format = NSLocalizedString("pir.assisted.submitted-to", bundle: .module,
                                      value: "Request sent to %@",
                                      comment: "Panel title after the removal request is sent. %@ is the data broker name.")
        return String(format: format, brokerName)
    }

    static let submittedSubtitle = NSLocalizedString("pir.assisted.submitted.subtitle", bundle: .module,
                                                 value: "That's the hard part done.",
                                                 comment: "Panel subtitle after the removal request is sent.")

    static let requestSent = NSLocalizedString("pir.assisted.record.sent", bundle: .module,
                                                 value: "Request sent",
                                                 comment: "Shown under the record once its removal request is sent.")

    static let whatHappensNext = NSLocalizedString("pir.assisted.next.title", bundle: .module,
                                                 value: "Here's what happens next",
                                                 comment: "Heading after sending a removal request.")

    static func followUp(_ brokerName: String) -> String {
        let format = NSLocalizedString("pir.assisted.next.detail", bundle: .module,
                                      value: "Removal can take a few weeks. We'll keep checking %@ and update your dashboard.",
                                      comment: "Explains what follows a sent removal request. %@ is the data broker name.")
        return String(format: format, brokerName)
    }

    static let somethingWentWrong = NSLocalizedString("pir.assisted.failed.title", bundle: .module,
                                                 value: "Something went wrong",
                                                 comment: "Panel title after an assisted removal stopped on an error.")

    static let failedSubtitle = NSLocalizedString("pir.assisted.failed.subtitle", bundle: .module,
                                                 value: "We couldn't finish this request.",
                                                 comment: "Panel subtitle after an assisted removal stopped on an error.")

    static let timedOutSubtitle = NSLocalizedString("pir.assisted.failed.timed-out.subtitle", bundle: .module,
                                                    value: "This step took too long, so we stopped.",
                                                    comment: "Panel subtitle after an assisted removal ran past its time limit and stopped.")

    static func unconfirmedSubtitle(_ brokerName: String) -> String {
        let format = NSLocalizedString("pir.assisted.failed.unconfirmed.subtitle", bundle: .module,
                                      value: "%@ didn't confirm they received the removal request, so we stopped.",
                                      comment: "Panel subtitle after an assisted removal stopped because the data broker's page never confirmed the request. %@ is the data broker name.")
        return String(format: format, brokerName)
    }

    static func privateEmailNote(_ brokerName: String) -> String {
        let format = NSLocalizedString("pir.assisted.private-email.note", bundle: .module,
                                      value: "We're using a private email so your real email is hidden from %@.",
                                      comment: "Shown under the record once the removal form gets the private email address generated for it. %@ is the data broker name.")
        return String(format: format, brokerName)
    }

    static func stoppedAt(_ stepTitle: String) -> String {
        let format = NSLocalizedString("pir.assisted.record.stopped-at", bundle: .module,
                                      value: "Stopped at: %@",
                                      comment: "Shown under the record when the removal stopped on an error. %@ is the step label supplied by the data broker configuration.")
        return String(format: format, stepTitle)
    }

    static let tryAgainPrompt = NSLocalizedString("pir.assisted.failed.card-title", bundle: .module,
                                                 value: "Please try again",
                                                 comment: "Heading of the card shown when an assisted removal stops on an error.")

    static let failedInstruction = NSLocalizedString("pir.assisted.failed.instruction", bundle: .module,
                                                 value: "Trying again will restart this removal request from the beginning. Your other removal requests won't be affected.",
                                                 comment: "Explains what Try Again does after an assisted removal stopped on an error.")

    static let tryAgain = NSLocalizedString("pir.assisted.try-again", bundle: .module,
                                                 value: "Try Again",
                                                 comment: "Restarts an assisted removal that stopped on an error.")

    static let close = NSLocalizedString("pir.assisted.close", bundle: .module,
                                                 value: "Close",
                                                 comment: "Closes the removal window after an assisted removal stopped on an error.")

    static func yourTurnOn(_ stepTitle: String) -> String {
        let format = NSLocalizedString("pir.assisted.record.your-turn", bundle: .module,
                                      value: "Your turn: %@",
                                      comment: "Shown under the record while the user has a step to do. %@ is the step label supplied by the data broker configuration.")
        return String(format: format, stepTitle)
    }

    static let userInstruction = NSLocalizedString("pir.assisted.user.instruction", bundle: .module,
                                                 value: "Complete the verification and we'll continue with your removal request.",
                                                 comment: "Instructions while the user has a step to do on the broker page.")

    static let cancel = NSLocalizedString("pir.assisted.cancel", bundle: .module,
                                                 value: "Cancel",
                                                 comment: "Cancels the removal before it begins.")

    static let backToDashboard = NSLocalizedString("pir.assisted.back", bundle: .module,
                                                 value: "Back to Dashboard",
                                                 comment: "Closes the finished removal window and returns to the dashboard.")

    static let stop = NSLocalizedString("pir.assisted.stop", bundle: .module,
                                                 value: "Stop Request",
                                                 comment: "Stops the current removal attempt.")

    static let stopConfirmationTitle = NSLocalizedString("pir.assisted.stop-confirmation.title", bundle: .module,
                                                 value: "Stop This Request?",
                                                 comment: "Title of the confirmation shown before stopping an unfinished removal.")

    static func stopConfirmationDetail(_ brokerName: String) -> String {
        let format = NSLocalizedString("pir.assisted.stop-confirmation.detail", bundle: .module,
                                      value: "We'll stop filling in %@'s form and close this window.",
                                      comment: "Explains what stopping an unfinished removal does. %@ is the data broker name.")
        return String(format: format, brokerName)
    }

    static let keepGoing = NSLocalizedString("pir.assisted.keep-going", bundle: .module,
                                                 value: "Keep Going",
                                                 comment: "Dismisses the stop confirmation and continues the removal.")

    static let stopAndClose = NSLocalizedString("pir.assisted.stop-and-close", bundle: .module,
                                                 value: "Stop Request",
                                                 comment: "Confirms stopping the removal, which also closes its window.")

    static func readyToRemove(_ brokerName: String) -> String {
        let format = NSLocalizedString("pir.assisted.intro.title", bundle: .module,
                                      value: "Remove your info from %@",
                                      comment: "Heading before an assisted removal starts. %@ is the data broker name.")
        return String(format: format, brokerName)
    }

    static func introDescription(_ brokerName: String) -> String {
        let format = NSLocalizedString("pir.assisted.intro.detail", bundle: .module,
                                      value: "We'll fill in %@'s opt-out form. If we need your help, we'll pause and show you where.",
                                      comment: "Explains assisted removal before the user starts. %@ is the data broker name.")
        return String(format: format, brokerName)
    }

    static let startRequest = NSLocalizedString("pir.assisted.intro.start", bundle: .module,
                                                 value: "Start Request",
                                                 comment: "Starts an assisted removal attempt.")

    static let stopAnytime = NSLocalizedString("pir.assisted.intro.stop-anytime", bundle: .module,
                                                 value: "Takes about 1 min. You can stop at any time.",
                                                 comment: "Explains that the user can cancel an assisted removal.")

    static let completedStep = NSLocalizedString("pir.assisted.step.completed", bundle: .module,
                                                 value: "Completed",
                                                 comment: "Accessibility status for a removal whose request is sent.")

    static let runningStep = NSLocalizedString("pir.assisted.step.running", bundle: .module,
                                                 value: "In progress",
                                                 comment: "Accessibility status while DuckDuckGo works on the removal.")

    static let yourTurn = NSLocalizedString("pir.assisted.user.title", bundle: .module,
                                                 value: "Your turn",
                                                 comment: "Accessibility status while the user has a step to do.")

    static let failedStep = NSLocalizedString("pir.assisted.step.failed", bundle: .module,
                                                 value: "Failed",
                                                 comment: "Accessibility status for a removal that stopped on an error.")

    static func recordDetails(location: String?, age: String?) -> String? {
        switch (location, age) {
        case let (location?, age?):
            let format = NSLocalizedString("pir.assisted.record.location-age", bundle: .module,
                                          value: "%1$@ · Age %2$@",
                                          comment: "Location and age of the record being removed, such as Phoenix, AZ · Age 52.")
            return String(format: format, location, age)
        case let (nil, age?):
            let format = NSLocalizedString("pir.assisted.record.age", bundle: .module,
                                          value: "Age %@",
                                          comment: "Age of the record being removed, shown when the data broker lists no location.")
            return String(format: format, age)
        case let (location?, nil):
            return location
        case (nil, nil):
            return nil
        }
    }

    static func pageAddress(_ address: String) -> String {
        let format = NSLocalizedString("pir.assisted.address", bundle: .module,
                                      value: "Page address: %@",
                                      comment: "Accessibility label for the read-only page address. %@ is the current URL.")
        return String(format: format, address)
    }
}
