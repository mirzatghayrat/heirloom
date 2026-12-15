import SwiftUI

/// How a disk is doing, from the Mac mini's `/api/v1/disks/health` (SMART, read every 15 minutes).
struct DiskHealth: Equatable, Sendable {
    enum Level: Equatable, Sendable { case good, watch, bad, unknown }

    let model: String?
    let passed: Bool?
    let temperature: Int?
    let powerOnHours: Int?
    let reallocated: Int?
    let pending: Int?
    let uncorrectable: Int?
    let linkErrors: Int?
    let wear: Int?
    let mediaErrors: Int?
    let note: String?

    init(_ j: JSON) {
        model = j["model"].string
        passed = j["smart_passed"].bool
        temperature = j["temperature_c"].int
        powerOnHours = j["power_on_hours"].int
        reallocated = j["reallocated_sectors"].int
        pending = j["pending_sectors"].int
        uncorrectable = j["offline_uncorrectable"].int
        linkErrors = j["udma_crc_errors"].int
        wear = j["wear_percent"].int
        mediaErrors = j["media_errors"].int
        note = j["note"].string
    }

    /// Every disk in the reply, in the order of the tree's disk then its other disks.
    static func list(_ j: JSON) -> [DiskHealth] { j["disks"].array.map(DiskHealth.init) }

    /// Red when the disk itself reports trouble or runs hot; yellow when it is warm or the
    /// cable to it has dropped data; green otherwise. Thresholds from the Mac mini's notes.
    var level: Level {
        guard let passed else { return .unknown }
        let damaged = [reallocated, pending, uncorrectable, mediaErrors].contains { ($0 ?? 0) > 0 }
        if !passed || damaged || (temperature ?? 0) > 55 || (wear ?? 0) >= 90 { return .bad }
        if (temperature ?? 0) > 50 || (linkErrors ?? 0) > 0 || (wear ?? 0) >= 70 { return .watch }
        return .good
    }

    var summary: String {
        switch level {
        case .good: String(localized: "健康")
        case .watch: String(localized: "要留意")
        case .bad: String(localized: "有问题，尽快备份")
        case .unknown: note ?? String(localized: "读不到健康信息")
        }
    }

    var tint: Color {
        switch level {
        case .good: .green
        case .watch: .yellow
        case .bad: .red
        case .unknown: .gray
        }
    }
}

/// Always beside the disk's name: a coloured dot and the temperature, with the details on hover.
struct HealthBadge: View {
    let theme: Theme
    let health: DiskHealth
    @State private var open = false

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(health.tint).frame(width: 7, height: 7)
                .shadow(color: health.tint.opacity(0.6), radius: 3)
            if let t = health.temperature {
                Text("\(t)°C").font(.system(size: 11.5, weight: .medium)).monospacedDigit()
            } else {
                Text(health.summary).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            }
        }
        .foregroundStyle(theme.secondaryText.color)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(theme.line.color.opacity(open ? 0.14 : 0.07), in: Capsule())
        .contentShape(Capsule())
        .onHover { open = $0 }
        .popover(isPresented: $open, arrowEdge: .bottom) { details.padding(14).frame(width: 250, alignment: .leading) }
        .accessibilityLabel(Text("硬盘状态：\(health.summary)"))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Circle().fill(health.tint).frame(width: 8, height: 8)
                Text(health.summary).font(.system(size: 13, weight: .semibold))
            }
            .padding(.bottom, 2)
            row("温度", health.temperature.map { "\($0)°C" })
            row("通电时间", health.powerOnHours.map { Format.hours($0) })
            row("坏扇区", health.reallocated.map(String.init))
            row("待修扇区", health.pending.map(String.init))
            row("读不出的扇区", health.uncorrectable.map(String.init))
            row("线缆传输错误", health.linkErrors.map(String.init))
            row("寿命已用", health.wear.map { "\($0)%" })
            row("介质错误", health.mediaErrors.map(String.init))
            Text("Mac mini 每 15 分钟读一次硬盘自检（SMART）。")
                .font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 4)
        }
    }

    @ViewBuilder private func row(_ title: LocalizedStringKey, _ value: String?) -> some View {
        if let value {
            HStack {
                Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Text(value).font(.system(size: 12)).monospacedDigit()
            }
        }
    }
}
