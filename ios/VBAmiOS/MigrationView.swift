import SwiftUI

/// First-launch migration helper after the bundle-ID change. Different bundle
/// IDs get isolated sandboxes and iCloud containers, so existing users restore
/// their ROMs and saves from a backup exported by the previous version.
struct MigrationView: View {
    @ObservedObject var model: SaveSheetModel
    let engine: EmulatorEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "arrow.up.doc.on.clipboard")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                Text(L("从旧版迁移存档"))
                    .font(.title3.weight(.semibold))
                Text(L("新版使用了独立的应用标识，无法自动读取旧版沙盒与 iCloud 数据。请在旧版中打开「读档 → 导出备份」，再选择导出的备份文件，即可一次恢复 ROM 与全部存档。"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Button {
                    model.isMigrationImporting = true
                } label: {
                    Label(L("选择旧版备份"), systemImage: "square.and.arrow.down.on.square")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isBusy)

                Spacer(minLength: 0)
            }
            .padding(24)
            .navigationTitle(L("数据迁移"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("稍后")) { dismiss() }
                }
            }
            .fileImporter(
                isPresented: Binding(
                    get: { model.isMigrationImporting },
                    set: { model.isMigrationImporting = $0 }
                ),
                allowedContentTypes: [.recoboxGBAArchive],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .overlay {
                if model.isBusy {
                    ZStack {
                        Color.black.opacity(0.32).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                            Text(model.busyLabel)
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(22)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        guard let url = try? result.get().first else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            engine.showToast(L("读取备份失败"))
            return
        }
        model.isBusy = true
        model.busyLabel = L("正在恢复备份…")
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = SaveTransfer.shared.restore(from: data)
            DispatchQueue.main.async {
                model.isBusy = false
                switch outcome {
                case .success(let count):
                    engine.showToast(String(format: L("已恢复 %lld 个文件，请重新选择 ROM"), count))
                    dismiss()
                case .failure(let error):
                    engine.showToast(String(format: L("导入失败：%@"), error.localizedDescription))
                }
            }
        }
    }
}
