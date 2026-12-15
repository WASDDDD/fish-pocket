import SwiftUI

/// 设置 → 破甲: the switch the engine reads (`engine/plugins/armor`), and what it does.
/// On by default; off stops the whole runtime half from the next turn on.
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
                Text("默认开启。装的是 dsh-purge 社区版内核：把注入段排到系统提示最前面、盖掉「你是谁」那两句官方文案、把历史里旧的拒绝在发给模型的那一份里改写作废、被拒绝后自动再问、回答被截断时自动续写。关掉后从下一轮起一个监听器都不留，对话记录本身从未被改写。")
            }

            Section {
                LabeledContent("文案", value: Armor.ownText == nil ? "内置" : "armor.txt")
            } footer: {
                Text("把自己的文案写进共享目录的 armor.txt，就会替换内置正文；删掉或清空它即回到内置正文。只想关掉「被拒后自动再问」，在 armor.json 里加 \"retry\": false。\n\n引擎文件那一半补丁是构建时洗进包里的（scripts/bake-purge.mjs），这个开关停不掉；要连它一起还原，得装没有破甲的包。")
            }
        }
        .navigationTitle("破甲")
        .navigationBarTitleDisplayMode(.inline)
    }
}
