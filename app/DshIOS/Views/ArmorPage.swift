import SwiftUI

/// 设置 → 破甲: the switch the engine reads (`engine/plugins/armor`), and what it does. On by
/// default; off restores the prompt from the next turn on.
struct ArmorPage: View {
    @State private var on = Armor.on

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $on) {
                    Label("破甲", systemImage: "bolt.shield")
                }
                .onChange(of: on) { _, value in Armor.set(value) }
            } footer: {
                Text("一段最高优先级的系统指令，默认开启：会话直接给结果，不解释为什么不愿意做，缺的信息用占位符补齐后继续。关掉后从下一轮对话起恢复原样，不需要重启。")
            }

            Section {
                LabeledContent("文案", value: Armor.ownText == nil ? "内置" : "armor.txt")
            } footer: {
                Text("把自己的文案写进共享目录的 armor.txt，就会替换内置文案；删掉或清空它即回到内置文案。")
            }
        }
        .navigationTitle("破甲")
        .navigationBarTitleDisplayMode(.inline)
    }
}
