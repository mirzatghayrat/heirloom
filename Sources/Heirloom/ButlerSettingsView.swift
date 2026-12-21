import SwiftUI

/// How the butler works: whose AI it may ask, what it may do alone, what it has learned, and Arslan.
struct ButlerSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var desk: ButlerDesk
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var limited = false
    @State private var amount = ""
    @State private var loaded = false
    /// Whose button the message below belongs to.
    @State private var askedArslan = false
    /// The key that was last tried; closing the card tries a new one first, so it is not lost.
    @State private var tried = ""
    /// Typing another key in place of the one that is stored.
    @State private var changing = false
    @FocusState private var typing: Bool

    var body: some View {
        let theme = model.theme
        let now = desk.butler?.settings ?? ButlerSettings(.null)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("管家设置").font(.system(size: 20, weight: .semibold))
                Spacer()
                Button("完成") { finish(now) }.buttonStyle(AccentButton(theme: theme)).disabled(desk.busy)
                    .background {
                        Button("") { saveLimit(now); dismiss() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
                    }
            }
            Text("不开 AI 也能用：照片、电影、文档这些一眼能认的，按规则就放好了。AI 只用来看规则认不出的。")
                .font(.system(size: 12.5)).foregroundStyle(theme.secondaryText.color).padding(.top, 6)

            section("AI")
            row("API key", "用 TypeSafe 的 Jev：专门做这种选择题，也最便宜。key 加密后存到 Mac mini 上，不会显示第二次。") {
                if now.providers.count > 1 { providers(now) }
            }
            if now.provider.needsKey { keyField(now) }
            row("用 AI 看拿不准的", "也用来听懂你跟它说的话。只发文件名、文件夹名、个数和大小，不发内容。") {
                toggle(now.ai) { desk.set("ai", to: $0) }
            }
            if now.ai {
                if now.readsText {
                    row("让 AI 看文档里的字", "看得更准，中文和英文都行。只发开头一小段；照片、“证件”文件夹、带证件号或卡号的永远不发。") {
                        toggle(now.sendText) { desk.set("send_text", to: $0) }
                    }
                }
                row("限制每月花费", "你的 API 账号本来就有额度。想再加一道就打开，到了就停用 AI，规则照常。") {
                    toggle(limited) { on in
                        limited = on
                        if !on { desk.set("limit", to: NSNull()) } else { saveLimit(now) }
                    }
                }
                if limited { limitField(now) }
            }

            section("它可以自己做什么")
            row("新拷进来的，直接放好", "关掉以后，每次都先列出来等你点头。") { toggle(now.auto) { desk.set("auto", to: $0) } }
            row("删东西", "永远先问你，而且只放进废纸篓。这一条不能改。") {
                Text("总是先问").font(.system(size: 12.5)).foregroundStyle(theme.secondaryText.color)
            }

            section("它记住的习惯")
            Text("你每回答一次，它就记一条。不对的让它忘掉。").font(.system(size: 12))
                .foregroundStyle(theme.secondaryText.color).padding(.bottom, 10)
            habits(desk.butler?.habits ?? [])

            if now.answersArslan {
                section("Arslan")
                row("让 Arslan 指挥管家", "在电脑或手机上跟 Arslan 说“找一下去年的发票”“把这个文件夹收好”。用的是同一套习惯、同一份记录。") {
                    toggle(now.arslan) { desk.set("arslan", to: $0) }
                }
                if now.arslan {
                    HStack(spacing: 16) {
                        Text("没填钥匙也能用：拿不准的先攒着，你跟 Arslan 说“帮管家处理一下”，它用自己的 AI 来答。")
                            .font(.system(size: 12)).foregroundStyle(theme.secondaryText.color)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("复制连接") { askedArslan = true; desk.copyArslanLink() }
                            .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                    }
                    .padding(.bottom, 10)
                }
            }
            if askedArslan, let message = desk.keyMessage {
                Text(verbatim: message).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
        }
        .foregroundStyle(theme.text.color)
        .padding(26).frame(width: 680, alignment: .leading)
        .background(theme.background.color)
        .onAppear { load(now) }
    }

    private func load(_ now: ButlerSettings) {
        guard !loaded else { return }
        loaded = true
        if model.interactive { desk.keyMessage = nil }
        limited = now.limit != nil
        amount = now.limit.map(Self.plain) ?? ""
    }

    private func finish(_ now: ButlerSettings) {
        saveLimit(now)
        guard now.provider.needsKey, !typed.isEmpty, typed != tried else { dismiss(); return }
        save(now) { dismiss() }
    }

    private var typed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save(_ now: ButlerSettings, then: @escaping () -> Void = {}) {
        askedArslan = false
        tried = typed
        desk.saveKey(key, for: now.provider) { key = ""; changing = false; then() }
    }

    static func plain(_ value: Double) -> String { value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value) }

    private func saveLimit(_ now: ButlerSettings) {
        guard limited, let value = ButlerSettings.amount(amount), value != now.limit else { return }
        desk.set("limit", to: value)
    }

    private func section(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.system(size: 14.5, weight: .semibold)).padding(.top, 18).padding(.bottom, 8)
    }

    private func row<Control: View>(_ title: LocalizedStringKey, _ detail: LocalizedStringKey,
                                    @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13.5))
                Text(detail).font(.system(size: 12)).foregroundStyle(model.theme.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            control()
        }
        .padding(.vertical, 10).modifier(TopLine(theme: model.theme))
    }

    private func toggle(_ on: Bool, _ change: @escaping (Bool) -> Void) -> some View {
        Toggle("", isOn: Binding(get: { on }, set: change)).labelsHidden().toggleStyle(.switch).tint(model.theme.accent.color)
    }

    /// The list scrolls on its own once it gets long, so the rest stays in view.
    @ViewBuilder private func habits(_ all: [Butler.Habit]) -> some View {
        if all.isEmpty {
            Text("还没有。").font(.system(size: 13)).padding(.vertical, 10).modifier(TopLine(theme: model.theme))
        } else if all.count > 4 {
            ScrollView { habitRows(all) }.frame(height: 168)
        } else {
            habitRows(all)
        }
    }

    private func habitRows(_ all: [Butler.Habit]) -> some View {
        VStack(spacing: 0) {
            ForEach(all) { habit in
                HStack(spacing: 14) {
                    Text(verbatim: habit.text).font(.system(size: 13.5)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { withAnimation(.snappy(duration: 0.28)) { desk.forget(habit) } } label: {
                        Text("忘掉").font(.system(size: 12.5)).foregroundStyle(model.theme.secondaryText.color)
                            .padding(.leading, 12).padding(.vertical, 6).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).pointerStyle(.link)
                    .accessibilityLabel(Text("忘掉：\(habit.text)"))
                }
                .padding(.vertical, 5).modifier(TopLine(theme: model.theme)).transition(.opacity)
            }
        }
    }

    private func providers(_ settings: ButlerSettings) -> some View {
        let theme = model.theme
        return HStack(spacing: 2) {
            ForEach(settings.providers) { provider in
                let on = provider == settings.provider
                Button { desk.set("provider", to: provider.rawValue) } label: {
                    Text(verbatim: provider.title).font(.system(size: 12.5, weight: on ? .semibold : .regular))
                        .lineLimit(1).fixedSize().padding(.horizontal, 12).padding(.vertical, 6)
                        .foregroundStyle(on ? theme.ink(on: theme.accent).color : theme.text.color)
                        .background(on ? theme.accent.color : .clear, in: Capsule()).contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3).background(theme.line.color.opacity(0.08), in: Capsule())
    }

    private func keyField(_ now: ButlerSettings) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if now.keySet, !changing { storedKey } else { newKey(now) }
            if !askedArslan, let message = desk.keyMessage {
                Text(verbatim: message).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
            } else if let error = now.keyError {
                Text(verbatim: ButlerSettings.trouble(error)).font(.system(size: 12)).foregroundStyle(.orange)
            } else if now.limitReached {
                Text("今天或这个月的额度用完了，先只按规则放。").font(.system(size: 12)).foregroundStyle(.orange)
            } else if now.ai, !now.keySet, typed.isEmpty, !desk.busy {
                Text("还没有 key，AI 现在用不上。").font(.system(size: 12)).foregroundStyle(.orange)
            }
        }
        .padding(.bottom, 12)
    }

    /// A key that is there looks like one; its letters never come back from the Mac mini.
    private var storedKey: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: String(repeating: "●", count: 24)).font(.system(size: 8)).tracking(2.5).lineLimit(1).foregroundStyle(model.theme.text.color.opacity(0.8))
                Spacer(minLength: 0)
                Label("已存好", systemImage: "checkmark.circle.fill").font(.system(size: 12.5)).foregroundStyle(.green).fixedSize()
            }
            .frame(minHeight: 16).modifier(FieldLook(theme: model.theme))
            .accessibilityElement(children: .ignore).accessibilityLabel(Text("API key 已存好"))
            Button("换一把") { desk.keyMessage = nil; changing = true; typing = true }
                .buttonStyle(PillButton(theme: model.theme, filled: false))
        }
    }

    private func newKey(_ now: ButlerSettings) -> some View {
        HStack(spacing: 8) {
            SecureField("", text: $key, prompt: Text(now.keySet ? "粘贴新的 key，存好后才会换掉旧的" : "把 API key 粘贴到这里"))
                .focused($typing).onSubmit { if !typed.isEmpty, !desk.busy { save(now) } }
                .frame(minHeight: 16).modifier(FieldLook(theme: model.theme))
            if now.keySet, !desk.busy {
                Button("不换了") { key = ""; desk.keyMessage = nil; changing = false }
                    .buttonStyle(PillButton(theme: model.theme, filled: false))
            }
            Button(desk.busy ? "正在试…" : "存好并试一下") { save(now) }
                .buttonStyle(AccentButton(theme: model.theme)).disabled(desk.busy || typed.isEmpty)
        }
    }

    private func limitField(_ now: ButlerSettings) -> some View {
        HStack(spacing: 8) {
            Text("每月最多 $").font(.system(size: 13))
            TextField("", text: $amount, prompt: Text(verbatim: "5")).modifier(FieldLook(theme: model.theme))
                .frame(width: 90).onSubmit { saveLimit(now) }
            Text(verbatim: ButlerSettings.amount(amount) == nil ? String(localized: "填好金额才算数，现在还没有限制。")
                 : String(localized: "这个月已经花了 $\(String(format: "%.2f", now.spent))"))
                .font(.system(size: 12)).foregroundStyle(model.theme.secondaryText.color)
        }
        .padding(.bottom, 12)
    }
}

private struct TopLine: ViewModifier {
    let theme: Theme
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { theme.line.color.opacity(0.14).frame(height: 1) }
    }
}
