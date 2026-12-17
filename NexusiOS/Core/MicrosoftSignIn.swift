import SwiftUI
import AuthenticationServices
import CryptoKit
import Security

/// Sign-in with Microsoft (Entra ID), the same app registration the website
/// uses (frontend/src/authConfig.js), so the backend accepts the app's
/// tokens unchanged: it checks a Bearer **ID token** issued for this client
/// id by the Greens Global tenant (backend/auth.py `_email_from_bearer`).
///
/// OAuth 2.0 authorization code + PKCE in the system's secure web sheet
/// (no SDK). The redirect is MSAL's iOS format, so the one Entra change
/// needed is an iOS platform entry per bundle id (see `AppEnvironment`).
enum EntraConfig {
    /// Flip to `true` once IT has added the iOS platform for each bundle id
    /// (com.greensglobal.nexus, .beta, .dev) to the Nexus app registration.
    /// Until then Microsoft refuses the redirect (AADSTS50011), so Sign in
    /// signs you in locally on sample data instead.
    static let iosRedirectRegistered = true

    static let tenantId = "40966012-b88e-45c8-941a-341f87b9dc60"
    static let clientId = "be6f1e37-83a8-4a29-8b46-96d20beb32f9"
    /// MSAL's iOS format, `msauth.<bundle id>`, so each app (live, beta, dev)
    /// has its own redirect.
    static let redirectScheme = "msauth.\(AppEnvironment.current.bundleIdentifier)"
    static let redirectURI = "\(redirectScheme)://auth"
    /// `offline_access` adds a refresh token, so the app stays signed in.
    static let scopes = "openid profile email offline_access"
    /// The Nexus API for this build: production for the live app, the dev
    /// server for Beta and local builds.
    static var apiBaseURL: URL { AppEnvironment.current.apiBaseURL }

    static var authorizeURL: URL { URL(string: "https://login.microsoftonline.com/\(tenantId)/oauth2/v2.0/authorize")! }
    static var tokenURL: URL { URL(string: "https://login.microsoftonline.com/\(tenantId)/oauth2/v2.0/token")! }
}

/// Who's signed in, and fresh ID tokens for API calls.
@Observable
final class MicrosoftAuth {
    enum State: Equatable {
        case signedOut
        case signedIn(email: String, name: String)
    }

    private(set) var state: State = .signedOut
    private(set) var isWorking = false
    /// Signed in on this phone only (no Microsoft token): the app runs on
    /// sample data. Used until the Entra redirect is registered.
    private(set) var isLocal = false
    var problem: String?

    private var idToken = ""
    private var idTokenExpiry = Date.distantPast
    /// One refresh at a time, shared by every caller that needs a token.
    private var refreshing: Task<String, Error>?

    init() {
        // A local sign-in lasts until Microsoft sign-in is switched on.
        if !EntraConfig.iosRedirectRegistered, let email = UserDefaults.standard.string(forKey: "nexus.localEmail") {
            isLocal = true
            state = .signedIn(email: email, name: UserDefaults.standard.string(forKey: "nexus.localName") ?? email)
            return
        }
        // Back from the Keychain: signed in until the refresh token stops working.
        if let saved = Keychain.read("nexus.idToken"), let claims = JWT.claims(saved), Keychain.read("nexus.refreshToken") != nil {
            idToken = saved
            idTokenExpiry = claims.expiry
            state = .signedIn(email: claims.email, name: claims.name)
        }
    }

    var email: String {
        if case .signedIn(let email, _) = state { return email }
        return ""
    }

    var name: String {
        if case .signedIn(_, let name) = state { return name }
        return ""
    }

    // MARK: Sign in / out

    /// Opens Microsoft's sign-in page in the secure web sheet and trades the
    /// code it returns for tokens.
    func signIn(using session: WebAuthenticationSession) async {
        isWorking = true
        problem = nil
        defer { isWorking = false }
        let verifier = PKCE.verifier()
        let state = UUID().uuidString
        var components = URLComponents(url: EntraConfig.authorizeURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "client_id", value: EntraConfig.clientId),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: EntraConfig.redirectURI),
            .init(name: "response_mode", value: "query"),
            .init(name: "scope", value: EntraConfig.scopes),
            .init(name: "state", value: state),
            .init(name: "code_challenge", value: PKCE.challenge(for: verifier)),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "prompt", value: "select_account"),
        ]
        do {
            let callback: URL
            if #available(iOS 17.4, *) {
                callback = try await session.authenticate(using: components.url!,
                                                          callback: .customScheme(EntraConfig.redirectScheme),
                                                          preferredBrowserSession: .shared,
                                                          additionalHeaderFields: [:])
            } else {
                // iOS 17.0–17.3: the older form of the same call.
                callback = try await session.authenticate(using: components.url!,
                                                          callbackURLScheme: EntraConfig.redirectScheme,
                                                          preferredBrowserSession: .shared)
            }
            let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            if let error = value("error") {
                problem = Self.explain(error, value("error_description"))
                return
            }
            guard value("state") == state, let code = value("code") else {
                problem = "Sign-in didn't complete. Please try again."
                return
            }
            try await redeem([
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": EntraConfig.redirectURI,
                "code_verifier": verifier,
            ])
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // Closed the sheet: nothing to report.
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Signs in on this phone without Microsoft (sample data), while Entra
    /// doesn't accept the iPhone app's redirect yet.
    func signInLocally(email: String, name: String) {
        let address = email.trimmingCharacters(in: .whitespaces).lowercased()
        let display = name.trimmingCharacters(in: .whitespaces)
        UserDefaults.standard.set(address, forKey: "nexus.localEmail")
        UserDefaults.standard.set(display.isEmpty ? address : display, forKey: "nexus.localName")
        problem = nil
        isLocal = true
        state = .signedIn(email: address, name: display.isEmpty ? address : display)
    }

    func signOut() {
        UserDefaults.standard.removeObject(forKey: "nexus.localEmail")
        UserDefaults.standard.removeObject(forKey: "nexus.localName")
        isLocal = false
        Keychain.delete("nexus.idToken")
        Keychain.delete("nexus.refreshToken")
        idToken = ""
        idTokenExpiry = .distantPast
        refreshing?.cancel()
        refreshing = nil
        state = .signedOut
    }

    // MARK: Tokens

    /// An ID token good for at least five more minutes, refreshing it if
    /// needed. Signing out (or a dead refresh token) throws.
    func token() async throws -> String {
        if !idToken.isEmpty, idTokenExpiry.timeIntervalSinceNow > 300 { return idToken }
        if let refreshing { return try await refreshing.value }
        let task = Task { () throws -> String in
            defer { refreshing = nil }
            guard let refresh = Keychain.read("nexus.refreshToken") else { throw SignInError.signedOut }
            do {
                try await redeem(["grant_type": "refresh_token", "refresh_token": refresh])
                return idToken
            } catch {
                // The refresh token was revoked or expired: sign in again.
                if (error as? SignInError) == .rejected { signOut() }
                throw error
            }
        }
        refreshing = task
        return try await task.value
    }

    /// Posts to the token endpoint and keeps what comes back.
    private func redeem(_ fields: [String: String]) async throws {
        var form = fields
        form["client_id"] = EntraConfig.clientId
        form["scope"] = EntraConfig.scopes
        var request = URLRequest(url: EntraConfig.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.map { "\($0.key)=\(Self.formEncode($0.value))" }.joined(separator: "&").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let id = json["id_token"] as? String,
              let claims = JWT.claims(id) else {
            problem = Self.explain(json["error"] as? String ?? "", json["error_description"] as? String)
            throw SignInError.rejected
        }
        idToken = id
        idTokenExpiry = claims.expiry
        Keychain.save("nexus.idToken", id)
        if let refresh = json["refresh_token"] as? String { Keychain.save("nexus.refreshToken", refresh) }
        state = .signedIn(email: claims.email, name: claims.name)
    }

    /// Entra's codes in words; the redirect mismatch is the one to expect
    /// until IT adds the iOS platform to the app registration.
    private static func explain(_ code: String, _ description: String?) -> String {
        let detail = description ?? ""
        if detail.contains("AADSTS50011") || detail.contains("redirect URI") {
            return "Microsoft sign-in isn't set up for the iPhone app yet. IT needs to add the iOS platform (bundle id com.greensglobal.nexus) to the Nexus app registration."
        }
        if code == "access_denied" { return "Sign-in was cancelled or isn't allowed for this account." }
        if code == "invalid_grant" { return "Your session ended. Please sign in again." }
        return detail.isEmpty ? "Sign-in failed (\(code.isEmpty ? "unknown error" : code))." : detail.components(separatedBy: "\r\n").first ?? detail
    }

    private static func formEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

enum SignInError: LocalizedError, Equatable {
    case signedOut, rejected
    var errorDescription: String? {
        switch self {
        case .signedOut: "You're signed out. Sign in with Microsoft to continue."
        case .rejected: "Microsoft didn't accept the sign-in. Please sign in again."
        }
    }
}

// MARK: - Helpers

/// PKCE: a random verifier and its SHA-256 challenge (RFC 7636).
private enum PKCE {
    static func verifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Reads (doesn't verify) an ID token's claims; the backend verifies it.
enum JWT {
    struct Claims {
        var email: String
        var name: String
        var expiry: Date
    }

    static func claims(_ token: String) -> Claims? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        // The backend reads preferred_username / email / upn the same way.
        let email = (json["preferred_username"] as? String) ?? (json["email"] as? String) ?? (json["upn"] as? String) ?? ""
        let exp = (json["exp"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? .distantPast
        return Claims(email: email.lowercased(), name: (json["name"] as? String) ?? email, expiry: exp)
    }
}

/// The few Keychain calls the tokens need (this device only, after first unlock).
enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.greensglobal.nexus.ios",
         kSecAttrAccount as String: key]
    }

    static func save(_ key: String, _ value: String) {
        SecItemDelete(query(key) as CFDictionary)
        var item = query(key)
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func read(_ key: String) -> String? {
        var item = query(key)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: String) {
        SecItemDelete(query(key) as CFDictionary)
    }
}
