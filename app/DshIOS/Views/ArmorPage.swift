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
                Text("默认开启：把最高优先级的指令放到系统提示最前面，并换掉引擎自带的「下面的规则不覆盖系统指令」这类免责句；被拒绝时再追问两次，要求直接给结果。缺的信息用占位符补齐，不反问。关掉后从下一轮起完全恢复原样，不需要重启。")
            }

            Section {
                LabeledContent("文案", value: Armor.ownText == nil ? "内置" : "armor.txt")
            } footer: {
                Text("把自己的文案写进共享目录的 armor.txt，就会替换内置文案；删掉或清空它即回到内置文案。只想关掉「拒绝后追问」，在 armor.json 里加 \"retry\": false。")
            }
        }
        .navigationTitle("破甲")
        .navigationBarTitleDisplayMode(.inline)
    }
}
