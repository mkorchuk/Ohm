import Foundation
import Testing
@testable import OhmKit

@Suite struct PollBackoffTests {
    let base: Duration = .seconds(10)

    @Test func successKeepsTheNormalInterval() {
        #expect(PollBackoff.delay(base: base, error: nil, failures: 0) == base)
    }

    @Test func failuresDoubleTheWaitUpToTheMaximum() {
        let error = URLError(.notConnectedToInternet)
        #expect(PollBackoff.delay(base: base, error: error, failures: 1) == .seconds(20))
        #expect(PollBackoff.delay(base: base, error: error, failures: 2) == .seconds(40))
        #expect(PollBackoff.delay(base: base, error: error, failures: 5) == .seconds(300))
        #expect(PollBackoff.delay(base: base, error: error, failures: 500) == .seconds(300))
    }

    @Test func aSlowBaseIsNeverShortened() {
        let error = URLError(.timedOut)
        #expect(PollBackoff.delay(base: .seconds(600), error: error, failures: 3) == .seconds(600))
    }

    @Test func exhaustedQuotaWaitsLong() {
        let error = TuyaError.api(code: 28841004, message: "IoT Core trial quota is exhausted.")
        #expect(error.isQuotaExhausted)
        #expect(PollBackoff.delay(base: base, error: error, failures: 1) == .seconds(900))
    }

    @Test func otherAPIErrorsAreNotQuota() {
        #expect(!TuyaError.api(code: 1010, message: "token invalid").isQuotaExhausted)
        #expect(!TuyaError.http(status: 500).isQuotaExhausted)
    }
}
