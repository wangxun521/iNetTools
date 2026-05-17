import SwiftUI

@main
struct iNetToolsApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            PingView()
                .tabItem { Label("Ping", systemImage: "wave.3.right") }
            DNSView()
                .tabItem { Label("DNS", systemImage: "magnifyingglass") }
            AboutView()
                .tabItem { Label("关于", systemImage: "info.circle") }
        }
    }
}

struct AboutView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("iNetTools") {
                    Text("一个无广告的网络诊断工具")
                    Text("版本 0.1.0")
                }
                Section("即将加入") {
                    Text("Trace Route")
                    Text("Port Scan")
                    Text("LAN 设备扫描")
                    Text("Whois")
                }
            }
            .navigationTitle("关于")
        }
    }
}
