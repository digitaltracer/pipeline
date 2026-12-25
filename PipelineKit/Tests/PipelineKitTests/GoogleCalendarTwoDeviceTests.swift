#if DEBUG
import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import PipelineKit

// MARK: - A Google calendar both devices talk to

/// Holds events by calendar and id, as Google does: a taken id is refused, and a deleted event keeps its id.
private final class FakeGoogle: @unchecked Sendable {
    let token = "fake-\(UUID().uuidString)"
    private let lock = NSLock()
    private var events: [String: [String: Any]] = [:]
    private var order: [String] = []
    private var requests: [String] = []
    private var failure: Int?

    init() { FakeGoogleProtocol.register(self) }

    var log: [String] { lock.withLock { requests } }
    var live: [[String: Any]] {
        lock.withLock { order.compactMap { events[$0] }.filter { $0["status"] as? String != "cancelled" } }
    }

    func live(kind: String) -> [[String: Any]] { live.filter { Self.tags($0)["pipelineEventKind"] == kind } }

    static func tags(_ event: [String: Any]) -> [String: String] {
        (event["extendedProperties"] as? [String: Any])?["private"] as? [String: String] ?? [:]
    }

    /// Every change moves the etag on, as Google's do.
    func put(_ id: String, _ fields: [String: Any]) {
        lock.withLock { store(id, fields) }
    }

    private func store(_ id: String, _ fields: [String: Any]) {
        if events[id] == nil { order.append(id) }
        var event = events[id] ?? [:]
        let version = (event["version"] as? Int ?? 0) + 1
        event.merge(fields) { $1 }
        event["id"] = id
        event["status"] = fields["status"] ?? "confirmed"
        event["version"] = version
        event["etag"] = "\(id)-\(version)"
        events[id] = event
    }

    func failNext(_ status: Int?) { lock.withLock { failure = status } }

    func answer(_ request: URLRequest, body: Data) -> (Int, Data) {
        lock.withLock {
            let parts = (request.url?.path ?? "").components(separatedBy: "/")
            let id = parts.last ?? ""
            let method = request.httpMethod ?? "GET"
            requests.append("\(method) \(id)")
            if let failure { return (failure, Data("{}".utf8)) }

            func reply(_ object: [String: Any]) -> (Int, Data) {
                (200, (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
            }
            let sent = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            switch (method, id) {
            case ("GET", "calendarList"):
                return reply(["items": [["id": "primary", "summary": "Primary", "primary": true]]])
            case ("GET", "events"):
                return reply(["items": order.compactMap { events[$0] }, "nextSyncToken": "sync"])
            case ("POST", "events"):
                let new = sent["id"] as? String ?? "random\(order.count)"
                guard events[new] == nil else { return (409, Data("{}".utf8)) }
                store(new, sent)
                return reply(events[new]!)
            case ("GET", _):
                return events[id].map(reply) ?? (404, Data("{}".utf8))
            case ("PUT", _):
                guard events[id] != nil else { return (404, Data("{}".utf8)) }
                store(id, sent)
                return reply(events[id]!)
            default:
                store(id, ["status": "cancelled"])
                return (204, Data())
            }
        }
    }
}

/// Finds the right fake by its token, so tests can run side by side.
private final class FakeGoogleProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var servers: [String: FakeGoogle] = [:]

    static func register(_ server: FakeGoogle) { lock.withLock { servers["Bearer \(server.token)"] = server } }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeGoogleProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let header = request.value(forHTTPHeaderField: "Authorization") ?? ""
        guard let server = Self.lock.withLock({ Self.servers[header] }), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired))
            return
        }
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[0..<count]) }
            stream.close()
        }
        let (status, data) = server.answer(request, body: body)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class SilentScheduler: NotificationScheduling {
    func add(_ request: UNNotificationRequest) async throws {}
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}
    func removeAllPendingNotificationRequests() {}
    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}
}

// MARK: - A device with its own store and sign-in

@MainActor
private final class Device {
    let container: ModelContainer
    let context: ModelContext
    let signIn = FakeSignIn()
    let connection = GoogleCalendarConnection()
    let oauth: GoogleOAuthService
    let interviews: GoogleCalendarInterviewSyncCoordinator
    let imports: GoogleCalendarImportCoordinator

    init(_ google: FakeGoogle, userID: String = "user-1", email: String = "sam@example.com") throws {
        container = try SharedContainer.makeInMemoryModelContainer()
        context = ModelContext(container)
        signIn.user.accessToken = google.token
        signIn.user.userID = userID
        signIn.user.email = email
        let notifications = NotificationService(
            testCenter: SuppressibleNotificationCenter(scheduler: SilentScheduler())
        )
        let calendar = GoogleCalendarService(session: FakeGoogleProtocol.session())
        let oauth = GoogleOAuthService(
            provider: signIn,
            credentialStore: GoogleCalendarCredentialStore(keychain: MemoryKeychain().calls),
            connection: connection,
            isConfigured: { true }
        )
        self.oauth = oauth
        interviews = GoogleCalendarInterviewSyncCoordinator(
            calendarService: calendar,
            connection: connection,
            notifications: { notifications },
            accessTokenProvider: { try await oauth.accessToken() }
        )
        imports = GoogleCalendarImportCoordinator(
            oauthService: oauth,
            calendarService: calendar,
            interviewSyncCoordinator: interviews,
            notifications: { notifications }
        )
    }

    func rows<Row: PersistentModel>(_ type: Row.Type) -> [Row] { (try? context.fetch(FetchDescriptor<Row>())) ?? [] }
    var application: JobApplication { rows(JobApplication.self)[0] }
    var records: [GoogleCalendarImportRecord] { rows(GoogleCalendarImportRecord.self) }
    var links: [GoogleCalendarInterviewLink] { rows(GoogleCalendarInterviewLink.self) }
    var interviewList: [ApplicationActivity] { rows(ApplicationActivity.self).filter { $0.kind == .interview } }

    func addApplication(id: UUID) throws {
        context.insert(JobApplication(id: id, companyName: "Contoso", role: "Engineer", location: "Remote", status: .interviewing))
        try context.save()
    }

    /// iCloud: copies the rows `other` has and this device doesn't, in any order.
    func receive(from other: Device, shuffled: Bool = false) throws {
        func missing<Row: PersistentModel>(_ type: Row.Type, _ id: KeyPath<Row, UUID>) -> [Row] {
            let known = Set(rows(type).map { $0[keyPath: id] })
            let new = other.rows(type).filter { !known.contains($0[keyPath: id]) }
            return shuffled ? new.shuffled() : new
        }
        for row in missing(GoogleCalendarAccount.self, \.id) {
            context.insert(GoogleCalendarAccount(id: row.id, googleUserID: row.googleUserID, email: row.email,
                                                 isConnected: row.isConnected, createdAt: row.createdAt))
        }
        for row in missing(GoogleCalendarSubscription.self, \.id) {
            context.insert(GoogleCalendarSubscription(id: row.id, calendarID: row.calendarID, title: row.title,
                                                      isSelected: row.isSelected, isWriteTarget: row.isWriteTarget, createdAt: row.createdAt))
        }
        for row in missing(ApplicationActivity.self, \.id) {
            context.insert(copy(row, application: rows(JobApplication.self).first { $0.id == row.application?.id }))
        }
        for row in missing(GoogleCalendarInterviewLink.self, \.id) {
            context.insert(GoogleCalendarInterviewLink(
                id: row.id, activityID: row.activityID, applicationID: row.applicationID,
                remoteCalendarID: row.remoteCalendarID, remoteCalendarName: row.remoteCalendarName,
                prepCalendarID: row.prepCalendarID, prepCalendarName: row.prepCalendarName,
                interviewEventID: row.interviewEventID, interviewEventETag: row.interviewEventETag,
                prepEventID: row.prepEventID, prepEventETag: row.prepEventETag,
                ownership: row.ownership, syncStatus: row.syncStatus, createdAt: row.createdAt
            ))
        }
        for row in missing(GoogleCalendarImportRecord.self, \.id) {
            context.insert(GoogleCalendarImportRecord(
                id: row.id, remoteCalendarID: row.remoteCalendarID, remoteCalendarName: row.remoteCalendarName,
                remoteEventID: row.remoteEventID, remoteETag: row.remoteETag, summary: row.summary, details: row.details,
                startDate: row.startDate, endDate: row.endDate, lastSeenAt: row.lastSeenAt, state: row.state, createdAt: row.createdAt,
                importedActivity: rows(ApplicationActivity.self).first { $0.id == row.importedActivity?.id }
            ))
        }
        try context.save()
    }

    private func copy(_ row: ApplicationActivity, application: JobApplication?) -> ApplicationActivity {
        let activity = ApplicationActivity(
            id: row.id, kind: row.kind, occurredAt: row.occurredAt, notes: row.notes, application: application,
            interviewStage: row.interviewStage, scheduledDurationMinutes: row.scheduledDurationMinutes
        )
        activity.rating = row.rating
        activity.createdAt = row.createdAt
        return activity
    }

    /// Everything a merge can change, in a form two devices can compare.
    var state: [String] {
        let accounts = rows(GoogleCalendarAccount.self).map { "account \($0.id) \($0.googleUserID) \($0.isConnected)" }
        let calendars = rows(GoogleCalendarSubscription.self).map { "calendar \($0.id) \($0.calendarID) \($0.isSelected) \($0.isWriteTarget)" }
        let activities = interviewList.map { "interview \($0.id) \($0.occurredAt.timeIntervalSince1970)" }
        let links = links.map { "link \($0.id) \($0.activityID) \($0.interviewEventID) \($0.prepEventID ?? "-") \($0.ownership)" }
        let records = records.map {
            "record \($0.id) \($0.remoteEventID) \($0.state) \($0.remoteETag ?? "-") \($0.importedActivity?.id.uuidString ?? "-")"
        }
        return (accounts + calendars + activities + links + records).sorted()
    }

    func merge() throws { try GoogleCalendarDuplicateMerger.merge(in: context) }
}

@MainActor
@Suite
struct GoogleCalendarTwoDeviceTests {
    private let google = FakeGoogle()
    private let start = Date().addingTimeInterval(5 * 24 * 3600)

    private func eventFields(_ summary: String = "Contoso system design interview", start: Date? = nil) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        let start = start ?? self.start
        return [
            "summary": summary,
            "description": "With the platform team.",
            "start": ["dateTime": formatter.string(from: start)],
            "end": ["dateTime": formatter.string(from: start.addingTimeInterval(3600))]
        ]
    }

    /// Two devices with the same application, each connected before iCloud has carried anything over.
    private func makeDevices() async throws -> (mac: Device, phone: Device) {
        let mac = try Device(google)
        let phone = try Device(google)
        let id = UUID()
        try mac.addApplication(id: id)
        try phone.addApplication(id: id)
        try await mac.imports.connect(in: mac.context)
        try await phone.imports.connect(in: phone.context)
        return (mac, phone)
    }

    private func exchange(_ one: Device, _ other: Device, shuffled: Bool = false) throws {
        try one.receive(from: other, shuffled: shuffled)
        try other.receive(from: one, shuffled: shuffled)
    }

    // MARK: Importing

    @Test func bothDevicesConnectingThenSyncingDoesNotCrashOrDuplicate() async throws {
        google.put("evt", eventFields())
        let (mac, phone) = try await makeDevices()
        try exchange(mac, phone)
        #expect(mac.records.count == 2)
        #expect(mac.rows(GoogleCalendarSubscription.self).count == 2)

        try await mac.imports.syncNow(in: mac.context)
        try await mac.imports.refreshCalendarList(in: mac.context)
        try await phone.imports.syncNow(in: phone.context)

        for device in [mac, phone] {
            #expect(device.records.count == 1)
            #expect(device.rows(GoogleCalendarSubscription.self).count == 1)
            #expect(device.rows(GoogleCalendarAccount.self).count == 1)
        }
        #expect(mac.state == phone.state)
    }

    @Test func oneEventImportedOnBothDevicesEndsAsOneInterviewAndOnePrepEvent() async throws {
        google.put("evt", eventFields())
        let (mac, phone) = try await makeDevices()
        for device in [mac, phone] {
            try await device.imports.acceptImport(device.records[0], into: device.application, in: device.context)
        }
        #expect(google.live(kind: "prep").count == 1)
        let deletesBefore = google.log.filter { $0.hasPrefix("DELETE") }.count

        try exchange(mac, phone)
        #expect(mac.interviewList.count == 2)
        try mac.merge()
        try phone.merge()

        #expect(mac.interviewList.count == 1)
        #expect(mac.links.count == 1)
        #expect(mac.records.map(\.state) == [.imported])
        #expect(mac.records[0].importedActivity?.id == mac.interviewList[0].id)
        #expect(mac.state == phone.state)
        #expect(google.log.filter { $0.hasPrefix("DELETE") }.count == deletesBefore)
        #expect(google.live(kind: "prep").count == 1)
    }

    @Test func acceptingARowAlreadyImportedOnTheOtherDeviceReusesItsInterview() async throws {
        google.put("evt", eventFields())
        let (mac, phone) = try await makeDevices()
        try await mac.imports.acceptImport(mac.records[0], into: mac.application, in: mac.context)
        try phone.receive(from: mac)
        let waiting = try #require(phone.records.first { $0.state == .pendingReview })

        try await phone.imports.acceptImport(waiting, into: phone.application, in: phone.context)

        #expect(phone.interviewList.count == 1)
        #expect(phone.records.count == 1)
        #expect(phone.links.count == 1)
        #expect(google.live(kind: "prep").count == 1)
    }

    @Test func aWaitingRowSettlesOnceTheOtherDevicesImportArrives() async throws {
        google.put("evt", eventFields())
        let (mac, phone) = try await makeDevices()
        try await mac.imports.acceptImport(mac.records[0], into: mac.application, in: mac.context)
        mac.context.delete(mac.records[0])
        try mac.context.save()

        try phone.receive(from: mac)
        try phone.merge()

        #expect(phone.records.map(\.state) == [.imported])
        #expect(phone.records[0].importedActivity?.id == mac.interviewList[0].id)
    }

    @Test func anIgnoredEventReturnsOnlyWhenItChanges() async throws {
        google.put("evt", eventFields())
        let (mac, _) = try await makeDevices()
        try mac.imports.ignoreImport(mac.records[0], in: mac.context)

        try await mac.imports.syncNow(in: mac.context)
        #expect(mac.records[0].state == .ignored)

        google.put("evt", eventFields(start: start.addingTimeInterval(7200)))
        try await mac.imports.syncNow(in: mac.context)
        #expect(mac.records[0].state == .pendingReview)
    }

    // MARK: What a merge must not touch

    @Test func interviewsWithAnythingOfTheirOwnBothStay() async throws {
        let changes: [(ApplicationActivity) -> Void] = [
            { $0.rating = 4 },
            { $0.notes = "Ask about on-call" },
            { $0.occurredAt = $0.occurredAt.addingTimeInterval(600) },
            { $0.interviewStage = .finalRound },
            { $0.importOrigin = .assistant }
        ]
        for (index, change) in changes.enumerated() {
            let google = FakeGoogle()
            google.put("evt", eventFields())
            let mac = try Device(google), phone = try Device(google)
            let id = UUID()
            for device in [mac, phone] {
                try device.addApplication(id: id)
                try await device.imports.connect(in: device.context)
                try await device.imports.acceptImport(device.records[0], into: device.application, in: device.context)
            }
            try mac.receive(from: phone)
            change(try #require(mac.interviewList.max { $0.createdAt < $1.createdAt }))
            try mac.merge()
            #expect(mac.interviewList.count == 2, "change \(index)")
            #expect(mac.links.count == 2, "change \(index)")
        }
    }

    @Test func aHandTypedInterviewLinkedToTheSameEventStays() async throws {
        google.put("evt", eventFields())
        let (mac, phone) = try await makeDevices()
        // Typed a day earlier; the import adopts it because it's at the same time.
        let typed = ApplicationActivity(kind: .interview, occurredAt: start, application: phone.application)
        typed.createdAt = Date().addingTimeInterval(-24 * 3600)
        phone.context.insert(typed)
        try phone.context.save()
        for device in [mac, phone] {
            try await device.imports.acceptImport(device.records[0], into: device.application, in: device.context)
        }

        try mac.receive(from: phone)
        try mac.merge()
        #expect(mac.interviewList.count == 2)
    }

    @Test func interviewsFiledUnderDifferentApplicationsBothStay() async throws {
        google.put("evt", eventFields())
        let (mac, phone) = try await makeDevices()
        let other = UUID()
        try mac.addApplication(id: other)
        try phone.addApplication(id: other)
        let first = try #require(mac.rows(JobApplication.self).first { $0.id != other })
        let second = try #require(phone.rows(JobApplication.self).first { $0.id == other })
        try await mac.imports.acceptImport(mac.records[0], into: first, in: mac.context)
        try await phone.imports.acceptImport(phone.records[0], into: second, in: phone.context)

        try exchange(mac, phone)
        try mac.merge()
        try phone.merge()
        #expect(mac.interviewList.count == 2)
        #expect(mac.records.count == 1)
        #expect(mac.state == phone.state)
    }

    @Test func twoGoogleEventsForOneInterviewKeepTheSurvivorsAndLeaveTheOther() throws {
        let device = try Device(google)
        google.put("one", eventFields())
        google.put("two", eventFields())
        let activity = UUID()
        for (index, event) in ["two", "one"].enumerated() {
            device.context.insert(GoogleCalendarInterviewLink(
                activityID: activity, applicationID: UUID(), remoteCalendarID: "primary", remoteCalendarName: "Primary",
                interviewEventID: event, ownership: .pipelineCreated, createdAt: Date(timeIntervalSinceReferenceDate: Double(100 - index))
            ))
        }
        try device.context.save()
        try device.merge()

        #expect(device.links.map(\.interviewEventID) == ["one"])
        #expect(google.live.count == 2)
        #expect(google.log.isEmpty)
    }

    // MARK: Same result everywhere

    /// Rows as several devices could have left them, inserted in a random order.
    private func insertDuplicates(into device: Device, ids: [UUID], application: UUID, shuffle: Bool) throws {
        try device.addApplication(id: application)
        func date(_ offset: Double) -> Date { Date(timeIntervalSinceReferenceDate: 1_000 + offset * 60) }
        var inserts: [() -> Void] = []
        let states: [GoogleCalendarImportState] = [.pendingReview, .imported, .ignored, .updatePending]
        for index in 0..<4 {
            inserts.append {
                device.context.insert(GoogleCalendarAccount(id: ids[index], googleUserID: "user-1", email: "sam@example.com",
                                                            isConnected: index == 2, createdAt: date(Double(index / 2))))
            }
            inserts.append {
                device.context.insert(GoogleCalendarSubscription(id: ids[index], calendarID: index % 2 == 0 ? "primary" : "work", title: "Calendar",
                                                                 isSelected: index == 1, isWriteTarget: true, createdAt: date(Double(index / 2))))
            }
            inserts.append {
                let activity = ApplicationActivity(id: ids[index], kind: .interview, occurredAt: date(10_000), notes: "Same", application: device.application)
                activity.createdAt = date(Double(index / 2))
                device.context.insert(activity)
                device.context.insert(GoogleCalendarInterviewLink(
                    id: ids[index + 4], activityID: ids[index], applicationID: application, remoteCalendarID: "primary", remoteCalendarName: "Primary",
                    interviewEventID: "evt", prepEventID: index == 3 ? "prep" : nil, ownership: .importedExternal, createdAt: date(Double(index / 2))
                ))
            }
            inserts.append {
                device.context.insert(GoogleCalendarImportRecord(
                    id: ids[index], remoteCalendarID: "primary", remoteCalendarName: "Primary", remoteEventID: "evt", remoteETag: "etag-\(index)",
                    startDate: date(10_000), endDate: date(10_060), lastSeenAt: date(Double(index)), state: states[index], createdAt: date(Double(index / 2))
                ))
            }
        }
        (shuffle ? inserts.shuffled() : inserts).forEach { $0() }
        try device.context.save()
    }

    @Test func anyOrderGivesTheSameSurvivorsAndASecondMergeChangesNothing() throws {
        let ids = (0..<8).map { _ in UUID() }
        let application = UUID()
        var expected: [String]?
        for round in 0..<12 {
            let device = try Device(google)
            try insertDuplicates(into: device, ids: ids, application: application, shuffle: round > 0)
            try device.merge()
            let merged = device.state
            #expect(merged.count == 6)
            #expect(merged == expected ?? merged, "round \(round)")
            expected = merged

            let stamps = device.records.map(\.updatedAt) + device.links.map(\.updatedAt)
            try device.merge()
            #expect(device.state == merged)
            #expect(device.records.map(\.updatedAt) + device.links.map(\.updatedAt) == stamps)
            #expect(!device.context.hasChanges)
        }
    }

    @Test func mergingOnBothSidesBeforeTheyMeetStillAgrees() async throws {
        google.put("evt", eventFields())
        google.put("evt-2", eventFields("Contoso phone screen", start: start.addingTimeInterval(24 * 3600)))
        for _ in 0..<6 {
            let (mac, phone) = try await makeDevices()
            let ipad = try Device(google)
            try ipad.addApplication(id: mac.application.id)
            try await ipad.imports.connect(in: ipad.context)
            for device in [mac, phone, ipad] {
                let record = try #require(device.records.first { $0.remoteEventID == "evt" })
                try await device.imports.acceptImport(record, into: device.application, in: device.context)
            }
            // The Mac meets the iPad and the iPhone meets the iPad, each merging alone.
            try mac.receive(from: ipad, shuffled: true)
            try phone.receive(from: ipad, shuffled: true)
            try mac.merge()
            try phone.merge()

            try exchange(mac, phone, shuffled: true)
            try mac.merge()
            try phone.merge()

            #expect(mac.state == phone.state)
            #expect(mac.interviewList.count == 1)
            #expect(mac.links.count == 1)
            #expect(mac.records.count == 2)
            #expect(mac.records.first { $0.remoteEventID == "evt" }?.state == .imported)
        }
    }

    // MARK: Writing to Google

    @Test func anInterviewWrittenByBothDevicesIsOneEvent() async throws {
        let (mac, phone) = try await makeDevices()
        let typed = ApplicationActivity(kind: .interview, occurredAt: start, application: mac.application, interviewStage: .phoneScreen)
        mac.context.insert(typed)
        try mac.context.save()
        try phone.receive(from: mac)
        let copy = phone.interviewList[0]

        await mac.interviews.syncActivity(typed, for: mac.application, in: mac.context)
        copy.occurredAt = start.addingTimeInterval(3600)
        await phone.interviews.syncActivity(copy, for: phone.application, in: phone.context)

        #expect(google.live(kind: "interview").count == 1)
        #expect(google.live(kind: "prep").count == 1)
        #expect(phone.links[0].interviewEventID == mac.links[0].interviewEventID)
        #expect(phone.links[0].syncStatus == .active)
        let allowed = Set("0123456789abcdefghijklmnopqrstuv")
        #expect(google.live.allSatisfy { Set($0["id"] as? String ?? "?").isSubset(of: allowed) })
    }

    @Test func aLinkBeingWrittenIsNotFoldedAway() async throws {
        let (mac, _) = try await makeDevices()
        let typed = ApplicationActivity(kind: .interview, occurredAt: start, application: mac.application)
        mac.context.insert(typed)
        let older = GoogleCalendarInterviewLink(
            activityID: typed.id, applicationID: mac.application.id, remoteCalendarID: "primary", remoteCalendarName: "Primary",
            interviewEventID: "evt", ownership: .pipelineCreated, createdAt: Date(timeIntervalSinceReferenceDate: 0)
        )
        async let write: Void = mac.interviews.syncActivity(typed, for: mac.application, in: mac.context)
        while !mac.interviews.isWriting { await Task.yield() }
        mac.context.insert(older)
        try mac.context.save()
        await mac.imports.restoreSessionIfPossible(in: mac.context)
        await write
        await mac.imports.restoreSessionIfPossible(in: mac.context)
        #expect(mac.links.map(\.id) == [older.id])
    }

    @Test func aTakenIDIsOnlyReusedForPipelinesOwnEvent() async throws {
        let (mac, _) = try await makeDevices()
        let typed = ApplicationActivity(kind: .interview, occurredAt: start, application: mac.application)
        mac.context.insert(typed)
        let interviewID = GoogleCalendarEventID.interview(activityID: typed.id)
        let prepID = GoogleCalendarEventID.prep(activityID: typed.id)
        google.put(interviewID, eventFields("Somebody else's"))
        google.put(prepID, ["status": "cancelled"])

        await mac.interviews.syncActivity(typed, for: mac.application, in: mac.context)

        #expect(google.live.first { $0["id"] as? String == interviewID }?["summary"] as? String == "Somebody else's")
        #expect(!google.log.contains("PUT \(interviewID)"))
        #expect(!google.log.contains("PUT \(prepID)"))
        #expect(google.live(kind: "interview").count == 1)
        #expect(google.live(kind: "prep").count == 1)
        #expect(mac.links[0].syncStatus == .active)
    }

    @Test func pipelinesOwnEventsNeverWaitForReviewOnceTheInterviewIsHere() async throws {
        let (mac, phone) = try await makeDevices()
        let typed = ApplicationActivity(kind: .interview, occurredAt: start, application: mac.application)
        mac.context.insert(typed)
        try mac.context.save()
        await mac.interviews.syncActivity(typed, for: mac.application, in: mac.context)

        // Google answers before iCloud does.
        try await phone.imports.syncNow(in: phone.context)
        #expect(phone.records.count == 1)
        try phone.receive(from: mac)
        try await phone.imports.syncNow(in: phone.context)
        #expect(phone.records.isEmpty)

        #expect(GoogleCalendarEventID.interviewActivityID(from: GoogleCalendarEventID.interview(activityID: typed.id)) == typed.id)
        #expect(GoogleCalendarEventID.interviewActivityID(from: "pipelineint123") == nil)
    }

    // MARK: Connected is per device

    @Test func aDeviceThatIsNotSignedInLeavesTheOtherAlone() async throws {
        let mac = try Device(google), phone = try Device(google)
        let id = UUID()
        try mac.addApplication(id: id)
        try phone.addApplication(id: id)
        try await mac.imports.connect(in: mac.context)
        try phone.receive(from: mac)
        let typed = ApplicationActivity(kind: .interview, occurredAt: start, application: phone.application)
        phone.context.insert(typed)
        phone.context.insert(GoogleCalendarInterviewLink(
            activityID: typed.id, applicationID: id, remoteCalendarID: "primary", remoteCalendarName: "Primary",
            interviewEventID: "evt", ownership: .pipelineCreated
        ))
        try phone.context.save()
        let requests = google.log.count

        for error in [GoogleErrors.noSession, GoogleErrors.offline, GoogleErrors.rejected] {
            phone.signIn.restoreError = error
            await phone.imports.restoreSessionIfPossible(in: phone.context)
            await phone.imports.syncIfNeeded(in: phone.context)
            await phone.interviews.syncActivity(typed, for: phone.application, in: phone.context)
        }

        let account = phone.rows(GoogleCalendarAccount.self)[0]
        #expect(account.isConnected)
        #expect(!phone.connection.isConnected(to: account))
        #expect(phone.links[0].syncStatus == .active)
        #expect(google.log.count == requests)
    }

    @Test func aConnectedMacStaysConnectedAfterTheUpdateEvenOffline() async throws {
        let mac = try Device(google)
        // What an older version left: credentials in the keychain and the synced account.
        try mac.oauth.credentialStore.save(googleCredentials())
        mac.context.insert(GoogleCalendarAccount(googleUserID: "user-1", email: "sam@example.com", isConnected: true))
        try mac.context.save()

        mac.signIn.restoreError = GoogleErrors.offline
        mac.imports.loadSavedSignIn()
        let account = mac.rows(GoogleCalendarAccount.self)[0]
        #expect(mac.connection.isConnected(to: account))
        await mac.imports.restoreSessionIfPossible(in: mac.context)
        #expect(mac.connection.isConnected(to: account))
        #expect(account.isConnected)
    }

    @Test func signingInSetsTheFlagOlderVersionsReadAndDisconnectLeavesIt() async throws {
        let mac = try Device(google)
        mac.context.insert(GoogleCalendarAccount(googleUserID: "user-1", email: "sam@example.com", isConnected: false))
        try mac.context.save()
        try await mac.imports.connect(in: mac.context)
        let account = mac.rows(GoogleCalendarAccount.self)[0]
        #expect(account.isConnected)

        mac.imports.disconnect()
        #expect(account.isConnected)
        #expect(!mac.connection.isConnected(to: account))
        #expect(!google.log.contains { $0.contains("revoke") })
    }

    @Test func anotherGoogleAccountDoesNotOverwriteTheSharedOneOnItsOwn() async throws {
        let mac = try Device(google)
        let phone = try Device(google, userID: "user-2", email: "other@example.com")
        try await mac.imports.connect(in: mac.context)
        try phone.receive(from: mac)
        await phone.imports.restoreSessionIfPossible(in: phone.context)
        let account = phone.rows(GoogleCalendarAccount.self)[0]
        #expect(account.googleUserID == "user-1")
        #expect(!phone.connection.isConnected(to: account))

        try await phone.imports.connect(in: phone.context)
        #expect(account.googleUserID == "user-2")
        #expect(phone.connection.isConnected(to: account))
    }

    @Test func syncsStartedTogetherAddOneRowPerEvent() async throws {
        let (mac, _) = try await makeDevices()
        google.put("evt", eventFields())
        async let first: Void = mac.imports.syncNow(in: mac.context)
        async let second: Void = mac.imports.syncNow(in: mac.context)
        async let third: Void = mac.imports.syncNow(in: mac.context)
        _ = try await (first, second, third)
        #expect(mac.records.count == 1)
    }
}
#endif
