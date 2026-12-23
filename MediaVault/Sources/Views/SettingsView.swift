import SwiftUI

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settings = AppSettingsStore.shared
    @ObservedObject var manager = DownloadManager.shared

    @State private var testStatusMessage: String?
    @State private var isTestingEndpoint = false
    @State private var showClearDataConfirm = false

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientCanvasBackground()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 16) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("偏好设置")
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                                Text("自定义下载策略、外观主题与扩展引擎")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(MVTheme.subtleText(for: colorScheme))
                            }
                            Spacer()
                        }

                        // General Preferences
                        VStack(alignment: .leading, spacing: 14) {
                            sectionTitle("下载与体验", icon: "slider.horizontal.3")

                            Toggle(isOn: $settings.autoSaveToPhotos) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("下载完成自动保存到系统相册")
                                        .font(.system(size: 14.5, weight: .semibold))
                                    Text("开启后视频落盘会自动写入“照片”App")
                                        .font(.system(size: 12))
                                        .foregroundColor(MVTheme.subtleText(for: colorScheme))
                                }
                            }
                            .tint(MVTheme.accentBlue)

                            Divider().opacity(0.2)

                            HStack {
                                Text("默认推荐画质")
                                    .font(.system(size: 14.5, weight: .semibold))
                                Spacer()
                                Picker("画质偏好", selection: $settings.qualityPreference) {
                                    ForEach(QualityPreference.allCases) { q in
                                        Text(q.rawValue).tag(q)
                                    }
                                }
                                .pickerStyle(.menu)
                                .tint(MVTheme.accentCyan)
                            }

                            Divider().opacity(0.2)

                            HStack {
                                Text("界面外观")
                                    .font(.system(size: 14.5, weight: .semibold))
                                Spacer()
                                Picker("外观", selection: $settings.appearance) {
                                    ForEach(AppAppearance.allCases) { mode in
                                        Text(mode.rawValue).tag(mode)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .frame(maxWidth: 210)
                            }
                        }
                        .mvGlassCard(cornerRadius: 20, padding: 16)

                        // Parsing Engine Enhancement
                        VStack(alignment: .leading, spacing: 14) {
                            sectionTitle("解析引擎增强", icon: "cpu.fill")

                            Toggle(isOn: $settings.enableWebViewFallback) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("启用内置网页嗅探兜底")
                                        .font(.system(size: 14.5, weight: .semibold))
                                    Text("当 Telegram 或网页视频由 JS 动态加载时自动启用 WKWebView 抓取")
                                        .font(.system(size: 12))
                                        .foregroundColor(MVTheme.subtleText(for: colorScheme))
                                }
                            }
                            .tint(MVTheme.accentBlue)

                            Divider().opacity(0.2)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("自定义 Cobalt API 节点（可选）")
                                    .font(.system(size: 13.5, weight: .semibold))
                                TextField("例如 https://your-cobalt-instance.com", text: $settings.customCobaltURL)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(.system(size: 13.5, design: .monospaced))
                                    .padding(11)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(MVTheme.elevatedBackground(for: colorScheme))
                                    )
                                Text("当内置直连引擎不支持某平台（如 YouTube / Instagram）时自动回退到此接口。")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(MVTheme.subtleText(for: colorScheme))
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("局域网电脑端 MediaVault 地址（可选）")
                                    .font(.system(size: 13.5, weight: .semibold))
                                HStack(spacing: 8) {
                                    TextField("例如 http://192.168.1.8:3456", text: $settings.customDesktopServerURL)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .font(.system(size: 13.5, design: .monospaced))
                                        .padding(11)
                                        .background(
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .fill(MVTheme.elevatedBackground(for: colorScheme))
                                        )

                                    Button {
                                        Task { await testDesktopConnection() }
                                    } label: {
                                        if isTestingEndpoint {
                                            ProgressView().tint(.white)
                                        } else {
                                            Text("测试")
                                                .font(.system(size: 13, weight: .semibold))
                                        }
                                    }
                                    .foregroundColor(.white)
                                    .frame(width: 56, height: 42)
                                    .background(RoundedRectangle(cornerRadius: 11).fill(MVTheme.accentBlue))
                                }

                                if let msg = testStatusMessage {
                                    Text(msg)
                                        .font(.system(size: 12))
                                        .foregroundColor(MVTheme.accentCyan)
                                }
                            }
                        }
                        .mvGlassCard(cornerRadius: 20, padding: 16)

                        // Storage & About
                        VStack(alignment: .leading, spacing: 14) {
                            sectionTitle("存储与关于", icon: "internaldrive.fill")

                            HStack {
                                Text("本地媒体库占用")
                                    .font(.system(size: 14.5, weight: .semibold))
                                Spacer()
                                Text(manager.totalDiskBytes > 0 ? Formatters.byteString(manager.totalDiskBytes) : "0 MB")
                                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                                    .foregroundColor(MVTheme.accentCyan)
                            }

                            HStack(spacing: 10) {
                                Button {
                                    manager.clearHistory()
                                    ToastCenter.shared.show("已清空解析历史", icon: "checkmark.circle.fill")
                                } label: {
                                    Text("清空解析历史")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundColor(.primary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 42)
                                        .background(RoundedRectangle(cornerRadius: 12).fill(MVTheme.elevatedBackground(for: colorScheme)))
                                }

                                Button {
                                    showClearDataConfirm = true
                                } label: {
                                    Text("清理本地视频")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundColor(MVTheme.danger)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 42)
                                        .background(RoundedRectangle(cornerRadius: 12).fill(MVTheme.danger.opacity(0.14)))
                                }
                            }

                            Divider().opacity(0.2)

                            HStack {
                                Text("MediaVault iOS")
                                    .font(.system(size: 13.5, weight: .semibold))
                                Spacer()
                                Text("v1.0.0 · SwiftUI Native")
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .foregroundColor(MVTheme.subtleText(for: colorScheme))
                            }
                        }
                        .mvGlassCard(cornerRadius: 20, padding: 16)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 36)
                }
            }
            .navigationBarHidden(true)
            .alert("确认清理本地下载文件？", isPresented: $showClearDataConfirm) {
                Button("取消", role: .cancel) {}
                Button("立即清理", role: .destructive) {
                    manager.clearAllDownloads()
                    ToastCenter.shared.show("本地空间已释放", icon: "sparkles")
                }
            } message: {
                Text("不会影响已保存到系统“照片”里的视频。")
            }
        }
    }

    private func sectionTitle(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 14, weight: .bold))
            .foregroundColor(MVTheme.accentCyan)
    }

    private func testDesktopConnection() async {
        var clean = settings.customDesktopServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            testStatusMessage = "请先输入局域网电脑端地址"
            return
        }
        if clean.hasSuffix("/") { clean.removeLast() }
        guard let url = URL(string: "\(clean)/api/health") else {
            testStatusMessage = "地址格式无效"
            return
        }
        isTestingEndpoint = true
        defer { isTestingEndpoint = false }
        do {
            let (_, resp) = try await URLSession.shared.data(from: url)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                testStatusMessage = "连接成功！电脑端 MediaVault 引擎在线。"
                Haptics.success()
            } else {
                testStatusMessage = "服务返回异常状态，请确认电脑端已启动。"
            }
        } catch {
            testStatusMessage = "无法连接：\(error.localizedDescription)"
        }
    }
}
