import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WeShirtCore

/// Embedded in Settings -> AI Assistant for personal memory preferences and read-only MCP token management.
struct AssistantMemoryAndMCPView: View {
    let store: AppStore

    @State private var memory: AssistantMemory?
    @State private var memoryEnabled = false
    @State private var noteDraft = ""
    @State private var loadingMemory = false
    @State private var savingMemory = false
    @State private var memoryFeedback: String?
    @State private var memoryError: APIError?
    @State private var confirmClearMemory = false

    @State private var mcpLoaded = false
    @State private var mcpIssued = false
    @State private var mcpResetsRemaining = 5
    @State private var loadingMCP = false
    @State private var issuingMCP = false
    @State private var mcpError: APIError?
    @State private var confirmIssueMCP = false
    @State private var issuedTokenSheet: IssuedTokenPresentation?
    @State private var copiedEndpoint = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    private var mcpEndpointURL: String {
        "\(store.apiClient.endpoint.originString)/api/mcp"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            memorySection
            Divider()
            mcpSection
        }
        .task {
            await loadAll()
        }
        .confirmationDialog(
            "确认清空个人记忆与习惯记录？",
            isPresented: $confirmClearMemory,
            titleVisibility: .visible
        ) {
            Button("清空个人记忆", role: .destructive) {
                Task { await clearMemory() }
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog(
            mcpIssued ? "重新签发将使旧 MCP 令牌立即失效，确认继续？" : "确认签发只读 MCP 令牌？",
            isPresented: $confirmIssueMCP,
            titleVisibility: .visible
        ) {
            Button(mcpIssued ? "重置并签发新令牌" : "签发只读令牌") {
                Task { await issueOrResetMCPToken() }
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(item: $issuedTokenSheet) { item in
            MCPTokenRevealSheet(
                endpointURL: mcpEndpointURL,
                token: item.issued.token,
                resetsRemaining: item.issued.resetsRemaining
            )
        }
    }

    private var memorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("个人记忆", systemImage: "brain")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if loadingMemory {
                    ProgressView().controlSize(.small)
                }
            }

            if let memoryError {
                WeShirtErrorBanner(
                    message: memoryError.message,
                    statusCode: memoryError.status,
                    eventId: memoryError.eventId,
                    retryAction: { Task { await loadMemory() } }
                )
            }

            Toggle("允许助手参考近 14 天习惯与个人备注", isOn: $memoryEnabled)
                .font(.subheadline)
                .disabled(savingMemory)

            if let habits = memory?.habits, habits.count > 0 {
                let hoursText = habits.commonHours.map { "\($0) 点" }.joined(separator: "、")
                VStack(alignment: .leading, spacing: 4) {
                    Text("近 14 天洗衣习惯摘要")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("已记录 \(habits.count) 次洗衣\(hoursText.isEmpty ? "" : "，常见时段：\(hoursText)")")
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    theme.accentSoftSurface,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("个人备注（最多 500 字）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(noteDraft.count) / 500")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(noteDraft.count > 500 ? WeShirtStatusColor.fault : .secondary)
                }
                TextEditor(text: $noteDraft)
                    .frame(minHeight: 74, maxHeight: 120)
                    .font(.subheadline)
                    .padding(6)
                    .background(
                        WeShirtTheme.surfaceBackground(for: colorScheme),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                    )
            }

            if let memoryFeedback {
                Text(memoryFeedback)
                    .font(.caption)
                    .foregroundStyle(theme.accent)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await saveMemory() }
                } label: {
                    if savingMemory {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("保存记忆设置")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(savingMemory || noteDraft.count > 500)

                Button("清空记忆", role: .destructive) {
                    confirmClearMemory = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(savingMemory)
            }
        }
    }

    private var mcpSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("只读 MCP 接入", systemImage: "link.circle")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if loadingMCP {
                    ProgressView().controlSize(.small)
                }
            }

            Text("可将 WeShirt 只读工具接入支持 MCP 的外部 AI 客户端，仅允许查询楼栋状态与本人任务。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let mcpError {
                WeShirtErrorBanner(
                    message: mcpError.message,
                    statusCode: mcpError.status,
                    eventId: mcpError.eventId,
                    retryAction: { Task { await loadMCPStatus() } }
                )
            }

            HStack(spacing: 8) {
                Text(mcpEndpointURL)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                Button(copiedEndpoint ? "已复制" : "复制地址") {
                    UIPasteboard.general.string = mcpEndpointURL
                    copiedEndpoint = true
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(10)
            .background(
                WeShirtTheme.surfaceBackground(for: colorScheme),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )

            if mcpLoaded {
                HStack(spacing: 12) {
                    Text(mcpIssued ? "状态：已签发只读令牌" : "状态：尚未签发")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("本月剩余重置：\(mcpResetsRemaining) / 5 次")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(mcpResetsRemaining > 0 ? .secondary : WeShirtStatusColor.fault)
                }
            }

            Button {
                confirmIssueMCP = true
            } label: {
                if issuingMCP {
                    ProgressView().controlSize(.small)
                } else {
                    Text(mcpIssued ? "重置并生成新只读令牌" : "生成只读 MCP 令牌")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(issuingMCP || (mcpIssued && mcpResetsRemaining <= 0))
        }
    }

    private func loadAll() async {
        async let m: Void = loadMemory()
        async let t: Void = loadMCPStatus()
        _ = await (m, t)
    }

    private func loadMemory() async {
        loadingMemory = true
        memoryError = nil
        defer { loadingMemory = false }
        do {
            let loaded = try await store.apiClient.fetchAssistantMemory()
            memory = loaded
            memoryEnabled = loaded.enabled
            noteDraft = loaded.note
        } catch let apiError as APIError {
            memoryError = apiError
        } catch {
            memoryError = APIError.local(code: "memory_failed", message: "加载个人记忆失败")
        }
    }

    private func saveMemory() async {
        savingMemory = true
        memoryError = nil
        memoryFeedback = nil
        defer { savingMemory = false }
        do {
            let updated = try await store.apiClient.updateAssistantMemory(
                enabled: memoryEnabled,
                note: String(noteDraft.prefix(500))
            )
            memory = updated
            memoryEnabled = updated.enabled
            noteDraft = updated.note
            memoryFeedback = "个人记忆设置已保存"
        } catch let apiError as APIError {
            memoryError = apiError
        } catch {
            memoryError = APIError.local(code: "memory_save_failed", message: "保存个人记忆失败")
        }
    }

    private func clearMemory() async {
        savingMemory = true
        memoryError = nil
        memoryFeedback = nil
        defer { savingMemory = false }
        do {
            let cleared = try await store.apiClient.clearAssistantMemory()
            memory = cleared
            memoryEnabled = cleared.enabled
            noteDraft = cleared.note
            memoryFeedback = "个人记忆已清空"
        } catch let apiError as APIError {
            memoryError = apiError
        } catch {
            memoryError = APIError.local(code: "memory_clear_failed", message: "清空个人记忆失败")
        }
    }

    private func loadMCPStatus() async {
        loadingMCP = true
        mcpError = nil
        defer { loadingMCP = false }
        do {
            let loaded = try await store.apiClient.fetchMCPTokenStatus()
            mcpLoaded = true
            mcpIssued = loaded.issued
            mcpResetsRemaining = loaded.resetsRemaining
        } catch let apiError as APIError {
            mcpError = apiError
        } catch {
            mcpError = APIError.local(code: "mcp_status_failed", message: "获取 MCP 状态失败")
        }
    }

    private func issueOrResetMCPToken() async {
        issuingMCP = true
        mcpError = nil
        defer { issuingMCP = false }
        do {
            let issued = try await store.apiClient.issueOrResetMCPToken()
            mcpLoaded = true
            mcpIssued = issued.issued
            mcpResetsRemaining = issued.resetsRemaining
            issuedTokenSheet = IssuedTokenPresentation(issued: issued)
        } catch let apiError as APIError {
            mcpError = apiError
        } catch {
            mcpError = APIError.local(code: "mcp_issue_failed", message: "生成 MCP 令牌失败")
        }
    }
}

private struct IssuedTokenPresentation: Identifiable {
    let id = UUID()
    let issued: MCPTokenIssued
}

private struct MCPTokenRevealSheet: View {
    let endpointURL: String
    let token: String
    let resetsRemaining: Int

    @State private var copied = false
    @State private var isScreenCaptured = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(WeShirtStatusColor.attention)
                    Text("此明文令牌仅展示这一次，关闭后无法再次查看。")
                        .font(.subheadline.weight(.semibold))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("MCP 服务地址")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(endpointURL)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("只读 Bearer 令牌（ws_mcp.*）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ZStack {
                        Text(token)
                            .font(.caption.monospaced())
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .blur(radius: isScreenCaptured ? 10 : 0)

                        if isScreenCaptured {
                            Label("检测到录屏或投屏，已自动遮蔽令牌", systemImage: "eye.slash.fill")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                }

                Button {
                    copyTokenSecurely()
                } label: {
                    Label(copied ? "已安全复制（2 分钟后剪贴板自动失效）" : "安全复制令牌（仅本机 · 120 秒过期）", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isScreenCaptured)

                Text("本月剩余重置次数：\(resetsRemaining) / 5（按北京时间自然月计算）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()
            }
            .padding(20)
            .navigationTitle("只读 MCP 令牌")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                updateCaptureState()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
                updateCaptureState()
            }
        }
    }

    private func updateCaptureState() {
        let screens = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .map(\.screen)
        isScreenCaptured = screens.contains { $0.isCaptured }
    }

    private func copyTokenSecurely() {
        let expiration = Date().addingTimeInterval(120)
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: token]],
            options: [.localOnly: true, .expirationDate: expiration]
        )
        copied = true
    }
}
