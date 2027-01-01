import Foundation
import UIKit

enum ApolloAPIError: LocalizedError {
    case notConfigured
    case invalidURL
    case httpError(statusCode: Int, message: String)
    case deviceAlreadyExists(existingDeviceId: Int?)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Server URL and device token are not configured."
        case .invalidURL:
            return "Invalid server URL."
        case let .httpError(code, message):
            return "Server returned HTTP \(code): \(message)"
        case let .deviceAlreadyExists(existingId):
            if let existingId {
                return "This device is already registered (ID \(existingId)). Mint a device token in ApolloWeb and enter it below."
            }
            return "This device is already registered. Mint a device token in ApolloWeb and enter it below."
        case .invalidResponse:
            return "Unexpected response from server."
        }
    }
}

struct UsageEventPayload: Encodable, Equatable {
    let day: String
    let timestamp: String
    let segmentKey: String
    let minutesUsed: Int
    let mode: String
}

struct RegisterDeviceResult {
    let deviceId: Int
    let deviceToken: String
}

struct UsageUploadResult: Decodable {
    let deviceId: Int
    let accepted: Int
    let policy: DevicePolicy?
}

/// Preserves `Authorization` across HTTPS apex <-> www redirects (e.g. screentime.dad -> www.screentime.dad),
/// which URLSession otherwise strips by default.
private final class SameApexRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var redirected = request
        if let originalRequest = task.originalRequest,
           let auth = originalRequest.value(forHTTPHeaderField: "Authorization"),
           let oldURL = originalRequest.url,
           let newURL = request.url,
           oldURL.scheme?.lowercased() == "https",
           newURL.scheme?.lowercased() == "https",
           let oldHost = oldURL.host?.lowercased(),
           let newHost = newURL.host?.lowercased(),
           Self.isSameApex(oldHost, newHost) {
            redirected.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        completionHandler(redirected)
    }

    private static func isSameApex(_ a: String, _ b: String) -> Bool {
        let stripWWW: (String) -> String = { host in
            host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return stripWWW(a) == stripWWW(b)
    }
}

nonisolated enum ApnsEnvironment {
    static let sandbox = "sandbox"
    static let production = "production"

    /// Detects whether this build uses Apple's sandbox (Xcode dev) or production (TestFlight / App Store / Ad Hoc)
    /// APNs gateway by inspecting `embedded.mobileprovision` when present and falling back to build configuration.
    static var current: String {
        let profileData = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
            .flatMap { try? Data(contentsOf: $0) }
        #if DEBUG
        let isDebug = true
        #else
        let isDebug = false
        #endif
        return resolve(fromProvisioningData: profileData, isDebug: isDebug)
    }

    static func resolve(fromProvisioningData data: Data?, isDebug: Bool) -> String {
        if let data, let profileText = String(data: data, encoding: .isoLatin1) {
            if let keyRange = profileText.range(of: "<key>aps-environment</key>"),
               let startTag = profileText.range(of: "<string>", range: keyRange.upperBound..<profileText.endIndex),
               let endTag = profileText.range(of: "</string>", range: startTag.upperBound..<profileText.endIndex) {
                let value = profileText[startTag.upperBound..<endTag.lowerBound]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                if value == "development" {
                    return sandbox
                }
                if value == "production" {
                    return production
                }
            }
        }
        return isDebug ? sandbox : production
    }
}

final class ApolloAPIClient: @unchecked Sendable {
    static let shared = ApolloAPIClient()

    private let session: URLSession
    private let redirectDelegate = SameApexRedirectDelegate()

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        self.session = URLSession(configuration: config, delegate: redirectDelegate, delegateQueue: nil)
    }

    /// Registers this iOS device with `POST /api/devices` using a pairing key (`DEVICE_API_KEY` or `ADMIN_API_KEY`)
    /// and receives a scoped per-device bearer token (`apl_...`).
    func registerDevice(
        baseURL: URL,
        pairingKey: String,
        name: String,
        kind: ApolloDeviceKind,
        platformDeviceId: String,
        model: String,
        systemVersion: String
    ) async throws -> RegisterDeviceResult {
        let endpoint = baseURL.appendingPathComponent("api/devices")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(pairingKey)", forHTTPHeaderField: "Authorization")

        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"

        let body: [String: Any] = [
            "name": name,
            "type": kind.rawValue,
            "platformDeviceId": platformDeviceId,
            "issueToken": true,
            "tokenLabel": "\(name) (iOS)",
            "platformInfo": [
                "model": model,
                "systemVersion": systemVersion,
                "appVersion": appVersion,
            ],
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ApolloAPIError.invalidResponse
        }

        if http.statusCode == 409 {
            let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let existingId = parsed?["existingDeviceId"] as? Int
            throw ApolloAPIError.deviceAlreadyExists(existingDeviceId: existingId)
        }

        guard (200..<300).contains(http.statusCode) else {
            let message = Self.extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw ApolloAPIError.httpError(statusCode: http.statusCode, message: message)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let deviceId = json["id"] as? Int,
              let deviceToken = json["deviceToken"] as? String else {
            throw ApolloAPIError.invalidResponse
        }

        return RegisterDeviceResult(deviceId: deviceId, deviceToken: deviceToken)
    }

    /// Uploads a batch of usage segment events to `POST /api/usage/events`.
    func uploadUsageEvents(
        baseURL: URL,
        deviceToken: String,
        deviceId: Int?,
        events: [UsageEventPayload]
    ) async throws -> UsageUploadResult {
        let endpoint = baseURL.appendingPathComponent("api/usage/events")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization")

        struct BatchBody: Encodable {
            let deviceId: Int?
            let events: [UsageEventPayload]
        }

        request.httpBody = try JSONEncoder().encode(BatchBody(deviceId: deviceId, events: events))

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ApolloAPIError.invalidResponse
        }

        guard (200..<300).contains(http.statusCode) else {
            let message = Self.extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw ApolloAPIError.httpError(statusCode: http.statusCode, message: message)
        }

        return try JSONDecoder().decode(UsageUploadResult.self, from: data)
    }

    /// Polls `GET /api/devices/me/policy` for the latest manual/automatic lock state.
    func fetchDevicePolicy(
        baseURL: URL,
        deviceToken: String,
        deviceId: Int?
    ) async throws -> PolicyResponse {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("api/devices/me/policy"),
            resolvingAgainstBaseURL: false
        )
        if let deviceId {
            components?.queryItems = [URLQueryItem(name: "deviceId", value: String(deviceId))]
        }
        guard let endpoint = components?.url else {
            throw ApolloAPIError.invalidURL
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ApolloAPIError.invalidResponse
        }

        guard (200..<300).contains(http.statusCode) else {
            let message = Self.extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw ApolloAPIError.httpError(statusCode: http.statusCode, message: message)
        }

        return try JSONDecoder().decode(PolicyResponse.self, from: data)
    }

    /// Registers an APNs device token with `POST /api/devices/me/policy` for silent lock wakeups.
    func registerApnsToken(
        baseURL: URL,
        deviceToken: String,
        deviceId: Int?,
        apnsDeviceToken: String,
        apnsEnvironment: String = ApnsEnvironment.current
    ) async throws {
        let endpoint = baseURL.appendingPathComponent("api/devices/me/policy")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization")

        struct ApnsBody: Encodable {
            let deviceId: Int?
            let apnsDeviceToken: String
            let apnsEnvironment: String
        }

        request.httpBody = try JSONEncoder().encode(
            ApnsBody(
                deviceId: deviceId,
                apnsDeviceToken: apnsDeviceToken,
                apnsEnvironment: apnsEnvironment
            )
        )

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ApolloAPIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = Self.extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw ApolloAPIError.httpError(statusCode: http.statusCode, message: message)
        }
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = json["error"] as? String {
            return error
        }
        return String(data: data, encoding: .utf8)
    }
}
