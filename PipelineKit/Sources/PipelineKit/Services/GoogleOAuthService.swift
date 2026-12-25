import Foundation

enum GoogleOAuthServiceError: LocalizedError {
    case missingConfiguration
    case missingPresentingWindow
    case noAuthenticatedUser
    case invalidTokenState
    case temporarilyUnavailable

    public var errorDescription: String? {
        switch self {
        case .missingConfiguration:
            return "Google Calendar is not configured yet. Add GOOGLE_CLIENT_ID, GOOGLE_REVERSED_CLIENT_ID, and the matching callback URL scheme to the app configuration."
        case .missingPresentingWindow:
            return "Pipeline could not find a window to present Google sign-in."
        case .noAuthenticatedUser:
            return "Google Calendar is not connected."
        case .invalidTokenState:
            return "Google sign-in completed, but Pipeline could not read the required access token."
        case .temporarilyUnavailable:
            return "Pipeline couldn't reach Google. You're still connected, so try again in a while."
        }
    }
}

enum GoogleSessionRestoreResult: Equatable {
    case restored(GoogleOAuthCredentialBundle)
    /// Google couldn't be asked. The saved sign-in, if there is one, still stands.
    case unavailable(GoogleOAuthCredentialBundle?)
    case signedOut
}

@MainActor
final class GoogleOAuthService {
    static let shared = GoogleOAuthService()

    private(set) var provider: GoogleSignInProvider
    private(set) var credentialStore: GoogleCalendarCredentialStore
    let connection: GoogleCalendarConnection
    private var isConfigured: () -> Bool
    private var restoring: Task<GoogleSessionRestoreResult, Never>?
    private var isSigningIn = false

    init(
        provider: GoogleSignInProvider? = nil,
        credentialStore: GoogleCalendarCredentialStore = .shared,
        connection: GoogleCalendarConnection? = nil,
        isConfigured: @escaping () -> Bool = { GoogleCalendarConfiguration.isConfigured }
    ) {
        self.provider = provider ?? GoogleSDKSignInProvider()
        self.credentialStore = credentialStore
        self.connection = connection ?? .shared
        self.isConfigured = isConfigured
    }

    #if DEBUG
    /// Swaps Google and the keychain for stand-ins, for the UI tour.
    func useStandIn(_ provider: GoogleSignInProvider, credentialStore: GoogleCalendarCredentialStore) {
        self.provider = provider
        self.credentialStore = credentialStore
        isConfigured = { true }
    }
    #endif

    func loadSavedSignIn() {
        connection.update(storedCredentials())
    }

    func storedCredentials() -> GoogleOAuthCredentialBundle? {
        try? credentialStore.load()
    }

    /// Google's SDK holds one request at a time, so callers share a restore, and none starts while sign-in is open.
    func restorePreviousSession() async -> GoogleSessionRestoreResult {
        if let restoring { return await restoring.value }
        guard isConfigured(), !isSigningIn else { return .unavailable(storedCredentials()) }

        let task = Task { await restore() }
        restoring = task
        let result = await task.value
        restoring = nil
        return result
    }

    private func restore() async -> GoogleSessionRestoreResult {
        do {
            return .restored(try keep(try await provider.restore()))
        } catch {
            switch GoogleSignInFailure(error) {
            case .rejected:
                disconnect()
                return .signedOut
            case .noSavedSession:
                // A keychain that can't be read now may still hold the session.
                do { _ = try credentialStore.load() } catch { return .unavailable(nil) }
                forget()
                return .signedOut
            case .cancelled, .temporary:
                return .unavailable(storedCredentials())
            }
        }
    }

    /// Throws `CancellationError` when the person closes Google's page.
    func signIn() async throws -> GoogleOAuthCredentialBundle {
        guard isConfigured() else {
            throw GoogleOAuthServiceError.missingConfiguration
        }

        isSigningIn = true
        defer { isSigningIn = false }
        _ = await restoring?.value

        do {
            return try keep(try await provider.signIn())
        } catch where GoogleSignInFailure(error) == .cancelled {
            throw CancellationError()
        }
    }

    func accessToken() async throws -> String {
        if provider.hasCurrentUser {
            do {
                return try keep(try await provider.refreshCurrentUser()).accessToken
            } catch let error as GoogleOAuthServiceError {
                throw error
            } catch where GoogleSignInFailure(error) == .rejected {
                disconnect()
                throw GoogleOAuthServiceError.noAuthenticatedUser
            } catch {
                throw GoogleOAuthServiceError.temporarilyUnavailable
            }
        }

        switch await restorePreviousSession() {
        case .restored(let credentials):
            return credentials.accessToken
        case .unavailable(.some):
            throw GoogleOAuthServiceError.temporarilyUnavailable
        case .unavailable(nil), .signedOut:
            throw GoogleOAuthServiceError.noAuthenticatedUser
        }
    }

    /// Forgets the sign-in on this device. Access stays granted at Google, since revoking it ends every device's sign-in.
    func disconnect() {
        provider.signOut()
        forget()
    }

    private func forget() {
        try? credentialStore.clear()
        connection.update(nil)
    }

    /// Google's SDK keeps its own copy, so a failed save here doesn't end the session.
    private func keep(_ user: GoogleSignedInUser) throws -> GoogleOAuthCredentialBundle {
        guard user.accessToken.nilIfBlank != nil else {
            throw GoogleOAuthServiceError.invalidTokenState
        }

        let stored = storedCredentials()
        let email = user.email ?? stored?.email ?? ""
        let credentials = GoogleOAuthCredentialBundle(
            googleUserID: user.userID ?? stored?.googleUserID ?? email,
            email: email,
            displayName: user.displayName ?? stored?.displayName,
            avatarURLString: user.avatarURLString ?? stored?.avatarURLString,
            accessToken: user.accessToken,
            refreshToken: user.refreshToken?.nilIfBlank ?? stored?.refreshToken,
            grantedScopes: user.grantedScopes.uniquedPreservingOrder(),
            lastUpdatedAt: Date()
        )
        try? credentialStore.save(credentials)
        connection.update(credentials)
        return credentials
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
