import Foundation
import XCTest
@testable import WeShirtCore

final class NotificationWidgetAndActivityTests: XCTestCase {
    func testNotificationDestinationStrictAllowlistRejectsArbitraryURLs() {
        let valid = NotificationPayload.parse(userInfo: [
            "weshirt": [
                "kind": "TASK_FINISHED",
                "taskId": "task-123",
                "revision": "4",
                "url": "https://evil.example.com/phish",
            ],
        ])
        XCTAssertEqual(valid?.destination, .myLaundry(taskId: "task-123"))
        XCTAssertEqual(valid?.revision, 4)

        let channelMention = NotificationPayload.parse(userInfo: [
            "kind": "CHAT_MENTION",
            "channel": "guiyuan",
            "messageId": "msg-8",
        ])
        XCTAssertEqual(channelMention?.destination, .channels(channel: "guiyuan", messageId: "msg-8"))

        // Unknown kind or raw URL injection returns nil.
        XCTAssertNil(NotificationPayload.parse(userInfo: ["kind": "open_url", "url": "https://evil.example.com"]))
        XCTAssertEqual(
            NotificationPayload.apnsCollapseId(for: .taskFinished, taskId: "t9"),
            "task:t9:end"
        )
        XCTAssertEqual(
            NotificationPayload.apnsCollapseId(for: .estimatedEnd, taskId: "t9"),
            "task:t9:end"
        )
        XCTAssertEqual(
            NotificationPayload.apnsCollapseId(for: .queueThreeMinutes, taskId: "t9"),
            "task:t9:lead"
        )
    }

    func testEventRevisionLedgerBounded256AndNoticeCoalescing() {
        var ledger = EventRevisionLedger(maxEntries: 256)
        XCTAssertTrue(ledger.shouldAccept(eventKey: "task:1", revision: 1))
        XCTAssertFalse(ledger.shouldAccept(eventKey: "task:1", revision: 1))
        XCTAssertFalse(ledger.shouldAccept(eventKey: "task:1", revision: 0))
        XCTAssertTrue(ledger.shouldAccept(eventKey: "task:1", revision: 2))

        for i in 2...300 {
            XCTAssertTrue(ledger.shouldAccept(eventKey: "task:\(i)", revision: 1))
        }
        XCTAssertEqual(ledger.count, 256)

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var coalescer = TaskNoticeCoalescing()

        // Local estimated end delivered on task:t1:end
        XCTAssertEqual(
            coalescer.evaluate(taskId: "t1", kind: .estimatedEnd, occurredAt: t0),
            .deliver(slotId: "task:t1:end", replacesExisting: false)
        )
        // Duplicate estimated end within 120s suppressed
        XCTAssertEqual(
            coalescer.evaluate(taskId: "t1", kind: .estimatedEnd, occurredAt: t0.addingTimeInterval(30)),
            .suppressDuplicate(slotId: "task:t1:end")
        )
        // Server TASK_FINISHED supersedes estimated end on the SAME slot!
        XCTAssertEqual(
            coalescer.evaluate(taskId: "t1", kind: .taskFinished, occurredAt: t0.addingTimeInterval(40)),
            .deliver(slotId: "task:t1:end", replacesExisting: true)
        )
        // Late estimated end never downgrades TASK_FINISHED!
        XCTAssertEqual(
            coalescer.evaluate(taskId: "t1", kind: .estimatedEnd, occurredAt: t0.addingTimeInterval(50)),
            .suppressDuplicate(slotId: "task:t1:end")
        )
        // Queue lead uses separate slot task:t1:lead
        XCTAssertEqual(
            coalescer.evaluate(taskId: "t1", kind: .queueThreeMinutes, occurredAt: t0),
            .deliver(slotId: "task:t1:lead", replacesExisting: false)
        )
    }

    func testLiveActivityContentStateSnakeCaseAndInvertedEpochSafety() throws {
        let apnsJSON = """
        {
          "phase": "running",
          "start_at_epoch": 1700002000,
          "end_at_epoch": 1700001000,
          "completion_confirmed": false,
          "timing_source": "upstream",
          "time_offset_minutes": 2,
          "updated_at_epoch": 1700002000
        }
        """
        let state = try JSONDecoder().decode(LaundryActivityContentState.self, from: Data(apnsJSON.utf8))
        XCTAssertEqual(state.phase, .running)
        XCTAssertEqual(state.timingSource, .upstream)
        XCTAssertEqual(state.timeOffsetMinutes, 2)

        // Inverted start > end MUST NOT produce invalid ClosedRange (lowerBound <= upperBound).
        let range = state.safeTimerRange()
        XCTAssertLessThanOrEqual(range.lowerBound, range.upperBound)

        // Past endAtEpoch or isStale == true transitions to awaitingConfirmation.
        let normal = LaundryActivityContentState(
            phase: .running,
            startAtEpoch: 1_700_000_000,
            endAtEpoch: 1_700_001_800,
            completionConfirmed: false
        )
        XCTAssertFalse(normal.shouldShowAwaitingConfirmation(now: Date(timeIntervalSince1970: 1_700_000_600), isStale: false))
        XCTAssertTrue(normal.shouldShowAwaitingConfirmation(now: Date(timeIntervalSince1970: 1_700_000_600), isStale: true))
        XCTAssertTrue(normal.shouldShowAwaitingConfirmation(now: Date(timeIntervalSince1970: 1_700_001_800), isStale: false))
        XCTAssertEqual(
            normal.displayStatusText(now: Date(timeIntervalSince1970: 1_700_001_805), isStale: false),
            "即将完成 · 等待设备确认"
        )
    }

    func testWidgetTimelinePlannerIdleNeverAndExactFinishTransition() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        // Nil or empty snapshot -> 1 .empty entry + .never (zero background refresh).
        let emptyPlan = WidgetTimelinePlanner.plan(snapshot: nil, now: now)
        XCTAssertEqual(emptyPlan.entries.count, 1)
        XCTAssertEqual(emptyPlan.entries[0].mode, .empty)
        XCTAssertEqual(emptyPlan.reloadPolicy, .never)

        // Confirmed completed -> 1 .readyForPickup + .never.
        let completedSnapshot = WidgetRedactedSnapshot(
            generatedAt: now,
            tasks: [
                WidgetRedactedTask(
                    id: "t1",
                    machineId: "m1",
                    machineName: "1 号机",
                    finishAt: now.addingTimeInterval(-60),
                    completionConfirmed: true
                )
            ]
        )
        let donePlan = WidgetTimelinePlanner.plan(snapshot: completedSnapshot, now: now)
        XCTAssertEqual(donePlan.entries[0].mode, .readyForPickup)
        XCTAssertEqual(donePlan.reloadPolicy, .never)

        // Stale > 25 min -> .unverified + .after(now + 15 min).
        let staleSnapshot = WidgetRedactedSnapshot(
            generatedAt: now.addingTimeInterval(-26 * 60),
            tasks: [
                WidgetRedactedTask(
                    id: "t2",
                    machineId: "m2",
                    machineName: "2 号机",
                    finishAt: now.addingTimeInterval(10 * 60),
                    completionConfirmed: false
                )
            ]
        )
        let stalePlan = WidgetTimelinePlanner.plan(snapshot: staleSnapshot, now: now)
        XCTAssertEqual(stalePlan.entries[0].mode, .unverified)
        XCTAssertEqual(stalePlan.reloadPolicy, .after(now.addingTimeInterval(15 * 60)))

        // Active task -> discrete entries ending at EXACT finishAt with .awaitingConfirmation.
        let finishAt = now.addingTimeInterval(5 * 60)
        let activeSnapshot = WidgetRedactedSnapshot(
            generatedAt: now,
            tasks: [
                WidgetRedactedTask(
                    id: "t3",
                    machineId: "m3",
                    machineName: "3 号机",
                    startAt: now.addingTimeInterval(-25 * 60),
                    finishAt: finishAt,
                    completionConfirmed: false
                )
            ]
        )
        let activePlan = WidgetTimelinePlanner.plan(snapshot: activeSnapshot, now: now)
        XCTAssertGreaterThanOrEqual(activePlan.entries.count, 2)
        XCTAssertEqual(activePlan.entries.first?.mode, .running(remainingMinutes: 5))
        XCTAssertEqual(activePlan.entries.last?.date, finishAt)
        XCTAssertEqual(activePlan.entries.last?.mode, .awaitingConfirmation)
        XCTAssertEqual(activePlan.entries.last?.statusText, "即将完成 · 等待设备确认")
    }

    func testCallbackPrefersNonemptyAuthCodeRegardlessOfQueryOrder() throws {
        for (query, expected): (String, String?) in [
            ("code=fallback&authCode=preferred", "preferred"),
            ("authCode=&code=fallback", "fallback"),
            ("authCode=&code=", nil),
        ] {
            let url = try XCTUnwrap(URL(string: "https://weshirt.laoker.cc/auth/ios-callback?\(query)&state=fixture"))
            XCTAssertEqual(
                UniversalLinkRouter.resolve(url: url),
                .authCallback(authCode: expected, state: "fixture", error: nil, errorDescription: nil)
            )
        }
    }

    func testUniversalLinkRouterEnforcesSameOriginAndRoutesCorrectly() {
        let authURL = URL(string: "https://weshirt.laoker.cc/auth/ios-callback?authCode=abc123&state=xyz789")!
        XCTAssertEqual(
            UniversalLinkRouter.resolve(url: authURL),
            .authCallback(authCode: "abc123", state: "xyz789", error: nil, errorDescription: nil)
        )

        let inviteURL = URL(string: "https://weshirt.laoker.cc/invite/ticket_12345678")!
        XCTAssertEqual(UniversalLinkRouter.resolve(url: inviteURL), .invite(ticket: "ticket_12345678"))

        let hashInviteURL = URL(string: "https://weshirt.laoker.cc/#/social?ticket=ticket_98765432")!
        XCTAssertEqual(UniversalLinkRouter.resolve(url: hashInviteURL), .invite(ticket: "ticket_98765432"))

        // Real backend signed ticket format: <base64url>.<64hex> (> 64 chars with dot separator).
        let signedTicket = "eyJ0eXBlIjoic29jaWFsLWludml0ZSIsImludml0ZUlkIjoiaV9hYmMxMjMiLCJraW5kIjoiZnJpZW5kIiwiZXhwIjoxNzY1MDAwMDAwMDAwfQ." + String(repeating: "a1b2c3d4", count: 8)
        let signedSocialURL = URL(string: "https://weshirt.laoker.cc/#/social?ticket=\(signedTicket)")!
        XCTAssertEqual(UniversalLinkRouter.resolve(url: signedSocialURL), .invite(ticket: signedTicket))
        let signedInviteURL = URL(string: "https://weshirt.laoker.cc/invite/\(signedTicket)")!
        XCTAssertEqual(UniversalLinkRouter.resolve(url: signedInviteURL), .invite(ticket: signedTicket))

        // Reject malformed dot patterns (`..`, leading/trailing `.`).
        XCTAssertFalse(ShareLinks.isValidTicket("abc..def12345"))
        XCTAssertFalse(ShareLinks.isValidTicket(".abcdef12345"))
        XCTAssertFalse(ShareLinks.isValidTicket("abcdef12345."))

        let skillURL = URL(string: "https://weshirt.laoker.cc/#/assistant?skill=old_skill")!
        XCTAssertEqual(UniversalLinkRouter.resolve(url: skillURL), .deprecatedSkillLink(skill: "old_skill"))

        // Cross-origin or HTTP links MUST be rejected.
        XCTAssertNil(UniversalLinkRouter.resolve(url: URL(string: "https://evil.example.com/auth/ios-callback?authCode=a&state=b")!))
        XCTAssertNil(UniversalLinkRouter.resolve(url: URL(string: "http://weshirt.laoker.cc/invite/ticket_12345678")!))
    }
}
