import SwiftUI

/// Where the host's address and token are set.
///
/// Two ways in: paste a token, or paste the short-lived pairing code the host shows
/// (`POST /v2/pair/exchange` turns it into a token). The token is kept in the keychain, not in
/// `UserDefaults`, and never leaves the phone except in a signed request.
@MainActor
struct VScreenHostEditor: View {
    var onSave: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    @State private var url = ""
    @State private var token = ""
    @State private var code = ""
    @State private var testing = false
    @State private var report: String?
    @State private var reachable = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http://192.168.1.20:18765", text: $url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text("宿主地址")
                } footer: {
                    Text("那台跑着 Agent-VScreen 的安卓手机。同一局域网就写它的 IP；用内置 Tailscale 就写 100.x.x.x 的地址。")
                }

                Section {
                    SecureField("avs_…", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("令牌")
                } footer: {
                    Text("存在钥匙串里。宿主开着「本机 / Tailscale」时会用 Bearer，走公网时改成签名请求。")
                }

                Section {
                    TextField("avc_…", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await pair() }
                    } label: {
                        Label("用配对码换令牌", systemImage: "qrcode.viewfinder")
                    }
                    .disabled(code.isEmpty || url.isEmpty || testing)
                } header: {
                    Text("配对码")
                } footer: {
                    Text("宿主界面里点「配对」会显示一串 10 分钟内有效的配对码。它只能在本机或同一 Tailscale 网络里兑换。")
                }

                Section {
                    Button {
                        Task { await check() }
                    } label: {
                        HStack {
                            Label("测试连接", systemImage: "antenna.radiowaves.left.and.right")
                            Spacer()
                            if testing { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(url.isEmpty || testing)
                    if let report {
                        Label(report, systemImage: reachable ? "checkmark.circle" : "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(reachable ? Color.secondary : Color.red)
                    }
                }
            }
            .navigationTitle("虚拟屏宿主")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(VScreenHost(url: url, token: token).base == nil)
                }
            }
            .onAppear(perform: load)
            .interactiveDismissDisabled(testing)
        }
    }

    private func load() {
        let host = VScreenSettings.shared.host
        url = host.url
        token = host.token
    }

    private func save() {
        var host = VScreenHost(url: url, token: token)
        host.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard host.base != nil else {
            report = String(localized: "地址不对：要 http:// 或 https:// 开头，带端口。")
            reachable = false
            return
        }
        VScreenSettings.shared.host = host
        onSave()
        dismiss()
    }

    private func check() async {
        guard let host = VScreenHost(url: url, token: token).base else {
            report = String(localized: "地址不对：要 http:// 或 https:// 开头，带端口。")
            reachable = false
            return
        }
        testing = true
        defer { testing = false }
        do {
            let pong = try await VScreenLink.ping(VScreenHost(url: url, token: token))
            var pieces: [String] = []
            if let model = pong["model"] as? String { pieces.append(model) }
            if let android = pong["android"] as? String { pieces.append("Android \(android)") }
            if let width = (pong["width"] as? NSNumber)?.intValue,
               let height = (pong["height"] as? NSNumber)?.intValue, width > 0 {
                pieces.append("\(width) × \(height)")
            }
            report = pieces.isEmpty ? String(localized: "连通了：\(host.absoluteString)") : pieces.joined(separator: " · ")
            reachable = true
        } catch let error as VScreenError {
            report = error.message
            reachable = false
        } catch {
            report = error.localizedDescription
            reachable = false
        }
    }

    private func pair() async {
        testing = true
        defer { testing = false }
        do {
            let host = VScreenHost(url: url, token: token)
            let fresh = try await VScreenLink.exchange(host, code.trimmingCharacters(in: .whitespacesAndNewlines))
            token = fresh
            code = ""
            report = String(localized: "换到了令牌，已经填在上面。")
            reachable = true
        } catch let error as VScreenError {
            report = error.message
            reachable = false
        } catch {
            report = error.localizedDescription
            reachable = false
        }
    }
}
