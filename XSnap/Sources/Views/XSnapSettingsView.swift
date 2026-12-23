import SwiftUI

struct XSnapSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settings = XSnapSettingsStore.shared
    @ObservedObject var store = XSnapStore.shared

    var body: some View {
        NavigationStack {
            ZStack {
                XSnapAmbientBackground()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 16) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("偏好设置")
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                                Text("画质参数、真 GIF 编码质量与解析引擎配置")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(XSTheme.subtleText(for: colorScheme))
                            }
                            Spacer()
                        }

                        // Image Extraction Settings
                        VStack(alignment: .leading, spacing: 14) {
                            Label("原图直链偏好", systemImage: "photo.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(XSTheme.accentCoral)

                            HStack {
                                Text("默认画质档位")
                                    .font(.system(size: 14.5, weight: .semibold))
                                Spacer()
                                Picker("默认画质", selection: $settings.defaultQuality) {
                                    ForEach(ImageQualityPreset.allCases) { q in
                                        Text(q.label).tag(q)
                                    }
                                }
                                .pickerStyle(.menu)
                                .tint(XSTheme.accentCoral)
                            }

                            Divider().opacity(0.2)

                            HStack {
                                Text("默认图片格式")
                                    .font(.system(size: 14.5, weight: .semibold))
                                Spacer()
                                Picker("格式", selection: $settings.defaultFormat) {
                                    ForEach(ImageFormatPreference.allCases) { f in
                                        Text(f.label).tag(f)
                                    }
                                }
                                .pickerStyle(.menu)
                                .tint(XSTheme.accentCoral)
                            }

                            Divider().opacity(0.2)

                            HStack {
                                Text("解析引擎顺序")
                                    .font(.system(size: 14.5, weight: .semibold))
                                Spacer()
                                Picker("引擎", selection: $settings.enginePriority) {
                                    ForEach(EnginePriority.allCases) { e in
                                        Text(e.rawValue).tag(e)
                                    }
                                }
                                .pickerStyle(.menu)
                                .tint(XSTheme.accentViolet)
                            }
                        }
                        .xsGlassCard(cornerRadius: 20, padding: 16)

                        // GIF Encoder Settings
                        VStack(alignment: .leading, spacing: 14) {
                            Label("本地真 .gif 转换参数", systemImage: "sparkles")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(XSTheme.accentRose)

                            VStack(alignment: .leading, spacing: 8) {
                                Text("动图帧率（越高越丝滑，文件略大）")
                                    .font(.system(size: 13.5, weight: .semibold))
                                Picker("帧率", selection: $settings.gifFPS) {
                                    Text("15 fps 轻量").tag(15)
                                    Text("20 fps 推荐").tag(20)
                                    Text("24 fps 丝滑").tag(24)
                                }
                                .pickerStyle(.segmented)
                            }

                            Divider().opacity(0.2)

                            VStack(alignment: .leading, spacing: 8) {
                                Text("最大边长限制")
                                    .font(.system(size: 13.5, weight: .semibold))
                                Picker("分辨率", selection: $settings.gifMaxSide) {
                                    Text("480px 表情包").tag(480)
                                    Text("720px 高清").tag(720)
                                    Text("原尺寸无缩放").tag(0)
                                }
                                .pickerStyle(.segmented)
                            }
                        }
                        .xsGlassCard(cornerRadius: 20, padding: 16)

                        // Appearance & Storage
                        VStack(alignment: .leading, spacing: 14) {
                            Label("外观与缓存", systemImage: "paintbrush.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(XSTheme.accentViolet)

                            HStack {
                                Text("界面外观")
                                    .font(.system(size: 14.5, weight: .semibold))
                                Spacer()
                                Picker("外观", selection: $settings.appearance) {
                                    ForEach(XSnapAppearance.allCases) { a in
                                        Text(a.rawValue).tag(a)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .frame(maxWidth: 210)
                            }

                            Divider().opacity(0.2)

                            HStack {
                                Text("导出临时文件缓存")
                                    .font(.system(size: 14.5, weight: .semibold))
                                Spacer()
                                Text(store.cacheBytes > 0 ? XSFormatters.byteString(store.cacheBytes) : "0 KB")
                                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                                    .foregroundColor(XSTheme.accentCoral)
                            }

                            Button {
                                store.clearExportCache()
                                XSHaptics.success()
                                XSnapToastCenter.shared.show("临时导出缓存已清理", icon: "sparkles")
                            } label: {
                                Text("清理导出缓存")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundColor(.primary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 42)
                                    .background(RoundedRectangle(cornerRadius: 12).fill(XSTheme.elevatedBackground(for: colorScheme)))
                            }

                            Divider().opacity(0.2)

                            HStack {
                                Text("XSnap iOS")
                                    .font(.system(size: 13.5, weight: .semibold))
                                Spacer()
                                Text("v1.0.1 · SwiftUI Native")
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .foregroundColor(XSTheme.subtleText(for: colorScheme))
                            }
                        }
                        .xsGlassCard(cornerRadius: 20, padding: 16)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 36)
                }
            }
            .navigationBarHidden(true)
        }
    }
}
