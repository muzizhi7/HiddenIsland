import SwiftUI
import IslandCore

public struct CountdownView: View {
    @ObservedObject private var store: CountdownStore
    @State private var minutes = "25"
    @State private var seconds = "00"
    @State private var inputError: String?

    public init(store: CountdownStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                timerFace(now: context.date.timeIntervalSince1970)
            }
            controls
            if let message = inputError ?? store.error {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.system(size: 10))
                    .foregroundColor(.yellow)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: 360, minHeight: 220, idealHeight: 230, maxHeight: 250)
    }

    private func timerFace(now: TimeInterval) -> some View {
        VStack(spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
            Text(Self.formatted(store.state.remaining(at: now)))
                .font(.system(size: 36, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .accessibilityLabel("剩余时间 \(Self.spoken(store.state.remaining(at: now)))")
            ProgressView(value: store.state.fraction(at: now))
                .progressViewStyle(.linear)
                .tint(statusColor)
                .frame(maxWidth: 250)
        }
        .frame(maxWidth: .infinity, minHeight: 76)
    }

    @ViewBuilder private var controls: some View {
        switch store.state.phase {
        case .idle:
            setupControls
        case .running:
            commandRow(primaryTitle: "暂停", primaryIcon: "pause.fill", primaryAction: { store.pause() })
        case .paused:
            commandRow(primaryTitle: "继续", primaryIcon: "play.fill", primaryAction: { _ = store.resume() })
        case .finished:
            VStack(spacing: 10) {
                Label("计时结束", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.green)
                HStack(spacing: 10) {
                    Button("关闭提示") { store.acknowledgeCompletion() }
                    Button {
                        _ = store.start(seconds: store.state.duration)
                    } label: {
                        Label("重新开始", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var setupControls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                presetButton(minutes: 5)
                presetButton(minutes: 15)
                presetButton(minutes: 25)
            }
            HStack(spacing: 7) {
                numericField("分", text: $minutes)
                Text(":").foregroundColor(.secondary)
                numericField("秒", text: $seconds)
                Button {
                    startCustom()
                } label: {
                    Label("开始", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func presetButton(minutes value: Int) -> some View {
        Button("\(value) 分钟") {
            inputError = nil
            _ = store.start(seconds: TimeInterval(value * 60))
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity)
    }

    private func numericField(_ label: String, text: Binding<String>) -> some View {
        HStack(spacing: 4) {
            TextField("0", text: text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 48)
            Text(label).font(.system(size: 10)).foregroundColor(.secondary)
        }
    }

    private func commandRow(primaryTitle: String, primaryIcon: String,
                            primaryAction: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button(action: primaryAction) { Label(primaryTitle, systemImage: primaryIcon) }
                .buttonStyle(.borderedProminent)
            Button { _ = store.add(seconds: 60) } label: {
                Label("加 1 分钟", systemImage: "plus")
            }
            Button(role: .destructive) { store.cancel() } label: {
                Label("取消", systemImage: "xmark")
            }
        }
        .font(.system(size: 11))
    }

    private func startCustom() {
        guard let minuteValue = Int(minutes), let secondValue = Int(seconds),
              (0...1_440).contains(minuteValue), (0..<60).contains(secondValue),
              minuteValue < 1_440 || secondValue == 0 else {
            inputError = "请输入有效的分钟和 0 至 59 秒"
            return
        }
        let total = minuteValue * 60 + secondValue
        guard (1...86_400).contains(total) else {
            inputError = "计时时长需为 1 秒至 24 小时"
            return
        }
        inputError = nil
        _ = store.start(seconds: TimeInterval(total))
    }

    private var title: String {
        switch store.state.phase {
        case .idle: return "设置倒计时"
        case .running: return "倒计时进行中"
        case .paused: return "倒计时已暂停"
        case .finished: return "时间到"
        }
    }

    private var statusColor: Color {
        switch store.state.phase {
        case .paused: return .yellow
        case .finished: return .green
        default: return .cyan
        }
    }

    fileprivate static func formatted(_ value: TimeInterval) -> String {
        let total = max(0, Int(ceil(value)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%02d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }

    fileprivate static func spoken(_ value: TimeInterval) -> String {
        let total = max(0, Int(ceil(value)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return [hours > 0 ? "\(hours) 小时" : nil,
                minutes > 0 ? "\(minutes) 分钟" : nil,
                "\(seconds) 秒"].compactMap { $0 }.joined(separator: " ")
    }
}

public struct CountdownCompactView: View {
    @ObservedObject private var store: CountdownStore

    public init(store: CountdownStore) {
        self.store = store
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = store.state.remaining(at: context.date.timeIntervalSince1970)
            ZStack {
                Circle().stroke(Color.white.opacity(0.22), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: store.state.fraction(at: context.date.timeIntervalSince1970))
                    .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 7, weight: .bold))
                        .foregroundColor(color)
                }
            }
            .frame(width: 18, height: 18)
            .contentShape(Circle())
            .help(tooltip(remaining: remaining))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel(remaining: remaining))
        }
        .frame(width: 18, height: 18)
    }

    private var symbol: String? {
        switch store.state.phase {
        case .paused: return "pause.fill"
        case .finished: return "checkmark"
        default: return nil
        }
    }

    private var color: Color {
        switch store.state.phase {
        case .paused: return .yellow
        case .finished: return .green
        default: return .cyan
        }
    }

    private func tooltip(remaining: TimeInterval) -> String {
        switch store.state.phase {
        case .finished: return "倒计时结束"
        case .paused: return "已暂停 · 剩余 \(CountdownView.formatted(remaining))"
        default: return "剩余 \(CountdownView.formatted(remaining))"
        }
    }

    private func accessibilityLabel(remaining: TimeInterval) -> String {
        switch store.state.phase {
        case .finished: return "倒计时结束"
        case .paused: return "倒计时已暂停，剩余 \(CountdownView.spoken(remaining))"
        default: return "倒计时剩余 \(CountdownView.spoken(remaining))"
        }
    }
}
