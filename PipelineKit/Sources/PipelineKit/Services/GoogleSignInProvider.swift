import Foundation
import GoogleSignIn
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What Pipeline keeps of a signed-in Google user.
struct GoogleSignedInUser: Equatable, Sendable {
    var userID: String?
    var email: String?
    var displayName: String?
    var avatarURLString: String?
    var accessToken: String
    var refreshToken: String?
    var grantedScopes: [String]
}

/// Google's sign-in SDK, behind a protocol so tests and the UI tour never reach Google.
@MainActor
protocol GoogleSignInProvider {
    var hasCurrentUser: Bool { get }
    func restore() async throws -> GoogleSignedInUser
    func signIn() async throws -> GoogleSignedInUser
    func refreshCurrentUser() async throws -> GoogleSignedInUser
    func signOut()
}

enum GoogleSignInFailure: Equatable {
    /// Google no longer accepts the saved sign-in.
    case rejected
    /// The SDK found no sign-in in the keychain, which is also what it says when it can't read the keychain.
    case noSavedSession
    case cancelled
    /// Offline, Google busy, or anything else that may pass.
    case temporary

    /// AppAuth reports token errors under this domain; it isn't a direct dependency.
    static let tokenErrorDomain = "org.openid.appauth.oauth_token"
    static let invalidGrantCode = -10

    init(_ error: Error) {
        let error = error as NSError
        switch (error.domain, error.code) {
        case (Self.tokenErrorDomain, Self.invalidGrantCode):
            self = .rejected
        case (kGIDSignInErrorDomain, GIDSignInError.hasNoAuthInKeychain.rawValue):
            self = .noSavedSession
        case (kGIDSignInErrorDomain, GIDSignInError.canceled.rawValue):
            self = .cancelled
        default:
            self = .temporary
        }
    }
}

@MainActor
struct GoogleSDKSignInProvider: GoogleSignInProvider {
    var hasCurrentUser: Bool { GIDSignIn.sharedInstance.currentUser != nil }

    func restore() async throws -> GoogleSignedInUser {
        configureIfPossible()
        return GoogleSignedInUser(try await GIDSignIn.sharedInstance.restorePreviousSignIn())
    }

    func signIn() async throws -> GoogleSignedInUser {
        configureIfPossible()
        guard let presenter = Self.presenter else {
            throw GoogleOAuthServiceError.missingPresentingWindow
        }
        let result = try await GIDSignIn.sharedInstance.signIn(
            withPresenting: presenter,
            hint: nil,
            additionalScopes: GoogleCalendarConfiguration.requiredScopes
        )
        return GoogleSignedInUser(result.user)
    }

    func refreshCurrentUser() async throws -> GoogleSignedInUser {
        guard let user = GIDSignIn.sharedInstance.currentUser else {
            throw GoogleOAuthServiceError.noAuthenticatedUser
        }
        return GoogleSignedInUser(try await user.refreshTokensIfNeeded())
    }

    func signOut() {
        GIDSignIn.sharedInstance.signOut()
    }

    private func configureIfPossible() {
        guard let clientID = GoogleCalendarConfiguration.clientID else { return }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
    }

    #if os(macOS)
    private static var presenter: NSWindow? {
        NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first(where: { $0.isVisible })
    }
    #else
    /// The frontmost view controller, since the settings screen may itself be in a sheet.
    private static var presenter: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        var controller = (scene?.keyWindow ?? scene?.windows.first)?.rootViewController
        while let presented = controller?.presentedViewController, !presented.isBeingDismissed {
            controller = presented
        }
        return controller
    }
    #endif
}

private extension GoogleSignedInUser {
    init(_ user: GIDGoogleUser) {
        self.init(
            userID: user.userID,
            email: user.profile?.email,
            displayName: user.profile?.name,
            avatarURLString: user.profile?.imageURL(withDimension: 96)?.absoluteString,
            accessToken: user.accessToken.tokenString,
            refreshToken: user.refreshToken.tokenString,
            grantedScopes: user.grantedScopes ?? []
        )
    }
}
