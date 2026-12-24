import SwiftUI
import UIKit

/// Public legal disclosures for App Store submission.
/// `sourceCodeURL` points to the public repository carrying the complete
/// Corresponding Source of this iOS port (the `ios/` directory plus the
/// modified core build files), as required by GPLv2 for paid distribution.
enum AppLegal {
    static let appName = "Reco GBA"
    static let coreName = "VBA-M"
    static let coreLicense = "GNU General Public License v2"
    static let upstreamURL = "https://github.com/visualboyadvance-m/visualboyadvance-m"
    static let sourceCodeURL = "https://github.com/So-resourceful-rico/reco-gba-ios"
    static let acknowledgementKey = "recobox.legal.acknowledged.v1"
}

struct LegalView: View {
    @ObservedObject var model: SaveSheetModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section(L("应用说明")) {
                        Text(String(format: L("%@ 是一款复古游戏主机模拟器，仅提供硬件模拟环境与存档管理功能，不附带任何游戏内容。"), AppLegal.appName))
                    }

                    section(L("购买与许可")) {
                        Text(L("本应用为一次性买断，下载时支付一次，无订阅、无应用内购买，下载后全部功能即完整可用。费用仅对应您取得的这份拷贝及开发者的分发与维护；本应用依 GPL 授权发布，您有权自由复制、修改和再分发，任何人也都可以提供相同或免费的拷贝。"))
                    }

                    section(L("ROM 与版权声明")) {
                        Text(L("本应用不包含、不分发、不提供下载任何游戏 ROM、BIOS、固件或游戏素材。请仅导入您依法拥有或已获授权的游戏文件，并遵守所在地区的适用法律。游戏及相关著作权归各自权利人所有。"))
                    }

                    section(L("开源许可")) {
                        Text(String(format: L("本应用的核心模拟引擎基于 %@ 构建，采用 %@；iOS 移植与界面代码以相同许可证发布。"), AppLegal.coreName, AppLegal.coreLicense))

                        HStack(spacing: 10) {
                            Button {
                                model.isLicensePresented = true
                            } label: {
                                Label(L("许可证全文"), systemImage: "doc.text")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            linkButton(L("上游项目"), url: AppLegal.upstreamURL)
                        }
                    }

                    section(L("对应源码")) {
                        Text(L("本应用的完整对应源代码（含 iOS 移植部分）以相同 GPL 许可证公开，与商店版本功能一致，可免费获取、自行编译、修改与再分发，无需再次付费。"))
                        linkButton(L("获取源代码"), url: AppLegal.sourceCodeURL)
                    }

                    section(L("隐私政策")) {
                        Text(L("本应用不收集、不存储、不上传个人身份信息，不集成广告、分析或第三方 SDK。您导入的 ROM 与存档仅保存在本设备的 App 文档目录中；如设备启用了 iCloud，存档镜像由 Apple 的 iCloud 服务在您自己的账户内同步，本应用不会访问其他 iCloud 数据。"))
                    }

                    Text(String(format: L("版本 %@ · 基于开源模拟器构建"), Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 4)
                }
                .padding(20)
            }
            .navigationTitle(L("关于与声明"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(model.isFirstLaunch ? L("同意并继续") : L("完成")) {
                        model.isFirstLaunch = false
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { model.isLicensePresented },
                set: { model.isLicensePresented = $0 }
            )) {
                LicenseTextView()
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            content()
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func linkButton(_ title: String, url: String) -> some View {
        Button {
            if let url = URL(string: url) {
                UIApplication.shared.open(url)
            }
        } label: {
            Label(title, systemImage: "arrow.up.right.square")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }
}

/// Displays the GPL text bundled with the app so the license travels with
/// the binary as GPLv2 section 3 requires.
struct LicenseTextView: View {
    @Environment(\.dismiss) private var dismiss

    private var licenseText: String {
        guard let url = Bundle.main.url(forResource: "LICENSE", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return L("未能读取随应用附带的许可证文件。")
        }
        return text
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(licenseText)
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .navigationTitle(L("许可证全文"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("完成")) { dismiss() }
                }
            }
        }
    }
}
