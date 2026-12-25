#if DEBUG
import Foundation
import GoogleSignIn
import Security

/// Plays Google for the UI tour: a made-up account, two calendars and two events, with nothing sent or saved.
/// Debug builds only.
public enum GoogleCalendarStandIn {
    @MainActor
    public static func install() {
        URLProtocol.registerClass(StandInCalendarAPI.self)
        GoogleOAuthService.shared.useStandIn(
            StandInSignInProvider(),
            credentialStore: GoogleCalendarCredentialStore(keychain: MemoryKeychain().calls)
        )
    }
}

@MainActor
private final class StandInSignInProvider: GoogleSignInProvider {
    private var user: GoogleSignedInUser?

    var hasCurrentUser: Bool { user != nil }

    func signIn() async throws -> GoogleSignedInUser {
        let user = GoogleSignedInUser(
            userID: "stand-in", email: "sam@example.com", displayName: "Sam Doe",
            accessToken: "stand-in-token", refreshToken: nil, grantedScopes: GoogleCalendarConfiguration.requiredScopes
        )
        self.user = user
        return user
    }

    func restore() async throws -> GoogleSignedInUser { try await refreshCurrentUser() }

    func refreshCurrentUser() async throws -> GoogleSignedInUser {
        guard let user else {
            throw NSError(domain: kGIDSignInErrorDomain, code: GIDSignInError.hasNoAuthInKeychain.rawValue)
        }
        return user
    }

    func signOut() { user = nil }
}

/// A keychain in memory. With `refusesAccessGroup` it answers like an iPhone asked for a group without its team prefix.
final class MemoryKeychain {
    private(set) var items: [String: Data] = [:]
    var refusesAccessGroup = false
    var deleteStatus: OSStatus?

    var calls: KeychainCalls {
        KeychainCalls(
            copyMatching: { [self] query, result in
                guard let key = key(query) else { return errSecMissingEntitlement }
                guard let data = items[key] else { return errSecItemNotFound }
                result?.pointee = data as CFData
                return errSecSuccess
            },
            add: { [self] query in
                guard let key = key(query) else { return errSecMissingEntitlement }
                guard items[key] == nil else { return errSecDuplicateItem }
                items[key] = (query as NSDictionary)[kSecValueData] as? Data
                return errSecSuccess
            },
            delete: { [self] query in
                if let deleteStatus { return deleteStatus }
                guard let key = key(query) else { return errSecMissingEntitlement }
                return items.removeValue(forKey: key) == nil ? errSecItemNotFound : errSecSuccess
            }
        )
    }

    /// Nil when the query names an access group this keychain refuses.
    private func key(_ query: CFDictionary) -> String? {
        let query = query as NSDictionary
        guard !refusesAccessGroup || query[kSecAttrAccessGroup] == nil else { return nil }
        return "\(query[kSecAttrService] ?? "")/\(query[kSecAttrAccount] ?? "")"
    }
}

private final class StandInCalendarAPI: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "www.googleapis.com"
            && request.value(forHTTPHeaderField: "Authorization") == "Bearer stand-in-token"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let body: String
        if url.path.hasSuffix("/calendarList") {
            body = """
            { "items": [
              { "id": "sam@example.com", "summary": "Sam Doe", "backgroundColor": "#4986e7", "primary": true },
              { "id": "interviews", "summary": "Interviews", "backgroundColor": "#16a765" }
            ] }
            """
        } else if request.httpMethod == "GET" {
            let events = url.path.contains("sam@example.com") ? Self.events : ""
            body = #"{ "items": [\#(events)], "nextSyncToken": "stand-in-sync" }"#
        } else {
            body = Self.event(id: "stand-in-written", summary: "Written by Pipeline", details: "", days: 3, hour: 9)
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static var events: String {
        [
            event(id: "stand-in-1", summary: "Contoso system design interview",
                  details: "An hour with the Contoso platform team.", days: 5, hour: 15),
            event(id: "stand-in-2", summary: "Fabrikam phone screen",
                  details: "Intro call about the Backend Engineer role at Fabrikam.", days: 7, hour: 11)
        ].joined(separator: ",")
    }

    private static func event(id: String, summary: String, details: String, days: Int, hour: Int) -> String {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: days, to: Date()) ?? Date()
        let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        let formatter = ISO8601DateFormatter()
        return """
        { "id": "\(id)", "etag": "\(id)-1", "status": "confirmed", "summary": "\(summary)", "description": "\(details)",
          "location": "Google Meet", "organizer": { "email": "recruiting@example.com" },
          "start": { "dateTime": "\(formatter.string(from: start))" },
          "end": { "dateTime": "\(formatter.string(from: start.addingTimeInterval(3600)))" } }
        """
    }
}
#endif
