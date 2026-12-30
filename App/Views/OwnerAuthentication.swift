import Foundation
import LocalAuthentication

/// Face ID, Touch ID or the device passcode (on the Mac, Touch ID or the login password).
enum OwnerAuthentication {
    /// True once the owner has proved who they are. A device with no passcode at all
    /// (such as a fresh simulator) has nothing stronger to check, so it's let through.
    static func unlock(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return error?.domain == LAErrorDomain && error?.code == LAError.Code.passcodeNotSet.rawValue
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
