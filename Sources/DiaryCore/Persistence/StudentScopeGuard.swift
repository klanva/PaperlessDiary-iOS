import Foundation

/// Prevents delayed in-flight network responses from polluting newly selected student state (mirrors `StudentScope`).
@MainActor
public final class StudentScopeGuard {
    public private(set) var activeEducationId: Int = 0
    public private(set) var epoch: UInt64 = 0

    public init() {}

    @discardableResult
    public func selectStudent(educationId: Int) -> UInt64 {
        activeEducationId = educationId
        epoch &+= 1
        return epoch
    }

    @discardableResult
    public func reset() -> UInt64 {
        activeEducationId = 0
        epoch &+= 1
        return epoch
    }

    public func isCurrent(educationId: Int, ticketEpoch: UInt64) -> Bool {
        activeEducationId == educationId && epoch == ticketEpoch
    }
}
