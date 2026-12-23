import LocalAuthentication

enum Owner {
    static func verify(_ reason: String, context: LAContext = LAContext()) async throws {
        context.touchIDAuthenticationAllowableReuseDuration = 0
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else {
            throw HomeportError("Не удалось подтвердить личность.")
        }
        try Task.checkCancellation()
    }
}
