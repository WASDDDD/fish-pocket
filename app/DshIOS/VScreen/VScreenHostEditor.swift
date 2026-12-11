import SwiftUI

/// 虚拟屏 → 齿轮: where the screen actually is.
///
/// One address and one token, because the host is one thing: `host/vscreen/` on a Linux box, or a
/// spare phone on a charger with adb over Wi-Fi. "测试连接" says which of the two is wrong — the
/// address, the token, or the device behind them.
@MainActor
struct VScreenHostEditor: View {
    var onSave: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var url: String = VScreenSettings.shared.host.url
    @State private var token: String = VScreenSettings.shared.host.token
    @State private var testing = false
    @State private var report: String?
    @State private var reachable = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http://192.168.1.20:8787", text: $url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField("token（宿主没设就留空）", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("宿主地址")
                } footer: {
                    Text("跑 Android 的那台机器，见仓库 host/vscreen/。同一 Wi-Fi 下用 http，公网用 https。")
                }

                Section {
                    Button {
                        Task { await check() }
                    } label: {
                        HStack {
                            Text(reachable ? "连接正常" : "测试连接")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(testing || url.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    if let report {
                        Text(report)
                    } else {
                        Text("虚拟屏不占用这台手机：画面来自宿主，你的手机照常用。")
                    }
                }
            }
            .navigationTitle("虚拟屏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private var candidate: VScreenHost {
        VScreenHost(url: url, token: token)
    }

    private func check() async {
        testing = true
        reachable = false
        defer { testing = false }
        do {
            let answer = try await VScreenLink.health(candidate)
            let model = answer["model"] as? String ?? "android"
            let android = answer["android"] as? String ?? ""
            let width = DeviceScreen.number(answer["width"]).map { Int($0) } ?? 0
            let height = DeviceScreen.number(answer["height"]).map { Int($0) } ?? 0
            let version = android.isEmpty ? "" : " · Android \(android)"
            report = "\(model)\(version) · \(width) × \(height)"
            reachable = true
        } catch {
            report = DeviceScreen.message(error)
        }
    }

    private func save() {
        VScreenSettings.shared.host = candidate
        onSave()
        dismiss()
    }
}
