import SwiftUI

struct PingLog: Identifiable {
    let id = UUID()
    let timestamp: Date
    let text: String
    let kind: Kind
    enum Kind { case info, success, failure }
}

@MainActor
final class PingViewModel: NSObject, ObservableObject, SimplePingDelegate {
    @Published var host: String = "www.apple.com"
    @Published var logs: [PingLog] = []
    @Published var isRunning = false
    @Published var stats = Stats()

    struct Stats {
        var sent = 0
        var received = 0
        var minRTT: Double = .infinity
        var maxRTT: Double = 0
        var avgRTT: Double { received == 0 ? 0 : totalRTT / Double(received) }
        var totalRTT: Double = 0
        var lossPercent: Double {
            sent == 0 ? 0 : Double(sent - received) / Double(sent) * 100
        }
    }

    private var pinger: SimplePing?
    private var sendTimes: [UInt16: Date] = [:]
    private var sendTimer: Timer?

    func start() {
        guard !isRunning else { return }
        logs.removeAll()
        stats = Stats()
        sendTimes.removeAll()
        isRunning = true
        append("开始 ping \(host) ...", kind: .info)
        let p = SimplePing(hostName: host)
        p.delegate = self
        p.start()
        self.pinger = p
    }

    func stop() {
        sendTimer?.invalidate(); sendTimer = nil
        pinger?.stop()
        pinger = nil
        isRunning = false
        append("已停止。发送 \(stats.sent)，接收 \(stats.received)，丢包 \(String(format: "%.0f", stats.lossPercent))%",
               kind: .info)
    }

    private func append(_ s: String, kind: PingLog.Kind) {
        logs.append(PingLog(timestamp: Date(), text: s, kind: kind))
        if logs.count > 500 { logs.removeFirst(logs.count - 500) }
    }

    // MARK: - SimplePingDelegate
    nonisolated func simplePing(_ pinger: SimplePing, didStartWithAddress address: Data) {
        Task { @MainActor in
            self.append("已连接，开始发包", kind: .info)
            self.sendTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.pinger?.sendPing()
            }
            self.pinger?.sendPing()
        }
    }

    nonisolated func simplePing(_ pinger: SimplePing, didFailWithError error: Error) {
        Task { @MainActor in
            self.append("失败: \(error.localizedDescription)", kind: .failure)
            self.stop()
        }
    }

    nonisolated func simplePing(_ pinger: SimplePing, didSendPacket packet: Data, sequenceNumber: UInt16) {
        Task { @MainActor in
            self.sendTimes[sequenceNumber] = Date()
            self.stats.sent += 1
        }
    }

    nonisolated func simplePing(_ pinger: SimplePing, didFailToSendPacket packet: Data, sequenceNumber: UInt16, error: Error) {
        Task { @MainActor in
            self.append("seq=\(sequenceNumber) 发送失败: \(error.localizedDescription)", kind: .failure)
        }
    }

    nonisolated func simplePing(_ pinger: SimplePing, didReceivePingResponsePacket packet: Data, sequenceNumber: UInt16) {
        Task { @MainActor in
            guard let sent = self.sendTimes.removeValue(forKey: sequenceNumber) else { return }
            let rtt = Date().timeIntervalSince(sent) * 1000
            self.stats.received += 1
            self.stats.totalRTT += rtt
            self.stats.minRTT = min(self.stats.minRTT, rtt)
            self.stats.maxRTT = max(self.stats.maxRTT, rtt)
            self.append(String(format: "seq=%d  %d 字节  %.1f ms", sequenceNumber, packet.count, rtt), kind: .success)
        }
    }

    nonisolated func simplePing(_ pinger: SimplePing, didReceiveUnexpectedPacket packet: Data) {
        // ignore
    }
}

struct PingView: View {
    @StateObject private var vm = PingViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack {
                    TextField("主机或 IP", text: $vm.host)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .disabled(vm.isRunning)
                    Button(vm.isRunning ? "停止" : "开始") {
                        vm.isRunning ? vm.stop() : vm.start()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.horizontal)

                if vm.stats.sent > 0 {
                    HStack(spacing: 16) {
                        Stat("发送", "\(vm.stats.sent)")
                        Stat("接收", "\(vm.stats.received)")
                        Stat("丢包", String(format: "%.0f%%", vm.stats.lossPercent))
                        Stat("平均", String(format: "%.0fms", vm.stats.avgRTT))
                    }
                    .padding(.horizontal)
                }

                List(vm.logs.reversed()) { log in
                    HStack {
                        Circle()
                            .fill(color(for: log.kind))
                            .frame(width: 8, height: 8)
                        Text(log.text)
                            .font(.system(.footnote, design: .monospaced))
                        Spacer()
                    }
                }
                .listStyle(.plain)
            }
            .navigationTitle("Ping")
        }
    }

    private func color(for k: PingLog.Kind) -> Color {
        switch k {
        case .info: return .gray
        case .success: return .green
        case .failure: return .red
        }
    }
}

private struct Stat: View {
    let title: String
    let value: String
    init(_ title: String, _ value: String) { self.title = title; self.value = value }
    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(.headline)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
