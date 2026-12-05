import SwiftUI
import PhotosUI
import WeShirtCore
#if canImport(UIKit)
import UIKit
#endif

public struct InspectionView: View {
    public let store: AppStore

    @State private var viewModel = InspectionViewModel()
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showSubmitConfirm = false
    @State private var showHistoryPhotoSheet = false
    @Environment(\.dismiss) private var dismiss

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        Form {
            Section("巡检楼栋") {
                if viewModel.buildings.isEmpty {
                    Text("当前账号没有可查看的巡检楼栋。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("宿舍楼", selection: Binding(
                        get: { viewModel.selectedBuilding },
                        set: { newCode in
                            viewModel.selectedBuilding = newCode
                            Task { await viewModel.load(store: store, building: newCode) }
                        }
                    )) {
                        ForEach(viewModel.buildings) { building in
                            Text(building.name).tag(building.code)
                        }
                    }
                }
                if !viewModel.canOperateSelectedBuilding(store: store) {
                    Text("当前楼栋仅开放只读查看权限。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if viewModel.canOperateSelectedBuilding(store: store) {
                Section {
                    if viewModel.machines.isEmpty {
                        Text("正在加载本楼机器列表……")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.machines) { machine in
                            machineInspectionRow(machine)
                        }
                    }
                } header: {
                    Text("整轮机器核对（默认全正常，仅勾选异常机器）")
                }

                Section("本轮总备注与可选全景照片") {
                    TextField("本轮巡检补充说明（选填，最多 500 字）", text: $viewModel.roundNote, axis: .vertical)
                        .lineLimit(2...4)

                    let hasPanoramaPhoto = viewModel.panoramaPreviewData != nil
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label(
                            hasPanoramaPhoto ? "更换全景照片" : "添加全景照片（选填，自动压缩至 420 KB 内）",
                            systemImage: "photo.on.rectangle"
                        )
                    }
                    .onChange(of: selectedPhotoItem) { _, newItem in
                        guard let newItem else { return }
                        Task {
                            if let data = try? await newItem.loadTransferable(type: Data.self) {
                                viewModel.setPanoramaPhoto(rawImageData: data)
                            }
                        }
                    }

                    if let data = viewModel.panoramaPreviewData {
                        #if canImport(UIKit)
                        if let uiImage = UIImage(data: data) {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(uiImage: uiImage)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 180)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                HStack {
                                    Text("已压缩：\(data.count / 1024) KB")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("移除照片", role: .destructive) {
                                        viewModel.clearPanoramaPhoto()
                                        selectedPhotoItem = nil
                                    }
                                    .font(.caption)
                                }
                            }
                        }
                        #endif
                    }

                    Button {
                        showSubmitConfirm = true
                    } label: {
                        if viewModel.submitting {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            let count = viewModel.abnormalMachineIds.count
                            Text(count == 0 ? "提交整轮巡检（全部正常）" : "提交整轮巡检（\(count) 台异常）")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.submitting || viewModel.selectedBuilding.isEmpty)
                }
            }

            if let feedback = viewModel.feedbackMessage {
                Section {
                    Text(feedback)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.tint)
                }
            }

            if let error = viewModel.errorState {
                Section {
                    WeShirtErrorBanner(message: error.message, statusCode: error.status, eventId: error.eventId)
                }
            }

            Section("本楼最近巡检记录") {
                if viewModel.history.isEmpty {
                    Text("暂无巡检记录")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.history) { record in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(record.status == "issue" ? "发现 \(record.issues.count) 台异常" : "本轮全部正常")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(record.status == "issue" ? WeShirtStatusColor.attention : WeShirtStatusColor.idle)
                                Spacer()
                                if let at = record.at {
                                    Text(Self.dateFormatter.string(from: at))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text("巡检人：\(record.inspectorNick)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(Array(record.issues.enumerated()), id: \.offset) { _, issue in
                                let labels = issue.reasons.compactMap { ServerInspectionReason(rawValue: $0)?.label }.joined(separator: "、")
                                Text("• \(issue.machineName)：\(labels)\(issue.note.isEmpty ? "" : "（\(issue.note)）")")
                                    .font(.caption)
                            }
                            if !record.note.isEmpty {
                                Text("备注：\(record.note)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if record.hasPhoto {
                                Button("查看全景照片") {
                                    Task {
                                        await viewModel.fetchHistoryPhoto(store: store, inspectionId: record.id)
                                        showHistoryPhotoSheet = viewModel.loadedHistoryPhoto != nil
                                    }
                                }
                                .font(.caption)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("楼栋巡检")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
        }
        .refreshable {
            await viewModel.load(store: store)
        }
        .task {
            await viewModel.load(store: store)
        }
        .confirmationDialog("确认提交本轮巡检？", isPresented: $showSubmitConfirm, titleVisibility: .visible) {
            Button("确认提交") {
                Task { await viewModel.submitRound(store: store) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            let count = viewModel.abnormalMachineIds.count
            Text(count == 0 ? "本轮标记全部机器正常。" : "本轮上报 \(count) 台异常机器，确认后将按配置同步至楼栋群。")
        }
        .sheet(isPresented: $showHistoryPhotoSheet) {
            NavigationStack {
                Group {
                    #if canImport(UIKit)
                    if let data = viewModel.loadedHistoryPhoto, let uiImage = UIImage(data: data) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .padding()
                    } else {
                        Text("照片不可用")
                    }
                    #endif
                }
                .navigationTitle("巡检全景照片")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") {
                            showHistoryPhotoSheet = false
                            viewModel.loadedHistoryPhoto = nil
                        }
                    }
                }
            }
        }
    }

    private func machineInspectionRow(_ machine: ServerInspectionMachine) -> some View {
        let draft = viewModel.drafts[machine.id] ?? InspectionIssueDraft()
        let isAbnormal = !draft.reasons.isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(machine.displayName)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(isAbnormal ? "已标异常（\(draft.reasons.count)）" : "正常")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isAbnormal ? WeShirtStatusColor.attention : WeShirtStatusColor.idle)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ServerInspectionReason.allCases) { reason in
                        let selected = draft.reasons.contains(reason)
                        Button(reason.label) {
                            viewModel.toggleReason(reason, for: machine.id)
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .tint(selected ? WeShirtStatusColor.attention : Color.secondary)
                    }
                }
            }
            if isAbnormal {
                TextField("单机说明（选填，最多 500 字）", text: Binding(
                    get: { viewModel.drafts[machine.id]?.note ?? "" },
                    set: { viewModel.setMachineNote($0, for: machine.id) }
                ))
                .font(.caption)
                .textFieldStyle(.roundedBorder)
            }
        }
        .padding(.vertical, 4)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()
}
