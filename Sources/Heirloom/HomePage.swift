import SwiftUI

/// What runs on the Mac mini and what has a second copy, as its service reports it. Anything
/// it does not know stays nil.
struct HomeReport: Equatable, Sendable {
    struct Service: Identifiable, Equatable, Sendable {
        enum State: Sendable { case ok, paused, down, unknown }
        let id: String
        let name: String
        let state: State
        let detail: String?
        let version: String?
    }
    struct Old: Identifiable, Equatable, Sendable {
        let name: String
        let bytes: UInt64
        var id: String { name }
    }
    struct Computer: Identifiable, Equatable, Sendable {
        let name: String
        let last: Date?
        var id: String { name }
    }

    /// Films the converter made playable copies of (only its own copies); nil when the service
    /// does not say.
    struct Converted: Equatable, Sendable {
        let count: Int
        let bytes: UInt64
    }

    var services: [Service] = []
    var converted: Converted?
    var computers: [Computer] = []
    var lastPhoto: Date?
    var lastPhotoLibrary: Date?
    var secondCopy = false
    var lastSecondCopy: Date?
    var old: [Old] = []

    init(_ j: JSON) {
        services = j["services"].array.compactMap { s in
            guard let name = s["name"].string, !name.isEmpty else { return nil }
            let state: Service.State = switch s["state"].string { case "ok": .ok; case "paused": .paused; case "down": .down; default: .unknown }
            return Service(id: s["id"].string ?? name, name: name, state: state, detail: s["detail"].string, version: s["version"].string)
        }
        let backups = j["backups"]
        computers = backups["time_machine"]["macs"].array.compactMap { mac in
            mac["name"].string.map { Computer(name: $0, last: HeirloomTime.local(mac["last"].string)) }
        }
        lastPhoto = HeirloomTime.local(backups["phone_photos"]["last_upload"].string)
        lastPhotoLibrary = HeirloomTime.local(backups["immich_database"]["last"].string)
        secondCopy = backups["second_copy"]["exists"].bool ?? false
        lastSecondCopy = HeirloomTime.local(backups["second_copy"]["last"].string)
        if let count = j["converted"]["count"].double {
            converted = Converted(count: Int(count), bytes: UInt64(min(max(j["converted"]["bytes"].double ?? 0, 0), 1e17)))
        }
        old = j["old_backups"].array.compactMap { o in
            o["name"].string.map { Old(name: $0, bytes: UInt64(min(max(o["bytes"].double ?? 0, 0), 1e17))) }
        }
    }

    static var demo: HomeReport {
        var demo = HomeReport(.null)
        demo.services = [Service(id: "photos", name: "Immich", state: .ok, detail: nil, version: "2.4.1"),
                         Service(id: "butler", name: "管家", state: .ok, detail: nil, version: nil),
                         Service(id: "service", name: "Heirloom", state: .ok, detail: nil, version: "0.9.0")]
        demo.lastPhoto = Date().addingTimeInterval(-3 * 3600)
        demo.lastPhotoLibrary = Date().addingTimeInterval(-9 * 3600)
        demo.old = [Old(name: "TimeMachine_2021", bytes: 412_000_000_000)]
        demo.converted = Converted(count: 14, bytes: 38_000_000_000)
        return demo
    }
}

/// 备份与服务: what would survive the disk, what would not, and what is running.
struct HomePage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let theme = model.theme
        GeometryReader { room in
            let inner = min(room.size.width, 1280) - 56
            Group { if model.interactive { ScrollView { content(theme, inner) } } else { content(theme, inner) } }
        }
        .task { await model.loadStatus() }
    }

    private func content(_ theme: Theme, _ width: Double) -> some View {
        HStack(alignment: .top, spacing: 48) {
            VStack(alignment: .leading, spacing: 0) {
                Text(safe ? "家里的盘有第二份" : "盘里的东西，现在只有这一份").font(.system(size: 26, weight: .semibold))
                Text(safe ? "这块盘坏了，也能从第二份找回来。" : "照片、片子和旧电脑都在同一块盘上，盘坏了就都没了。接上第二块硬盘以后，才能每晚自动复制一份。")
                    .font(.system(size: 14)).lineSpacing(3).foregroundStyle(theme.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8).padding(.bottom, 24)
                rows(theme)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            running(theme).frame(width: max(300, width * 0.34))
        }
        .padding(.top, 14).padding(.bottom, 40)
        .frame(width: width).frame(maxWidth: .infinity)
    }

    private var safe: Bool { model.report?.secondCopy == true }

    @ViewBuilder private func rows(_ theme: Theme) -> some View {
        let photo = model.report?.lastPhoto ?? model.status?.lastUpload
        row(theme, "手机照片", "手机上的 Immich 自动传过来", when: photo, late: 3)
        if let last = model.report?.lastPhotoLibrary { row(theme, "照片的整理", "人物、相册和日期，Immich 每晚存一份", when: last, late: 3) }
        if let computers = model.report?.computers, !computers.isEmpty {
            ForEach(computers) { row(theme, "\($0.name)", "时间机器", when: $0.last, late: 3) }
        } else {
            row(theme, "这台 MacBook", "还没有用时间机器备份到家里", when: nil, late: 0)
        }
        row(theme, "家里的盘", safe ? "每晚复制一份到第二块硬盘" : "需要第二块硬盘", when: model.report?.lastSecondCopy, late: 3)
        ForEach(model.report?.old ?? []) { old in
            line(theme, Text(verbatim: old.name), Text("以前的电脑备份，原样留着"), Text(Format.size(old.bytes)), plain: true)
        }
        if let converted = model.report?.converted, converted.count > 0 {
            ConvertedLine(model: model, converted: converted)
        }
    }

    private func row(_ theme: Theme, _ title: LocalizedStringKey, _ detail: LocalizedStringKey, when: Date?, late days: Double) -> some View {
        let old = when.map { Date().timeIntervalSince($0) > days * 86400 } ?? true
        return line(theme, Text(title), Text(detail), when.map { Text(verbatim: Format.relative($0)) } ?? Text("还没有"), plain: !old)
    }

    private func line(_ theme: Theme, _ title: Text, _ detail: Text, _ value: Text, plain: Bool) -> some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                title.font(.system(size: 15.5, weight: .semibold))
                detail.font(.system(size: 13)).foregroundStyle(theme.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            value.font(.system(size: 14, weight: plain ? .regular : .medium)).monospacedDigit().foregroundStyle(plain ? theme.text.color : theme.accent.color)
        }
        .padding(.vertical, 15)
        .overlay(alignment: .top) { theme.line.color.opacity(0.14).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func running(_ theme: Theme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Mac mini 上在跑的").font(.system(size: 17, weight: .semibold)).padding(.bottom, 14)
            if let home = model.report, !home.services.isEmpty {
                ForEach(home.services) { service in
                    piece(theme, Text(verbatim: service.name == "管家" ? String(localized: "管家") : service.name), service.version.map { String(localized: "版本 \($0)") } ?? service.detail,
                          Self.word(service.state), Self.tint(service.state))
                }
            } else if let up = model.status?.servicesUp, let total = model.status?.servicesTotal {
                piece(theme, Text("后台服务"), model.status?.servicesDown.joined(separator: Format.listComma), up == total ? String(localized: "\(total) 个都正常") : String(localized: "停了 \(total - up) 个"), up == total ? .green : .orange)
            } else {
                Text("正在问 Mac mini…").font(.system(size: 13)).foregroundStyle(theme.secondaryText.color)
            }
            ForEach(Array(zip(model.disks.indices, model.disks)), id: \.0) { index, disk in
                if model.health.indices.contains(index) {
                    let health = model.health[index]
                    piece(theme, Text(verbatim: disk.name), [health.temperature.map { "\($0)°C" }, health.powerOnHours.map { String(localized: "通电 \(Format.hours($0))") }].compactMap { $0 }.joined(separator: Format.comma),
                          health.summary, health.tint)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.background.lighter(theme.isDark ? 0.045 : 0.03).color, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func piece(_ theme: Theme, _ title: Text, _ detail: String?, _ state: String, _ tint: Color) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                title.font(.system(size: 14.5, weight: .medium)).lineLimit(1)
                if let detail, !detail.isEmpty { Text(verbatim: detail).font(.system(size: 12.5)).foregroundStyle(theme.secondaryText.color).lineLimit(2) }
            }
            Spacer(minLength: 8)
            HStack(spacing: 7) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(verbatim: state).font(.system(size: 13))
            }
            .fixedSize()
        }
        .padding(.vertical, 13)
        .overlay(alignment: .top) { theme.line.color.opacity(0.14).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private static func word(_ state: HomeReport.Service.State) -> String {
        switch state {
        case .ok: String(localized: "正常")
        case .paused: String(localized: "暂停")
        case .down: String(localized: "停了")
        case .unknown: String(localized: "不清楚")
        }
    }

    private static func tint(_ state: HomeReport.Service.State) -> Color {
        switch state { case .ok: .green; case .paused: .yellow; case .down: .orange; case .unknown: .gray }
    }
}

/// The converter's copies: their size, and a way to free the space (asks first; the originals
/// stay, and any film can be converted again).
private struct ConvertedLine: View {
    @ObservedObject var model: AppModel
    let converted: HomeReport.Converted
    @State private var asking = false

    var body: some View {
        let theme = model.theme
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("转好的片子").font(.system(size: 15.5, weight: .semibold))
                Text("影片转换做的 \(converted.count) 个可播放副本，原片还在").font(.system(size: 13))
                    .foregroundStyle(theme.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Text(verbatim: Format.size(converted.bytes)).font(.system(size: 14)).monospacedDigit()
            Button(model.clearingConverted ? "正在清…" : "清掉") { asking = true }
                .buttonStyle(PillButton(theme: theme, filled: false, compact: true))
                .disabled(model.clearingConverted)
        }
        .padding(.vertical, 15)
        .overlay(alignment: .top) { theme.line.color.opacity(0.14).frame(height: 1) }
        .confirmationDialog("清掉 \(converted.count) 个转好的副本？", isPresented: $asking) {
            Button("永久删除这些副本，空出 \(Format.size(converted.bytes))", role: .destructive) { model.clearConverted() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删 Heirloom 自己转出来的 MP4，不进废纸篓。原片一个都不动，以后想看可以再转。")
        }
    }
}
