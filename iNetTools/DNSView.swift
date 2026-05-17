import SwiftUI
import Network
import Darwin

enum DNSRecordType: String, CaseIterable, Identifiable {
    case A, AAAA, ALL = "A+AAAA"
    var id: String { rawValue }
}

struct DNSResult: Identifiable {
    let id = UUID()
    let kind: String
    let value: String
}

@MainActor
final class DNSViewModel: ObservableObject {
    @Published var host: String = "www.apple.com"
    @Published var type: DNSRecordType = .ALL
    @Published var results: [DNSResult] = []
    @Published var error: String?
    @Published var isResolving = false
    @Published var elapsedMS: Double = 0

    func resolve() {
        guard !isResolving else { return }
        results.removeAll()
        error = nil
        isResolving = true
        let start = Date()
        let target = host
        let wantV4 = (type == .A || type == .ALL)
        let wantV6 = (type == .AAAA || type == .ALL)

        Task.detached { [weak self] in
            var hints = addrinfo(
                ai_flags: 0,
                ai_family: AF_UNSPEC,
                ai_socktype: SOCK_STREAM,
                ai_protocol: 0,
                ai_addrlen: 0,
                ai_canonname: nil,
                ai_addr: nil,
                ai_next: nil)
            var resPtr: UnsafeMutablePointer<addrinfo>? = nil
            let status = getaddrinfo(target, nil, &hints, &resPtr)
            defer { if resPtr != nil { freeaddrinfo(resPtr) } }

            if status != 0 {
                let msg = String(cString: gai_strerror(status))
                await MainActor.run {
                    self?.error = "解析失败: \(msg)"
                    self?.isResolving = false
                    self?.elapsedMS = Date().timeIntervalSince(start) * 1000
                }
                return
            }

            var out: [DNSResult] = []
            var node = resPtr
            while let cur = node {
                let info = cur.pointee
                if let addr = info.ai_addr {
                    var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let r = getnameinfo(addr, info.ai_addrlen,
                                        &hostBuf, socklen_t(hostBuf.count),
                                        nil, 0, NI_NUMERICHOST)
                    if r == 0 {
                        let s = String(cString: hostBuf)
                        let isV6 = info.ai_family == AF_INET6
                        if (isV6 && wantV6) || (!isV6 && wantV4) {
                            out.append(DNSResult(kind: isV6 ? "AAAA" : "A", value: s))
                        }
                    }
                }
                node = info.ai_next
            }
            // dedupe
            var seen = Set<String>()
            let unique = out.filter { seen.insert("\($0.kind)|\($0.value)").inserted }
            await MainActor.run {
                self?.results = unique
                self?.isResolving = false
                self?.elapsedMS = Date().timeIntervalSince(start) * 1000
                if unique.isEmpty { self?.error = "没有匹配记录" }
            }
        }
    }
}

struct DNSView: View {
    @StateObject private var vm = DNSViewModel()

    var body: some View {
        NavigationStack {
            Form {
                Section("查询") {
                    TextField("域名", text: $vm.host)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Picker("记录类型", selection: $vm.type) {
                        ForEach(DNSRecordType.allCases) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    Button(action: { vm.resolve() }) {
                        HStack {
                            if vm.isResolving { ProgressView().controlSize(.small) }
                            Text(vm.isResolving ? "解析中..." : "解析")
                        }
                    }
                    .disabled(vm.isResolving || vm.host.isEmpty)
                }

                if vm.elapsedMS > 0 {
                    Section("耗时") {
                        Text(String(format: "%.1f ms", vm.elapsedMS))
                            .font(.system(.body, design: .monospaced))
                    }
                }

                if !vm.results.isEmpty {
                    Section("结果") {
                        ForEach(vm.results) { r in
                            HStack {
                                Text(r.kind)
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(r.kind == "AAAA" ? Color.purple : Color.blue)
                                    .cornerRadius(4)
                                Text(r.value)
                                    .font(.system(.callout, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }

                if let err = vm.error {
                    Section { Text(err).foregroundStyle(.red) }
                }
            }
            .navigationTitle("DNS Lookup")
        }
    }
}
