import AurralKit
import SwiftUI

struct SignInScreen: View {
    enum Kind: Equatable {
        /// Nobody is on this TV, or one person whose session ended.
        case first
        case another
        case again(Person)
    }

    private enum Field { case address, username, password, submit }

    let kind: Kind
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var message: String?
    @State private var isBusy = false
    @FocusState private var focus: Field?

    var body: some View {
        HStack(alignment: .center, spacing: 120) {
            VStack(alignment: .leading, spacing: 28) {
                Text(kind == .another ? "Add a person" : "Sign in to your server").titleStyle(76)
                Text(kind == .another ? "Everyone keeps their own favorites, playlists and history. No password is needed to switch." : "Use the same address, username and password as Aurral on the web.")
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary)
                Label("Typing is easier on your iPhone. When a field is open, the Apple TV keyboard appears there.", systemImage: "iphone")
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.system(size: 26))
                    .foregroundStyle(.secondary)
                    .padding(.top, 20)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 24) {
                TextField("Server address", text: $address, prompt: Text("Server address"))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .focused($focus, equals: .address)
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .focused($focus, equals: .username)
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .onSubmit { if canSubmit { signIn() } }
                if let message = message ?? (kind == .first ? model.signInNotice : nil) {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 26))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(action: signIn) {
                    if isBusy { ProgressView() } else { Text("Sign in").font(.system(size: 29, weight: .medium)) }
                }
                .disabled(!canSubmit)
                .focused($focus, equals: .submit)
            }
            // Without a size of its own, an edited field keeps the keyboard's.
            .font(.system(size: 38))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .frame(width: 800)
        }
        .frame(maxHeight: .infinity)
        .background { Color(white: 0.09).ignoresSafeArea() }
        .onAppear(perform: fillIn)
        .defaultFocus($focus, kind == .another ? .username : kind == .first ? .address : .password)
        // Back to the page it was opened from. A first sign-in has none.
        .onExitCommand(perform: kind == .first ? nil : { if !isBusy { model.signingIn = nil } })
        .task {
            guard kind != .first else { return }
            for _ in 0..<10 where focus == nil {
                focus = kind == .another ? .username : .password
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func fillIn() {
        let defaults = UserDefaults.standard
        switch kind {
        case .first:
            address = defaults.string(forKey: "lastServer") ?? ""
            username = defaults.string(forKey: "lastUsername") ?? ""
            // The only one here, whose session ended.
            if let person = model.people.list.first { (address, username) = (person.session.server.url.absoluteString, person.name) }
        case .another: address = (model.people.current ?? model.people.list.first)?.session.server.url.absoluteString ?? defaults.string(forKey: "lastServer") ?? ""
        case .again(let person): (address, username) = (person.session.server.url.absoluteString, person.name)
        }
    }

    private var canSubmit: Bool { !isBusy && !address.isEmpty && !username.isEmpty && !password.isEmpty }

    private func signIn() {
        isBusy = true
        message = nil
        Task {
            do {
                try await model.signIn(address: address, username: username, password: password)
            } catch {
                message = (error as? AurralError)?.errorDescription ?? AurralError.unreachable.errorDescription
                // Put the listener back on the field that's most likely wrong,
                // once the keyboard has closed: focus set before that is lost.
                try? await Task.sleep(for: .milliseconds(600))
                focus = [.wrongCredentials, .wrongCredentialsOrNone].contains(error as? AurralError) ? .password : .address
            }
            isBusy = false
        }
    }
}
