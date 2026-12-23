import Foundation
import Observation
import SwiftData

/// The Google sign-in this device holds. The account, calendars and imports sync between devices; this doesn't.
@MainActor
@Observable
public final class GoogleCalendarConnection {
    public static let shared = GoogleCalendarConnection()

    private var userID: String?
    private var email: String?

    /// Saved credentials count as connected, before Google has been asked and while it can't be reached.
    func update(_ credentials: GoogleOAuthCredentialBundle?) {
        if userID != credentials?.googleUserID { userID = credentials?.googleUserID }
        if email != credentials?.email { email = credentials?.email }
    }

    /// False when this device is signed in with another Google account than the one Pipeline follows.
    public func isConnected(to account: GoogleCalendarAccount?) -> Bool {
        guard let account else { return false }
        if let userID, !userID.isEmpty, userID == account.googleUserID { return true }
        guard let email, !email.isEmpty else { return false }
        return email.caseInsensitiveCompare(account.email) == .orderedSame
    }
}

extension GoogleCalendarAccount {
    /// The one account every device follows; the oldest while duplicates wait to be folded.
    @MainActor
    static func followed(in context: ModelContext) -> GoogleCalendarAccount? {
        let accounts = (try? context.fetch(FetchDescriptor<GoogleCalendarAccount>())) ?? []
        return GoogleCalendarDuplicateMerger.oldestFirst(accounts, \.createdAt, \.id).first
    }
}
