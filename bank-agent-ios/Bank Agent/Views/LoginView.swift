//
//  LoginView.swift
//  Bank Agent
//
//  Token sign-in when the backend enables auth, otherwise the demo customer picker.
//

import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var app: AppContext
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    let isRoot: Bool

    @State private var token = ""
    @State private var busy = false
    @State private var selectingUser: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

                if !app.connected {
                    offlineNote
                }

                if app.authEnabled {
                    tokenForm
                } else {
                    customerPicker
                }
            }
            .padding(20)
        }
        .background(Color.appBackground)
        .navigationTitle(isRoot ? "" : "Switch customer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isRoot ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if !isRoot {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .accessibilityLabel("Back")
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "building.columns.fill")
                    .font(.title2)
                    .foregroundStyle(Color.brand)
                Text("Bank Agent")
                    .font(.largeTitle.bold())
                    .foregroundStyle(Color.primaryText)
            }
            Text(app.authEnabled ? "Sign in with your access token" : "Choose a demo customer to continue")
                .font(.subheadline)
                .foregroundStyle(Color.secondaryText)
            if app.isDemo {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.slash")
                    Text("Backend unreachable — using seeded on-device demo data")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.warning)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.warning.opacity(0.12), in: Capsule())
            }
        }
    }

    private var offlineNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text("Backend unreachable – cached data may be shown.")
        }
        .font(.footnote)
        .foregroundStyle(Color.warning)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.warning.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var tokenForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            SecureField("Bearer token", text: $token)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .fieldStyle()
                .accessibilityLabel("Access token")
            Button {
                guard !busy else { return }
                guard !token.trimmed.isEmpty else {
                    app.showToast("Enter the bearer token")
                    return
                }
                busy = true
                Task {
                    do {
                        try await app.loginWithToken(token)
                        token = ""
                        if !isRoot { router.path = [] }
                    } catch {
                        app.showToast(error.localizedDescription)
                    }
                    busy = false
                }
            } label: {
                if busy {
                    ProgressView().tint(.white)
                } else {
                    Text("Sign in")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(busy)
            .accessibilityLabel("Sign in")

            Text("The token determines your identity; the customer picker is disabled.")
                .font(.footnote)
                .foregroundStyle(Color.secondaryText)
        }
    }

    private var customerPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(app.users) { user in
                Button {
                    guard selectingUser == nil else { return }
                    selectingUser = user.id
                    Task {
                        await app.selectUser(user.id)
                        app.showToast("Signed in as \(user.displayName) (demo)")
                        selectingUser = nil
                        if !isRoot { router.path = [] }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Text(String(user.displayName.prefix(1)))
                            .font(.headline)
                            .foregroundStyle(Color.white)
                            .frame(width: 42, height: 42)
                            .background(Color.brand, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.displayName)
                                .font(.headline)
                                .foregroundStyle(Color.primaryText)
                            Text("\(user.segment) · \(user.homeBranch)")
                                .font(.footnote)
                                .foregroundStyle(Color.secondaryText)
                        }
                        Spacer()
                        if selectingUser == user.id {
                            ProgressView().tint(.brand)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                    .card(padding: 13)
                }
                .buttonStyle(.plain)
                .disabled(selectingUser != nil)
                .accessibilityLabel("\(user.displayName), \(user.segment), \(user.homeBranch)")
            }

            if app.users.isEmpty {
                EmptyStateView(
                    icon: "person.2.slash",
                    title: "No customers available",
                    message: "Check the backend URL in Settings or the connection screen."
                )
            }

            Text("Demo identity only. Do not use with real customer data.")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
                .padding(.top, 6)
        }
    }
}
