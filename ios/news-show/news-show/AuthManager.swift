import Foundation
import AuthenticationServices
import Combine

@MainActor
final class AuthManager: NSObject, ObservableObject {

    static let shared = AuthManager()

    // 로그인 상태
    @Published var isSignedIn: Bool = false
    @Published var userId: String? = nil

    private let userIdKey = "savedUserId"

    override init() {
        super.init()
        // 저장된 userId 복원 — 앱 재시작 시 재인증 없이 바로 사용
        if let saved = UserDefaults.standard.string(forKey: userIdKey) {
            userId = saved
            isSignedIn = true
        }
    }

    // MARK: - Sign in with Apple

    func signInWithApple() {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]

        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        controller.performRequests()
    }
}

// MARK: - ASAuthorizationControllerDelegate

extension AuthManager: ASAuthorizationControllerDelegate {

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
            return
        }

        // Apple에서 내려주는 안정적인 user identifier
        let userIdentifier = credential.user

        self.userId = userIdentifier
        self.isSignedIn = true
        UserDefaults.standard.set(userIdentifier, forKey: userIdKey)

        // Firestore 유저 문서 생성 (없으면)
        Task {
            do {
                try await FirestoreService.shared.ensureUserDocument(userId: userIdentifier)
                print("[Auth] Firestore 유저 문서 확인/생성 완료: \(userIdentifier)")
            } catch {
                print("[Auth] Firestore 유저 문서 생성 실패: \(error)")
            }
        }
    }

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithError error: Error
    ) {
        print("Apple 로그인 실패:", error.localizedDescription)
    }
    
    func signOut() {
        userId = nil
        isSignedIn = false
        UserDefaults.standard.removeObject(forKey: userIdKey)
    }
}

// MARK: - Presentation Anchor

extension AuthManager: ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first,
              let window = windowScene.windows.first(where: { $0.isKeyWindow }) else {
            // fallback (실제로 거의 안 타지만, 컴파일 요구사항 충족용)
            return UIWindow(windowScene: UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first!)
        }

        return window
    }
}
