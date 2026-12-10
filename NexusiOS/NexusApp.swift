import SwiftUI
import AuthenticationServices

@main
struct NexusApp: App {
    /// Chosen under More > Settings > Appearance; `system` follows the device.
    @AppStorage("nx.appearance") private var appearance: AppAppearance = .system
    @State private var auth = MicrosoftAuth()

    var body: some Scene {
        WindowGroup {
            AppEntryView()
                .environment(auth)
                .preferredColorScheme(appearance.colorScheme)
        }
    }
}

/// Signed in → the app on live data. Signed out → the sign-in screen, which
/// can also open the app on sample data (demos, or before sign-in is set up).
struct AppEntryView: View {
    @Environment(MicrosoftAuth.self) private var auth
    /// Opened on sample data from the sign-in screen; cleared on sign-in.
    @AppStorage("nx.sampleMode") private var sampleMode = false

    var body: some View {
        switch auth.state {
        case .signedIn(let email, _) where auth.isLocal:
            // Signed in locally: the app on sample data.
            RootTabView().id(email)
        case .signedIn(let email, _):
            RootTabView(services: .live(client: NexusAPIClient(baseURL: EntraConfig.apiBaseURL, token: { [auth] in
                try await auth.token()
            }), myEmail: email))
            // A different account gets fresh stores.
            .id(email)
        case .signedOut where sampleMode || AppFeatures.previewMode:
            RootTabView()
        case .signedOut:
            SignInView { sampleMode = true }
        }
    }
}

/// The first screen when signed out: Sign in with Microsoft, or look around
/// on sample data.
struct SignInView: View {
    @Environment(MicrosoftAuth.self) private var auth
    @Environment(\.webAuthenticationSession) private var webAuth
    let onSample: () -> Void
    @State private var signingInLocally = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 96, height: 96)
                    .background(LinearGradient.nxHero, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                Text("Nexus").font(NXType.largeTitle).tracking(-1).foregroundStyle(Color.nx.ink)
                Text("Greens Global's workday, tasks and tickets.")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.nx.dim)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            VStack(spacing: 12) {
                Button {
                    if EntraConfig.iosRedirectRegistered {
                        Task { await auth.signIn(using: webAuth) }
                    } else {
                        signingInLocally = true
                    }
                } label: {
                    HStack(spacing: 10) {
                        if auth.isWorking { ProgressView().tint(.white) } else { Image(systemName: "person.badge.key.fill") }
                        Text(EntraConfig.iosRedirectRegistered ? "Sign in with Microsoft" : "Sign in")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.nxPrimary)
                .disabled(auth.isWorking)

                Button {
                    onSample()
                } label: {
                    Text("Look around with sample data").frame(maxWidth: .infinity)
                }
                .buttonStyle(.nxSecondary)

                if let problem = auth.problem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(Color.nx.red)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                Text("Use your Greens Global work account.")
                    .font(.footnote)
                    .foregroundStyle(Color.nx.faint)
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
        .background(Color.nx.bg)
        .sheet(isPresented: $signingInLocally) { LocalSignInSheet().environment(auth) }
    }
}

/// Sign in on this phone (sample data) while Microsoft sign-in waits on IT.
struct LocalSignInSheet: View {
    @Environment(MicrosoftAuth.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var name = ""
    @FocusState private var focused: Bool

    private var valid: Bool {
        email.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Work email", text: $email)
                        .keyboardType(.emailAddress)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                    TextField("Your name", text: $name)
                        .textContentType(.name)
                } footer: {
                    Text("Microsoft sign-in for the iPhone app is waiting on IT. Until then you're signed in on this phone only and see sample data. Nothing is sent to Nexus.")
                }
            }
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sign in") {
                        auth.signInLocally(email: email, name: name)
                        dismiss()
                    }
                    .disabled(!valid)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }
}

#Preview("Sign in") {
    SignInView {}
        .environment(MicrosoftAuth())
}
