import Foundation

public typealias JobBoardTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

public struct JobBoardHTTPClient: Sendable {
    public static let defaultMaxResponseBytes = 8 * 1024 * 1024
    public static let defaultTimeout: TimeInterval = 20

    private let transport: JobBoardTransport
    private let maxResponseBytes: Int
    private let timeout: TimeInterval

    public init(
        transport: JobBoardTransport? = nil,
        maxResponseBytes: Int = JobBoardHTTPClient.defaultMaxResponseBytes,
        timeout: TimeInterval = JobBoardHTTPClient.defaultTimeout
    ) {
        self.transport = transport ?? Self.urlSessionTransport(maxResponseBytes: maxResponseBytes)
        self.maxResponseBytes = maxResponseBytes
        self.timeout = timeout
    }

    public static func urlSessionTransport(
        session: URLSession = .shared,
        maxResponseBytes: Int = JobBoardHTTPClient.defaultMaxResponseBytes
    ) -> JobBoardTransport {
        { request in
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw JobBoardFetchError.invalidResponse
            }
            if httpResponse.expectedContentLength > Int64(maxResponseBytes) || data.count > maxResponseBytes {
                throw JobBoardFetchError.responseTooLarge
            }
            return (data, httpResponse)
        }
    }

    func decode<T: Decodable>(_ type: T.Type, from components: URLComponents) async throws -> T {
        guard let url = components.url else {
            throw JobBoardFetchError.notFound
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as JobBoardFetchError {
            throw error
        } catch {
            throw JobBoardFetchError.transport(error)
        }

        switch response.statusCode {
        case 200..<300:
            break
        case 404:
            throw JobBoardFetchError.notFound
        case 429:
            throw JobBoardFetchError.rateLimited(retryAfter: Self.retryAfter(from: response))
        default:
            throw JobBoardFetchError.server(status: response.statusCode)
        }

        guard data.count <= maxResponseBytes else {
            throw JobBoardFetchError.responseTooLarge
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw JobBoardFetchError.invalidResponse
        }
    }

    private static func retryAfter(from response: HTTPURLResponse) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After") else { return nil }
        return TimeInterval(value.trimmingCharacters(in: .whitespaces))
    }
}
