import Foundation
import RemoteProtocol

/// Local presentation only. A connection change never produces a Mac action.
public struct SiriConversation: Sendable {
    public var draft = ""
    public private(set) var question = ""
    public private(set) var answer = ""
    public private(set) var truncated = false
    public var error: String?
    public private(set) var mac: UUID?
    private enum Submission { case idle, waiting, submitted }
    private var submission = Submission.idle
    public var sending: Bool { submission != .idle }
    private var waiting: Bool { submission == .waiting }
    public var prompt: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    public init() {}

    public mutating func begin(on mac: UUID) {
        if let previous = self.mac, previous != mac { self = Self() }
        self.mac = mac
    }

    public var hasSendableDraft: Bool { !sending && (1...1024).contains(prompt.utf8.count) }

    public func canPrepare(on mac: UUID?) -> Bool {
        mac != nil && self.mac == mac && hasSendableDraft
    }

    public mutating func prepare(on mac: UUID?) -> String? {
        guard canPrepare(on: mac) else { return nil }
        let text = prompt
        question = text
        draft = ""
        clearReply()
        submission = .waiting
        return text
    }

    public mutating func clearReply() {
        answer = ""
        error = nil
        truncated = false
    }

    /// Called only once the foreground request has acquired the control slot.
    public mutating func submit(on mac: UUID?) -> Bool {
        guard waiting, mac == self.mac else { return false }
        submission = .submitted
        return true
    }

    /// Transient loss of focus only cancels work still waiting to be sent.
    /// A submitted question may still receive its result on the same link.
    public mutating func resignActive() -> Bool {
        guard waiting else { return false }
        interrupt()
        return true
    }

    public mutating func interrupt() {
        switch submission {
        case .idle: return
        case .waiting:
            if draft.isEmpty {
                draft = question
                question = ""
            }
            error = "Cancelled before sending."
        case .submitted:
            error = MacResult.disconnected.summary
        }
        submission = .idle
    }

    public mutating func finish(_ result: MacResult) {
        guard sending else { return }
        if waiting {
            interrupt()
            error = result.summary
            return
        }
        submission = .idle
        if result.status == .completed, let output = result.output {
            answer = output
            truncated = result.truncated == true
        } else if result.status == .sent {
            question = ""
        } else {
            error = result.summary
        }
    }
}
