import AuthenticationServices
import CryptoKit
import FirebaseAuth
import FirebaseCore
import Foundation
import GoogleSignIn
import UIKit

@MainActor
@Observable
final class AuthService {
    var currentUser: User?
    var isLoading: Bool = false
    var authError: String?

    var isAuthenticated: Bool { currentUser != nil }
    var currentUserEmail: String? { currentUser?.email }
    var currentUserDisplayName: String? { currentUser?.displayName }
    var hasAppleProvider: Bool {
        currentUser?.providerData.contains { $0.providerID == "apple.com" } ?? false
    }

    /// Email accounts confirm deletion with their password; Apple and Google use their own sheets.
    var needsPasswordForDeletion: Bool {
        guard let providers = currentUser?.providerData.map(\.providerID) else { return false }
        return providers.contains("password")
            && !providers.contains("apple.com")
            && !providers.contains("google.com")
    }

    private var authStateHandle: AuthStateDidChangeListenerHandle?
    private var currentNonce: String?
    private var appleAuthCode: String?
    var needsAppleReAuthForDeletion: Bool = false
    private var appleReAuthContinuation: CheckedContinuation<ASAuthorization, Error>?

    init() {
        currentUser = Auth.auth().currentUser
        authStateHandle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in
                self?.currentUser = user
            }
        }
    }

    // MARK: - Apple

    /// Build the SHA-256 nonce for an in-flight Sign in with Apple request and remember
    /// the raw nonce so Firebase can verify the returned identity token.
    func makeAppleNonce() -> String {
        let raw = Self.randomNonceString()
        currentNonce = raw
        return Self.sha256(raw)
    }

    func completeAppleSignIn(result: Result<ASAuthorization, Error>) async {
        isLoading = true
        defer { isLoading = false }

        switch result {
        case .failure(let error):
            if (error as NSError).code != ASAuthorizationError.canceled.rawValue {
                authError = error.localizedDescription
            }

        case .success(let authorization):
            guard
                let appleCredential = authorization.credential as? ASAuthorizationAppleIDCredential,
                let nonce = currentNonce,
                let identityTokenData = appleCredential.identityToken,
                let idTokenString = String(data: identityTokenData, encoding: .utf8)
            else {
                authError = "Apple sign-in returned an unexpected response."
                return
            }

            let credential = OAuthProvider.appleCredential(
                withIDToken: idTokenString,
                rawNonce: nonce,
                fullName: appleCredential.fullName
            )
            let authCode = appleCredential.authorizationCode.flatMap {
                String(data: $0, encoding: .utf8)
            }

            do {
                try await Auth.auth().signIn(with: credential)
                appleAuthCode = authCode
                authError = nil
            } catch {
                authError = error.localizedDescription
            }
        }
    }

    // MARK: - Google

    func signInWithGoogle() async {
        isLoading = true
        defer { isLoading = false }

        do {
            guard let credential = try await requestGoogleCredential() else { return }
            try await Auth.auth().signIn(with: credential)
            authError = nil
        } catch {
            if Self.isGoogleCancellation(error) { return }
            authError = error.localizedDescription
        }
    }

    /// Runs the Google sign-in sheet. Returns nil, with `authError` set, when the
    /// sheet can't be shown or comes back without a token.
    private func requestGoogleCredential() async throws -> AuthCredential? {
        guard let clientID = FirebaseApp.app()?.options.clientID else {
            authError = "Missing Google client ID."
            return nil
        }

        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)

        guard let presenter = Self.topViewController() else {
            authError = "Could not present Google sign-in."
            return nil
        }

        let signInResult = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
        guard let idToken = signInResult.user.idToken?.tokenString else {
            authError = "Google sign-in did not return an ID token."
            return nil
        }
        return GoogleAuthProvider.credential(
            withIDToken: idToken,
            accessToken: signInResult.user.accessToken.tokenString
        )
    }

    /// GoogleSignIn surfaces .canceled as an NSError under its own domain.
    private static func isGoogleCancellation(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == kGIDSignInErrorDomain
            && nsError.code == GIDSignInError.canceled.rawValue
    }

    // MARK: - Email / password

    func signInWithEmail(email: String, password: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await Auth.auth().signIn(withEmail: email, password: password)
            authError = nil
        } catch {
            authError = Self.friendlyMessage(for: error)
        }
    }

    func createAccount(email: String, password: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await Auth.auth().createUser(withEmail: email, password: password)
            authError = nil
        } catch {
            authError = Self.friendlyMessage(for: error)
        }
    }

    // MARK: - Session

    func signOut() {
        do {
            try Auth.auth().signOut()
            GIDSignIn.sharedInstance.signOut()
            appleAuthCode = nil
            authError = nil
        } catch {
            authError = error.localizedDescription
        }
    }

    /// Required for App Store compliance — Apple mandates an in-app "delete account" path.
    /// Returns true only once the account is gone. `password` is needed when
    /// `needsPasswordForDeletion` is true.
    func deleteAccount(password: String = "") async -> Bool {
        guard let user = Auth.auth().currentUser else { return false }
        isLoading = true
        defer { isLoading = false }

        let hasApple = user.providerData.contains { $0.providerID == "apple.com" }

        do {
            if hasApple {
                let authorization = try await requestFreshAppleAuthorization()
                guard
                    let appleCredential = authorization.credential as? ASAuthorizationAppleIDCredential,
                    let nonce = currentNonce,
                    let tokenData = appleCredential.identityToken,
                    let idToken = String(data: tokenData, encoding: .utf8),
                    let codeData = appleCredential.authorizationCode,
                    let authCode = String(data: codeData, encoding: .utf8)
                else {
                    authError = "Could not complete Apple authorization for account deletion."
                    return false
                }
                let credential = OAuthProvider.appleCredential(
                    withIDToken: idToken,
                    rawNonce: nonce,
                    fullName: appleCredential.fullName
                )
                try await user.reauthenticate(with: credential)
                // Best effort: a failed revocation must not leave an account that can never be deleted.
                try? await Auth.auth().revokeToken(withAuthorizationCode: authCode)
                try await FirestoreService().deletePlayerData(uid: user.uid)
            } else {
                try await reauthenticateForDeletion(user, password: password)
                try await FirestoreService().deletePlayerData(uid: user.uid)
            }

            try await user.delete()
            // Drive the UI back to SignInView immediately; don't wait for the auth listener's Task dispatch.
            currentUser = nil
            try? Auth.auth().signOut()
            GIDSignIn.sharedInstance.signOut()
            appleAuthCode = nil
            authError = nil
            return true
        } catch {
            let nsError = error as NSError
            if nsError.domain == ASAuthorizationError.errorDomain,
               nsError.code == ASAuthorizationError.Code.canceled.rawValue {
                return false
            }
            if Self.isGoogleCancellation(error) { return false }
            authError = needsPasswordForDeletion && Self.isWrongPassword(error)
                ? "That password is incorrect. Your account hasn't been deleted."
                : Self.friendlyMessage(for: error)
            return false
        }
    }

    func clearError() {
        authError = nil
    }

    func provideAppleAuthForDeletion(_ result: Result<ASAuthorization, Error>) {
        needsAppleReAuthForDeletion = false
        guard let continuation = appleReAuthContinuation else { return }
        appleReAuthContinuation = nil
        switch result {
        case .success(let auth): continuation.resume(returning: auth)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }

    // MARK: - Account deletion helpers

    /// Firebase only deletes accounts that signed in within the last few minutes.
    /// Settle that before any data is erased, so a refusal can't leave an account
    /// with its save data gone.
    private func reauthenticateForDeletion(_ user: User, password: String) async throws {
        if user.providerData.contains(where: { $0.providerID == "google.com" }) {
            guard let credential = try await requestGoogleCredential() else {
                throw NSError(domain: AuthErrorDomain, code: AuthErrorCode.requiresRecentLogin.rawValue)
            }
            try await user.reauthenticate(with: credential)
            return
        }
        if needsPasswordForDeletion, let email = user.email {
            try await user.reauthenticate(with: EmailAuthProvider.credential(withEmail: email, password: password))
            return
        }
        // Both dates come from the server, so a wrong device clock doesn't matter.
        let token = try await user.getIDTokenResult(forcingRefresh: true)
        guard token.issuedAtDate.timeIntervalSince(token.authDate) < 4 * 60 else {
            throw NSError(domain: AuthErrorDomain, code: AuthErrorCode.requiresRecentLogin.rawValue)
        }
    }

    private static func isWrongPassword(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == AuthErrorDomain else { return false }
        return [AuthErrorCode.wrongPassword.rawValue, AuthErrorCode.invalidCredential.rawValue]
            .contains(nsError.code)
    }

    private func requestFreshAppleAuthorization() async throws -> ASAuthorization {
        try await withCheckedThrowingContinuation { continuation in
            appleReAuthContinuation = continuation
            needsAppleReAuthForDeletion = true
        }
    }

    // MARK: - Helpers

    private static func friendlyMessage(for error: Error) -> String {
        let nsError = error as NSError
        guard nsError.domain == AuthErrorDomain,
              let code = AuthErrorCode(rawValue: nsError.code)
        else {
            return error.localizedDescription
        }
        switch code {
        case .invalidEmail: return "That email address looks invalid."
        case .emailAlreadyInUse: return "An account already exists for that email."
        case .weakPassword: return "Password must be at least 6 characters."
        case .wrongPassword, .invalidCredential: return "Email or password is incorrect."
        case .userNotFound: return "No account found for that email."
        case .userDisabled: return "This account has been disabled."
        case .networkError: return "Network error — check your connection and try again."
        case .tooManyRequests: return "Too many attempts. Try again in a moment."
        case .requiresRecentLogin: return "For your security, sign out and back in, then delete your account within a few minutes."
        default: return nsError.localizedDescription
        }
    }

    private static func randomNonceString(length: Int = 32) -> String {
        precondition(length > 0)
        var bytes = [UInt8](repeating: 0, count: length)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "Unable to generate nonce: \(status)")
        let charset: [Character] = Array(
            "0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._"
        )
        return String(bytes.map { charset[Int($0) % charset.count] })
    }

    private static func sha256(_ input: String) -> String {
        let hashed = SHA256.hash(data: Data(input.utf8))
        return hashed.map { String(format: "%02x", $0) }.joined()
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard var top = scene?.keyWindow?.rootViewController else { return nil }
        while let presented = top.presentedViewController {
            top = presented
        }
        return top
    }
}

