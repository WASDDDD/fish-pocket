import SwiftUI

/// 设置 → 破甲: the switch the engine reads (`engine/plugins/armor`), what it does, and the card
/// the plugin writes when it installs the kernel — so "is it actually on" has an answer here
/// instead of being inferred from a model's reply.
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

            Section {
                status
            } header: {
                Text("状态")
            } footer: {
                Text("这张卡是引擎装完内核之后写的，与你问了什么、模型怎么答无关。装没装上，看这里。")
            }
        }
        .navigationTitle("破甲")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var status: some View {
        if let card = Armor.status {
            if card.installed == true {
                LabeledContent("内核", value: kernel(card))
                LabeledContent("正文", value: wording(card))
                if let bake = card.bake {
                    LabeledContent("引擎补丁", value: patches(bake))
                }
                LabeledContent("被拒后再问", value: card.retry == false ? "关" : "开")
                LabeledContent("写入于", value: card.at ?? "—")
            } else if card.on == false {
                Text("破甲关着：内核没有装载。")
                    .foregroundStyle(.secondary)
            } else {
                Text("内核没有装载\(card.error.map { "：\($0)" } ?? "。")")
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("还没有状态文件：引擎启动过一次之后，这里会写出内核装没装上。")
                .foregroundStyle(.secondary)
        }
    }

    private func kernel(_ card: ArmorStatus) -> String {
        let name = card.kernel ?? "dsh-purge"
        return card.version.map { "\(name) \($0)" } ?? name
    }

    private func wording(_ card: ArmorStatus) -> String {
        let source = card.ownText == true ? "armor.txt" : "内置"
        return "\(source) · \(card.chars ?? 0) 字"
    }

    private func patches(_ bake: ArmorStatus.Bake) -> String {
        let hits = bake.hits ?? 0
        if let minimum = bake.minimum { return "\(hits) 条（下限 \(minimum)）" }
        return "\(hits) 条"
    }
}
