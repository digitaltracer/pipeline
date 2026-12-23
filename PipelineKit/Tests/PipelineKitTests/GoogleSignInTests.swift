#if DEBUG
import Foundation
import GoogleSignIn
import Security
import Testing
@testable import PipelineKit

@MainActor
final class FakeSignIn: GoogleSignInProvider {
    var hasCurrentUser = false
    var user = GoogleSignedInUser(
        userID: "user-1", email: "sam@example.com", displayName: "Sam",
        accessToken: "token", refreshToken: "refresh", grantedScopes: []
    )
    var restoreError: Error?
    var refreshError: Error?
    var signInError: Error?
    var onSignIn: () async -> Void = {}
    private(set) var restores = 0
    private(set) var signOuts = 0

    func restore() async throws -> GoogleSignedInUser {
        restores += 1
        await Task.yield()
        if let restoreError { throw restoreError }
        hasCurrentUser = true
        return user
    }

    func signIn() async throws -> GoogleSignedInUser {
        await onSignIn()
        if let signInError { throw signInError }
        hasCurrentUser = true
        return user
    }

    func refreshCurrentUser() async throws -> GoogleSignedInUser {
        if let refreshError { throw refreshError }
        return user
    }

    func signOut() {
        signOuts += 1
        hasCurrentUser = false
    }
}

enum GoogleErrors {
    static let offline = NSError(domain: "org.openid.appauth.general", code: -5)
    static let busy = NSError(domain: "org.openid.appauth.general", code: -6)
    static let unknown = NSError(domain: "somewhere.else", code: -10)
    static let otherTokenError = NSError(domain: "org.openid.appauth.oauth_token", code: -0xF000)
    static let rejected = NSError(domain: "org.openid.appauth.oauth_token", code: -10)
    static let noSession = NSError(domain: kGIDSignInErrorDomain, code: GIDSignInError.hasNoAuthInKeychain.rawValue)
    static let cancelled = NSError(domain: kGIDSignInErrorDomain, code: GIDSignInError.canceled.rawValue)
}

func googleCredentials(userID: String = "user-1", email: String = "sam@example.com") -> GoogleOAuthCredentialBundle {
    GoogleOAuthCredentialBundle(
        googleUserID: userID, email: email, accessToken: "saved", refreshToken: "saved-refresh",
        grantedScopes: [], lastUpdatedAt: Date(timeIntervalSinceReferenceDate: 0)
    )
}

struct GoogleCalendarCredentialStoreTests {
    @Test func savesReadsAndClearsWhenThePhoneRefusesTheAccessGroup() throws {
        let keychain = MemoryKeychain()
        keychain.refusesAccessGroup = true
        let store = GoogleCalendarCredentialStore(keychain: keychain.calls)

        #expect(try store.load() == nil)
        try store.save(googleCredentials())
        #expect(try store.load() == googleCredentials())

        // A new store on the same keychain, as after closing the app.
        #expect(try GoogleCalendarCredentialStore(keychain: keychain.calls).load() == googleCredentials())

        try store.save(googleCredentials(email: "other@example.com"))
        #expect(try store.load()?.email == "other@example.com")
        #expect(keychain.items.count == 1)

        try store.clear()
        #expect(keychain.items.isEmpty)
        #expect(try store.load() == nil)
    }

    @Test func otherKeychainErrorsAreStillReported() {
        let store = GoogleCalendarCredentialStore(keychain: KeychainCalls(
            copyMatching: { _, _ in errSecInteractionNotAllowed },
            add: { _ in errSecInteractionNotAllowed },
            delete: { _ in errSecInteractionNotAllowed }
        ))
        #expect(throws: (any Error).self) { try store.load() }
        #expect(throws: (any Error).self) { try store.save(googleCredentials()) }
        #expect(throws: (any Error).self) { try store.clear() }
    }
}

@MainActor
struct GoogleOAuthServiceTests {
    private let keychain = MemoryKeychain()
    private let signIn = FakeSignIn()
    private let connection = GoogleCalendarConnection()
    private let account = GoogleCalendarAccount(googleUserID: "user-1", email: "sam@example.com", isConnected: false)

    private func makeService() -> GoogleOAuthService {
        GoogleOAuthService(
            provider: signIn,
            credentialStore: GoogleCalendarCredentialStore(keychain: keychain.calls),
            connection: connection,
            isConfigured: { true }
        )
    }

    private func makeConnectedService() throws -> GoogleOAuthService {
        try GoogleCalendarCredentialStore(keychain: keychain.calls).save(googleCredentials())
        let service = makeService()
        service.loadSavedSignIn()
        return service
    }

    @Test(arguments: [GoogleErrors.offline, GoogleErrors.busy, GoogleErrors.unknown, GoogleErrors.otherTokenError])
    func aRestoreThatFailsForAPassingReasonKeepsTheSignIn(_ error: NSError) async throws {
        let service = try makeConnectedService()
        #expect(connection.isConnected(to: account))

        signIn.restoreError = error
        #expect(await service.restorePreviousSession() == .unavailable(googleCredentials()))
        #expect(service.storedCredentials() == googleCredentials())
        #expect(connection.isConnected(to: account))
        #expect(signIn.signOuts == 0)
        await #expect(throws: GoogleOAuthServiceError.temporarilyUnavailable) { try await service.accessToken() }

        signIn.restoreError = nil
        #expect(try await service.accessToken() == "token")
    }

    @Test func aSignInGoogleRejectsIsCleared() async throws {
        let service = try makeConnectedService()
        signIn.restoreError = GoogleErrors.rejected

        #expect(await service.restorePreviousSession() == .signedOut)
        #expect(service.storedCredentials() == nil)
        #expect(!connection.isConnected(to: account))
        #expect(signIn.signOuts == 1)
    }

    @Test func aRefreshGoogleRejectsIsCleared() async throws {
        let service = try makeConnectedService()
        signIn.hasCurrentUser = true
        signIn.refreshError = GoogleErrors.offline
        await #expect(throws: GoogleOAuthServiceError.temporarilyUnavailable) { try await service.accessToken() }
        #expect(connection.isConnected(to: account))

        signIn.refreshError = GoogleErrors.rejected
        await #expect(throws: GoogleOAuthServiceError.noAuthenticatedUser) { try await service.accessToken() }
        #expect(!connection.isConnected(to: account))
    }

    @Test func aMissingSessionClearsOursButNeverTheSDKs() async throws {
        let service = try makeConnectedService()
        signIn.restoreError = GoogleErrors.noSession

        #expect(await service.restorePreviousSession() == .signedOut)
        #expect(!connection.isConnected(to: account))
        #expect(signIn.signOuts == 0)
    }

    @Test func anUnreadableKeychainIsNotAMissingSession() async throws {
        signIn.restoreError = GoogleErrors.noSession
        connection.update(googleCredentials())
        let service = GoogleOAuthService(
            provider: signIn,
            credentialStore: GoogleCalendarCredentialStore(keychain: KeychainCalls(
                copyMatching: { _, _ in errSecInteractionNotAllowed }, add: { _ in errSecSuccess }, delete: { _ in errSecSuccess }
            )),
            connection: connection,
            isConfigured: { true }
        )
        #expect(await service.restorePreviousSession() == .unavailable(nil))
        #expect(connection.isConnected(to: account))
    }

    @Test func restoresAtTheSameTimeShareOneRequest() async throws {
        let service = try makeConnectedService()
        async let first = service.restorePreviousSession()
        async let second = service.restorePreviousSession()
        _ = await (first, second)
        #expect(signIn.restores == 1)
    }

    @Test func noRestoreStartsWhileSignInIsOpen() async throws {
        let service = makeService()
        signIn.onSignIn = { [signIn] in
            #expect(await service.restorePreviousSession() == .unavailable(nil))
            #expect(signIn.restores == 0)
        }
        _ = try await service.signIn()
        #expect(connection.isConnected(to: account))
        #expect(service.storedCredentials()?.accessToken == "token")
    }

    @Test func closingGooglesPageIsACancellation() async {
        signIn.signInError = GoogleErrors.cancelled
        await #expect(throws: CancellationError.self) { try await makeService().signIn() }
    }

    @Test func disconnectForgetsThisDevicesSignIn() throws {
        let service = try makeConnectedService()
        service.disconnect()
        #expect(keychain.items.isEmpty)
        #expect(!connection.isConnected(to: account))
        #expect(signIn.signOuts == 1)
    }

    @Test func anotherGoogleAccountIsNotConnected() {
        connection.update(googleCredentials(userID: "user-2", email: "other@example.com"))
        #expect(!connection.isConnected(to: account))
        #expect(!connection.isConnected(to: nil))
    }
}
#endif
