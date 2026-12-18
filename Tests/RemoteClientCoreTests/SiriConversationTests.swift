import Foundation
import RemoteClientCore
import RemoteProtocol
import XCTest

final class SiriConversationTests: XCTestCase {
    private let mac = UUID()

    func testTypingSurvivesRepeatedInterruptionsAndRequiresExplicitSendToSameMac() {
        var panel = SiriConversation()
        panel.begin(on: mac)
        panel.draft = "  明天的天气？  "
        panel.interrupt()
        panel.interrupt()
        XCTAssertEqual(panel.draft, "  明天的天气？  ")
        XCTAssertTrue(panel.hasSendableDraft)
        XCTAssertFalse(panel.canPrepare(on: nil))
        XCTAssertFalse(panel.canPrepare(on: UUID()))
        XCTAssertTrue(panel.canPrepare(on: mac))
        XCTAssertNil(panel.prepare(on: nil))
        XCTAssertNil(panel.prepare(on: UUID()))
        XCTAssertFalse(panel.submit(on: mac))
        XCTAssertEqual(panel.prepare(on: mac), "明天的天气？")
        XCTAssertFalse(panel.submit(on: UUID()))
        XCTAssertTrue(panel.submit(on: mac))
        XCTAssertFalse(panel.submit(on: mac))
        XCTAssertNil(panel.prepare(on: mac))
    }

    func testInterruptedBeforeDispatchRestoresQuestionWithoutReplaying() {
        var panel = SiriConversation()
        panel.begin(on: mac)
        panel.draft = "第一条"
        XCTAssertNotNil(panel.prepare(on: mac))
        XCTAssertTrue(panel.resignActive())
        XCTAssertFalse(panel.sending)
        XCTAssertEqual(panel.draft, "第一条")
        XCTAssertFalse(panel.submit(on: mac))
        XCTAssertEqual(panel.error, "Cancelled before sending.")
        XCTAssertNotNil(panel.prepare(on: mac))
        panel.draft = "第二条"
        panel.interrupt()
        XCTAssertEqual(panel.question, "第一条")
        XCTAssertEqual(panel.draft, "第二条")
    }

    func testControlCenterPreservesDraftAndInFlightReply() {
        var panel = SiriConversation()
        panel.begin(on: mac)
        panel.draft = "问题"
        XCTAssertFalse(panel.resignActive())
        XCTAssertEqual(panel.draft, "问题")
        XCTAssertNotNil(panel.prepare(on: mac))
        XCTAssertTrue(panel.submit(on: mac))
        XCTAssertFalse(panel.resignActive())
        XCTAssertTrue(panel.sending)
        var result = MacResult()
        result.output = "回答"
        panel.finish(result)
        XCTAssertEqual(panel.answer, "回答")
        XCTAssertFalse(panel.sending)
        XCTAssertNil(panel.error)
    }

    func testDisconnectAfterSubmissionNeverRestoresSubmittedTextAndIgnoresLateReply() {
        var panel = SiriConversation()
        panel.begin(on: mac)
        panel.draft = "设置提醒"
        XCTAssertNotNil(panel.prepare(on: mac))
        XCTAssertTrue(panel.submit(on: mac))
        panel.interrupt()
        panel.begin(on: mac)
        var reply = MacResult()
        reply.output = "过期结果"
        panel.finish(reply)
        XCTAssertFalse(panel.sending)
        XCTAssertFalse(panel.submit(on: mac))
        XCTAssertEqual(panel.error, MacResult.disconnected.summary)
        XCTAssertEqual(panel.question, "设置提醒")
        XCTAssertTrue(panel.answer.isEmpty)
        XCTAssertTrue(panel.draft.isEmpty)
    }

    func testDisconnectResultBeforeStatusPreservesNewDraft() {
        var panel = SiriConversation()
        panel.begin(on: mac)
        panel.draft = "第一条"
        XCTAssertNotNil(panel.prepare(on: mac))
        XCTAssertTrue(panel.submit(on: mac))
        panel.draft = "下一条"
        panel.finish(.disconnected)
        panel.interrupt()
        XCTAssertEqual(panel.draft, "下一条")
        XCTAssertEqual(panel.error, MacResult.disconnected.summary)
        XCTAssertEqual(panel.prepare(on: mac), "下一条")
        XCTAssertNil(panel.error)
    }

    func testCompletedAnswerSurvivesInterruptionButNeverChangesMac() {
        var panel = SiriConversation()
        panel.begin(on: mac)
        panel.draft = "问题"
        XCTAssertNotNil(panel.prepare(on: mac))
        XCTAssertTrue(panel.submit(on: mac))
        var reply = MacResult()
        reply.output = "回答"
        reply.truncated = true
        panel.finish(reply)
        panel.draft = "新问题"
        panel.interrupt()
        XCTAssertEqual(panel.answer, "回答")
        XCTAssertTrue(panel.truncated)
        panel.begin(on: UUID())
        XCTAssertTrue(panel.answer.isEmpty)
        XCTAssertTrue(panel.question.isEmpty)
        XCTAssertTrue(panel.draft.isEmpty)
        XCTAssertFalse(panel.truncated)
    }

    func testInputLimitAndQueueFailure() {
        var panel = SiriConversation()
        panel.begin(on: mac)
        panel.draft = "  "
        XCTAssertNil(panel.prepare(on: mac))
        panel.draft = String(repeating: "字", count: 342)
        XCTAssertNil(panel.prepare(on: mac))
        panel.draft = String(repeating: "字", count: 341) + "?"
        XCTAssertEqual(panel.prepare(on: mac)?.utf8.count, 1024)
        panel.finish(MacResult(.failed, "Another action is running."))
        XCTAssertFalse(panel.sending)
        XCTAssertEqual(panel.draft.utf8.count, 1024)
        XCTAssertEqual(panel.error, "Another action is running.")
    }
}
