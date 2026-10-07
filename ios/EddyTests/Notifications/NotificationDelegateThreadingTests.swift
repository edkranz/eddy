import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Eddy

/// TestFlight build 12 crashed (SIGABRT in UIKit's state-restoration snapshot) because iOS's completion handler for
/// `didReceive` ran on a background thread: the async delegate methods were nonisolated, so their @objc thunks called
/// the handler from the generic executor. These call the delegate the way iOS does, through the Objective-C selector
/// with a completion block, and check where the block runs. `UNNotification` and `UNNotificationResponse` have no
/// public initialisers, so the tests build them with the framework's own (private) class constructors.
@MainActor
@Suite struct NotificationDelegateThreadingTests {
    private typealias DidReceive = @convention(c) (AnyObject, Selector, UNUserNotificationCenter, UNNotificationResponse,
                                                   @escaping @convention(block) () -> Void) -> Void
    private typealias WillPresent = @convention(c) (AnyObject, Selector, UNUserNotificationCenter, UNNotification,
                                                    @escaping @convention(block) (UNNotificationPresentationOptions) -> Void) -> Void

    private func notification(identifier: String) throws -> UNNotification {
        let request = UNNotificationRequest(identifier: identifier, content: UNMutableNotificationContent(), trigger: nil)
        let made = (UNNotification.self as AnyObject)
            .perform(NSSelectorFromString("notificationWithRequest:date:"), with: request, with: Date())?
            .takeUnretainedValue() as? UNNotification
        return try #require(made)
    }

    private func response(identifier: String) throws -> UNNotificationResponse {
        let made = (UNNotificationResponse.self as AnyObject)
            .perform(NSSelectorFromString("responseWithNotification:actionIdentifier:"),
                     with: try notification(identifier: identifier), with: UNNotificationDefaultActionIdentifier)?
            .takeUnretainedValue() as? UNNotificationResponse
        return try #require(made)
    }

    private func delegate() throws -> EddyNotificationDelegate {
        EddyNotificationDelegate(container: try GTGTestSupport.container(), handlers: .init())
    }

    @Test func didReceiveCallsItsCompletionHandlerOnTheMainThread() async throws {
        let delegate = try delegate()
        let response = try response(identifier: "eddy.test.1")
        let selector = #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:))
        let call = unsafeBitCast(delegate.method(for: selector), to: DidReceive.self)
        let onMain = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            call(delegate, selector, UNUserNotificationCenter.current(), response) { done.resume(returning: Thread.isMainThread) }
        }
        #expect(onMain)
    }

    @Test func willPresentCallsItsCompletionHandlerOnTheMainThread() async throws {
        let delegate = try delegate()
        let notification = try notification(identifier: "eddy.test.1")
        let selector = #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:))
        let call = unsafeBitCast(delegate.method(for: selector), to: WillPresent.self)
        let onMain = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            call(delegate, selector, UNUserNotificationCenter.current(), notification) { _ in done.resume(returning: Thread.isMainThread) }
        }
        #expect(onMain)
    }
}
