// LoginView.swift
import SwiftUI
import AuthenticationServices

struct LoginView: View {
    @ObservedObject var authManager: AuthManager

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()

            VStack(spacing: 28) {
                Spacer()

                // MARK: - Branding
                VStack(spacing: 12) {
                    Image(systemName: "newspaper.fill")
                        .font(.system(size: 64))
                        .foregroundColor(.accentColor)

                    Text("NewsShow")
                        .font(.system(size: 34, weight: .bold))

                    Text("출근길 뉴스 라디오")
                        .font(.headline)
                        .foregroundStyle(.secondary)

                    Text("개인화 뉴스 요약 + Apple Music 라디오 경험")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 24)

                // MARK: - Sign in button
                SignInWithAppleButton(.signIn) { _ in
                    // request 구성은 AuthManager에서 하므로 여기서는 비움
                } onCompletion: { _ in
                    // ⚠️ 여기서 signInWithApple() 호출하지 않음
                }
                .signInWithAppleButtonStyle(.black)
                .frame(height: 52)
                .padding(.horizontal, 24)
                .onTapGesture {
                    authManager.signInWithApple()
                }

                // MARK: - Privacy / policy hint
                VStack(spacing: 6) {
                    Label("광고 없음 · 추적 없음", systemImage: "hand.raised.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("필수 정보만 사용하며, 뉴스 원문은 저장하지 않습니다.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)

                Spacer()

                // MARK: - Debug (optional)
                // 필요하면 주석 해제해서 상태 확인 가능
                /*
                Text(authManager.isSignedIn ? "Signed In" : "Signed Out")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                */
            }
            .padding(.vertical, 20)
        }
    }
}
