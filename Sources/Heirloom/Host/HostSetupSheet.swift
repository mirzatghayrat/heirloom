import AppKit
import SwiftUI

/// The host checklist as a sheet: the live list, and in its place the disk chooser when the
/// owner picks the volumes.
struct HostSetupSheet: View {
    let theme: Theme
    /// The made-up host of the demo: nothing about this Mac is checked or shown.
    var demo = false
    @StateObject private var host = HostController()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if demo {
            ScrollView {
                HostSetupView(theme: theme, list: HostDemo.checklist("half"), notes: HostDemo.notes, act: { _, _ in }, close: { dismiss() })
            }
            .frame(width: 640)
            .frame(minHeight: 420, idealHeight: 860, maxHeight: 900)
            .background(theme.background.color)
        } else {
            live
        }
    }

    private var live: some View {
        ScrollView {
            ZStack {
                if host.choosingDisk {
                    HostDiskChooser(theme: theme, current: host.config?.volumes ?? [:],
                                    choose: host.choose(volumes:), cancel: { host.choosingDisk = false })
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    HostSetupView(theme: theme, list: host.list, notes: host.notes, act: host.act, close: { dismiss() })
                        .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.3), value: host.choosingDisk)
        }
        .frame(width: 640)
        .frame(minHeight: 420, idealHeight: 860, maxHeight: 900)
        .background(theme.background.color)
        .overlay(alignment: .bottom) {
            if let flash = host.flash {
                Text(flash).font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(theme.background.lighter(theme.isDark ? 0.1 : -0.05).color, in: Capsule())
                    .overlay(Capsule().strokeBorder(theme.line.color.opacity(0.2)))
                    .padding(.bottom, 22)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.3), value: host.flash)
        .alert("照片库的管理账号", isPresented: Binding(get: { host.newAdmin != nil }, set: { if !$0 { host.newAdmin = nil } })) {
            Button("复制密码") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(host.newAdmin?.password ?? "", forType: .string)
            }
            Button("好", role: .cancel) {}
        } message: {
            Text(String(localized: "账号 \(host.newAdmin?.email ?? "")\n密码 \(host.newAdmin?.password ?? "")\n\n在浏览器里登录照片库要用它。它也存进了这台 Mac 的钥匙串（钥匙串访问里搜 heirloom）。"))
        }
        .onAppear { host.start() }
        .onDisappear { host.stop() }
    }
}

/// Which volume is which: guessed from the names, changed with one menu each.
struct HostDiskChooser: View {
    let theme: Theme
    let current: [String: String]
    let choose: ([String: String]) -> Void
    let cancel: () -> Void
    /// Volumes to show instead of this Mac's own (the snapshot page).
    var demo: [HostDisk.Candidate]? = nil

    @State private var found: [HostDisk.Candidate] = []
    @State private var picked: [String: String] = [:]

    private static let roles: [(String, String, String)] = [
        ("photos", String(localized: "照片"), String(localized: "照片库和相机里导出的照片、视频")),
        ("family", String(localized: "家庭文件"), String(localized: "文档、影片和新拷进来的东西")),
        ("arslan", "Arslan", String(localized: "Arslan 的数据")),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "externaldrive.fill").font(.system(size: 22, weight: .medium))
                    .foregroundStyle(theme.background.color)
                    .frame(width: 46, height: 46)
                    .background(theme.accent.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("大硬盘上的三个卷").font(.system(size: 21, weight: .semibold))
                    Text("Heirloom 按名字猜好了，不对就换。它只读写这三个卷，不碰这台 Mac 上的别的盘。")
                        .font(.system(size: 12)).foregroundStyle(theme.secondaryText.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(Self.roles.enumerated()), id: \.offset) { index, role in
                    if index > 0 { Divider().overlay(theme.text.color.opacity(0.05)).padding(.leading, 14) }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(role.1).font(.system(size: 13, weight: .medium))
                            Text(role.2).font(.system(size: 11.5)).foregroundStyle(theme.secondaryText.color)
                        }
                        Spacer(minLength: 12)
                        Menu {
                            ForEach(found, id: \.path) { c in
                                Button("\(c.name)  ·  \(Format.size(UInt64(max(0, c.capacity))))") { picked[role.0] = c.path }
                            }
                        } label: {
                            Text(name(picked[role.0]) ?? String(localized: "选一个卷")).font(.system(size: 12.5))
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                        .foregroundStyle(picked[role.0] == nil ? theme.secondaryText.color : theme.text.color)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                }
            }
            .background(theme.text.color.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if found.isEmpty {
                Text("没找到接在这台 Mac 上的外置盘。把大硬盘接上，等它出现在访达里。")
                    .font(.system(size: 12)).foregroundStyle(Color.orange.opacity(0.9))
            } else if Set(picked.values).count < picked.count {
                Text("三个角色要用三个不同的卷。").font(.system(size: 12)).foregroundStyle(Color.orange.opacity(0.9))
            }
            HStack {
                Spacer()
                Button("取消", action: cancel).buttonStyle(PillButton(theme: theme, filled: false))
                    .keyboardShortcut(.cancelAction)
                Button("用这三个") { choose(picked) }.buttonStyle(PillButton(theme: theme, filled: true))
                    .disabled(!complete).keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .foregroundStyle(theme.text.color)
        .onAppear {
            found = demo ?? HostDisk.candidates()
            picked = current.isEmpty ? HostDisk.guess(found) : current
        }
    }

    private var complete: Bool {
        HostDisk.roles.allSatisfy { picked[$0] != nil } && Set(picked.values).count == picked.count
    }

    private func name(_ path: String?) -> String? {
        guard let path else { return nil }
        return found.first { $0.path == path }?.name ?? (path as NSString).lastPathComponent
    }
}
