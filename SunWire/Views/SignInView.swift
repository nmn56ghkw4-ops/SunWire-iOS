import SwiftUI

struct SignInView: View {
    @EnvironmentObject var appState: AppState

    @State private var navidromeURL = ServerCredentials.defaultNavidromeURL
    @State private var lemonWireURL = ServerCredentials.defaultLemonWireURL
    @State private var username = ""
    @State private var password = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?
    @State private var isTesting = false
    @State private var navidromeTestOK: Bool? = nil
    @State private var navidromeTestDetail: String? = nil
    @State private var lemonWireTestOK: Bool? = nil
    @State private var lemonWireTestDetail: String? = nil

    var body: some View {
        let p = appState.palette
        ZStack {
            p.background.ignoresSafeArea()
            VStack(spacing: 0) {
                RetroStripeBar(palette: p)

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 12) {
                            Image("LemonWireLogo")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 50, height: 50)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .shadow(color: .black.opacity(0.3), radius: 6, y: 3)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("LemonWire")
                                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                                    .foregroundStyle(p.ink)
                                Text("Navidrome + LemonWire Mobile")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(p.inkMuted)
                            }
                        }
                        .padding(.top, 28)

                        VStack(spacing: 14) {
                            retroField("Navidrome Server URL", text: $navidromeURL, keyboard: .URL, palette: p)
                            retroField("LemonWire Request URL", text: $lemonWireURL, keyboard: .URL, palette: p)
                            retroField("Username", text: $username, keyboard: .default, palette: p)
                            retroSecureField("Password", text: $password, palette: p)
                        }
                        .padding(16)
                        .background(p.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(p.line, lineWidth: 1)
                        )

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(p.coral)
                                .padding(.horizontal, 4)
                        }

                        Button {
                            connect()
                        } label: {
                            HStack {
                                if isConnecting {
                                    ProgressView()
                                        .tint(Color(hex: 0x1B1512))
                                } else {
                                    Text("Connect to Library")
                                        .font(.headline.weight(.bold))
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(p.marigold, in: Capsule())
                            .foregroundStyle(Color(hex: 0x1B1512))
                        }
                        .disabled(isConnecting || username.isEmpty || password.isEmpty)
                        .opacity((username.isEmpty || password.isEmpty) ? 0.55 : 1)

                        Button {
                            testConnection()
                        } label: {
                            HStack {
                                if isTesting {
                                    ProgressView()
                                        .tint(p.ink)
                                } else {
                                    Text("Test Connection")
                                        .font(.subheadline.weight(.bold))
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(p.card, in: Capsule())
                            .foregroundStyle(p.ink)
                            .overlay(Capsule().strokeBorder(p.line, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(isTesting || isConnecting)
                        .opacity((isTesting || isConnecting) ? 0.55 : 1)

                        if navidromeTestDetail != nil || lemonWireTestDetail != nil {
                            VStack(spacing: 8) {
                                connectionStatusRow(
                                    title: "Navidrome (:4533)",
                                    ok: navidromeTestOK,
                                    detail: navidromeTestDetail,
                                    palette: p
                                )
                                connectionStatusRow(
                                    title: "LemonWire (:4534)",
                                    ok: lemonWireTestOK,
                                    detail: lemonWireTestDetail,
                                    palette: p
                                )
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(p.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(p.line, lineWidth: 1)
                            )
                        }

                        Text("Connects over Tailscale to your Navidrome server (port 4533) and LemonWire phone request service (port 4534).")
                            .font(.caption)
                            .foregroundStyle(p.inkMuted)
                            .padding(.horizontal, 4)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 40)
                }
            }
        }
    }

    private func retroField(_ title: String, text: Binding<String>, keyboard: UIKeyboardType, palette: RetroPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.inkMuted)
            TextField("", text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(palette.backgroundDeep, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(palette.ink)
        }
    }

    private func retroSecureField(_ title: String, text: Binding<String>, palette: RetroPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.inkMuted)
            SecureField("", text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(palette.backgroundDeep, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(palette.ink)
        }
    }

    private func connectionStatusRow(
        title: String,
        ok: Bool?,
        detail: String?,
        palette p: RetroPalette
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: ok == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(ok == true ? p.green : p.coral)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(p.ink)
                if let detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(p.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 0)
        }
    }

    @MainActor
    private func testConnection() {
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let creds = ServerCredentials(
            navidromeURL: navidromeURL.trimmingCharacters(in: .whitespacesAndNewlines),
            lemonWireURL: lemonWireURL.trimmingCharacters(in: .whitespacesAndNewlines),
            username: trimmedUsername,
            password: password
        )
        let lemonWireBaseURL = creds.lemonWireURL
        let passwordValue = password

        isTesting = true
        navidromeTestOK = nil
        navidromeTestDetail = nil
        lemonWireTestOK = nil
        lemonWireTestDetail = nil

        Task {
            async let navidromeResult = testNavidrome(
                credentials: creds,
                username: trimmedUsername,
                password: passwordValue
            )
            async let lemonWireResult = testLemonWire(baseURL: lemonWireBaseURL)
            let navidrome = await navidromeResult
            let lemonWire = await lemonWireResult
            navidromeTestOK = navidrome.ok
            navidromeTestDetail = navidrome.detail
            lemonWireTestOK = lemonWire.ok
            lemonWireTestDetail = lemonWire.detail
            isTesting = false
        }
    }

    @MainActor
    private func testNavidrome(
        credentials: ServerCredentials,
        username: String,
        password: String
    ) async -> (ok: Bool, detail: String) {
        guard !username.isEmpty, !password.isEmpty else {
            return (false, "Enter username & password")
        }
        do {
            try await appState.client.ping(credentials: credentials)
            return (true, "Connected")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    @MainActor
    private func testLemonWire(baseURL: String) async -> (ok: Bool, detail: String) {
        do {
            try await appState.lemonWire.pingRequestService(lemonWireBaseURL: baseURL)
            return (true, "Reachable")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private func connect() {
        errorMessage = nil
        isConnecting = true
        let creds = ServerCredentials(
            navidromeURL: navidromeURL.trimmingCharacters(in: .whitespacesAndNewlines),
            lemonWireURL: lemonWireURL.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password
        )
        Task {
            do {
                try await appState.signIn(with: creds)
            } catch {
                errorMessage = error.localizedDescription
            }
            isConnecting = false
        }
    }
}
