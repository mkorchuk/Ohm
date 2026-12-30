import Testing
@testable import OhmKit

@Suite struct PollBackoffTests {
    @Test func successKeepsTheNormalInterval() {
        #expect(PollBackoff.delay(base: .seconds(3), failures: 0) == .seconds(3))
    }

    @Test func failuresDoubleTheWaitUpToTheMaximum() {
        #expect(PollBackoff.delay(base: .seconds(3), failures: 1) == .seconds(6))
        #expect(PollBackoff.delay(base: .seconds(3), failures: 2) == .seconds(12))
        #expect(PollBackoff.delay(base: .seconds(3), failures: 5) == .seconds(60))
        #expect(PollBackoff.delay(base: .seconds(3), failures: 500) == .seconds(60))
    }

    @Test func aSlowBaseIsNeverShortened() {
        #expect(PollBackoff.delay(base: .seconds(600), failures: 3) == .seconds(600))
    }
}
