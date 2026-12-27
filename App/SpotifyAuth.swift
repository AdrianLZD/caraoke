import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

enum AppError: LocalizedError {
    case message(String)
    case rateLimited(TimeInterval)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .rateLimited: return "Spotify pidió bajar el ritmo; reintentando…"
        }
    }
}

/// Inicio de sesión con PKCE: no usa ni necesita el Client Secret.
@MainActor
final class SpotifyAuth: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = SpotifyAuth()
    static let redirectURI = "letrascar://callback"

    @Published private(set) var isLoggedIn: Bool
    @Published var clientID: String {
        didSet { UserDefaults.standard.set(clientID, forKey: "clientID") }
    }

    private var accessToken: String?
    private var expiresAt = Date.distantPast
    private var session: ASWebAuthenticationSession?

    private override init() {
        clientID = UserDefaults.standard.string(forKey: "clientID") ?? ""
        isLoggedIn = Keychain.read() != nil
        super.init()
    }

    func login() async throws {
        clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let verifier = Self.random(64)
        let state = Self.random(16)
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))

        var parts = URLComponents(string: "https://accounts.spotify.com/authorize")!
        parts.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "scope", value: "user-read-currently-playing"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge)
        ]
        let callback = try await authorize(parts.url!)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        guard value("state") == state else {
            throw AppError.message("La respuesta de Spotify no es válida. Intenta de nuevo.")
        }
        guard let code = value("code") else {
            throw AppError.message("Spotify no autorizó el acceso: \(value("error") ?? "sin detalle")")
        }
        try await requestToken([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Self.redirectURI,
            "client_id": clientID,
            "code_verifier": verifier
        ])
        isLoggedIn = true
    }

    func logout() {
        Keychain.delete()
        accessToken = nil
        expiresAt = .distantPast
        isLoggedIn = false
    }

    func invalidateAccessToken() { accessToken = nil }

    func validToken() async throws -> String {
        if let accessToken, expiresAt > Date().addingTimeInterval(60) { return accessToken }
        guard let refresh = Keychain.read() else {
            isLoggedIn = false
            throw AppError.message("Vuelve a conectar Spotify.")
        }
        try await requestToken([
            "grant_type": "refresh_token",
            "refresh_token": refresh,
            "client_id": clientID
        ])
        guard let accessToken else { throw AppError.message("Spotify no devolvió un token.") }
        return accessToken
    }

    private func authorize(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "letrascar") { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else {
                    continuation.resume(throwing: error ?? AppError.message("Inicio de sesión cancelado."))
                }
            }
            session.presentationContextProvider = self
            self.session = session
            session.start()
        }
    }

    private struct TokenResponse: Decodable {
        let access_token: String
        let expires_in: Double
        let refresh_token: String?
    }

    private func requestToken(_ fields: [String: String]) async throws {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&").data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            if String(decoding: data, as: UTF8.self).contains("invalid_grant") {
                logout()
                throw AppError.message("La sesión caducó. Vuelve a conectar Spotify.")
            }
            throw AppError.message("Spotify rechazó el inicio de sesión (\(status)). Revisa el Client ID.")
        }
        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        accessToken = token.access_token
        expiresAt = Date().addingTimeInterval(token.expires_in)
        if let refresh = token.refresh_token { Keychain.save(refresh) }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }

    private static func random(_ count: Int) -> String {
        base64URL(Data((0..<count).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

enum Keychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "letrascar.spotify",
        kSecAttrAccount as String: "refresh"
    ]

    static func save(_ value: String) {
        delete()
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        // Permite leerlo con el iPhone bloqueado, que es lo normal en el coche.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func read() -> String? {
        var search = query
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}
