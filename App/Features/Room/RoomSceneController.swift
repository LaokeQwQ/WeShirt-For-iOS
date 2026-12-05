import Foundation
import Observation
import SwiftUI
import UIKit
import WeShirtCore
import WeShirtRoomCore
import WeShirtRoomMetal

/// Bridges `AppStore` board/queue data to `WeShirtRoomCore` projection and `WeShirtRoomMetal` `LaundryRoomMetalView`.
/// Manages adaptive quality downgrade toasts (3 s auto-hide) and crash-to-2D silent fallback.
@Observable
@MainActor
final class RoomSceneController {
    weak var metalView: LaundryRoomMetalView?

    var rendererUnavailable: Bool = false
    var failureEvent: String?
    var toastMessage: String?
    var selectedMachineId: String?

    var onMachineTapped: ((String) -> Void)?
    var onFacilityTapped: ((RoomFacilityKind) -> Void)?

    @ObservationIgnored private nonisolated(unsafe) var toastDismissTask: Task<Void, Never>?

    deinit {
        toastDismissTask?.cancel()
    }

    /// Projects live `MachineSnapshot` items and queue counts into the 3D scene's `WebRoomProjection`.
    static func project(
        scene: RoomSceneKind,
        machines: [MachineSnapshot],
        queues: [QueueEntry],
        now: Date
    ) -> WebRoomProjection {
        if scene.isPreviewOnly {
            return WebRoomProjection(machines: [], hasBoundMachines: false)
        }
        var queueCounts: [String: Int] = [:]
        for entry in queues where !entry.machineId.isEmpty {
            queueCounts[entry.machineId, default: 0] += 1
        }
        let inputs: [RoomMachineInput] = machines.map { machine in
            let finishAtMs = machine.finishAt.map { Int64(($0.timeIntervalSince1970 * 1000.0).rounded()) }
            return RoomMachineInput(
                id: machine.id,
                name: machine.displayName.isEmpty ? machine.originalName : machine.displayName,
                slot: machine.slot,
                kind: machine.kind.rawValue,
                state: machine.state.rawValue,
                finishAtMs: finishAtMs,
                clockOffsetMs: 0,
                suspectedUncollected: machine.suspectedUncollected,
                queueCount: queueCounts[machine.id] ?? 0
            )
        }
        let nowMs = Int64((now.timeIntervalSince1970 * 1000.0).rounded())
        return projectWebRoom(machines: inputs, nowMs: nowMs)
    }

    func focusMachine(id: String?) {
        selectedMachineId = id
        metalView?.focusMachine(id: id)
    }

    func focusFacility(_ facility: RoomFacilityKind) {
        metalView?.focusFacility(facility)
    }

    func resetOverviewCamera() {
        selectedMachineId = nil
        metalView?.resetOverviewCamera()
    }

    func retry3D() {
        rendererUnavailable = false
        failureEvent = nil
    }

    func showToast(_ message: String, durationSeconds: TimeInterval = 3.0) {
        toastDismissTask?.cancel()
        toastMessage = message
        toastDismissTask = Task { @MainActor [weak self] in
            let nanos = UInt64(max(0.5, durationSeconds) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    func handleRendererFailure(_ summary: String) {
        failureEvent = summary
        rendererUnavailable = true
        metalView?.setRenderingActive(false)
    }

    func clearSelection() {
        selectedMachineId = nil
    }
}

/// UIViewRepresentable host wrapping `LaundryRoomMetalView` with lifecycle-aware 0-FPS pausing.
struct LaundryRoomMetalViewRepresentable: UIViewRepresentable {
    let scene: RoomSceneKind
    let machines: [RoomMachine]
    let performanceMode: RoomPerformanceMode
    let isRenderingActive: Bool
    let controller: RoomSceneController

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> LaundryRoomMetalView {
        let view = LaundryRoomMetalView(frame: .zero, scene: scene)
        context.coordinator.attach(to: view)
        view.setMachines(machines)
        view.setPerformanceMode(performanceMode)
        view.setRenderingActive(isRenderingActive)
        return view
    }

    func updateUIView(_ uiView: LaundryRoomMetalView, context: Context) {
        context.coordinator.controller = controller
        controller.metalView = uiView
        uiView.setScene(scene)
        uiView.setMachines(machines)
        uiView.setPerformanceMode(performanceMode)
        uiView.setRenderingActive(isRenderingActive)
    }

    static func dismantleUIView(_ uiView: LaundryRoomMetalView, coordinator: Coordinator) {
        if coordinator.controller.metalView === uiView {
            coordinator.controller.metalView = nil
        }
        uiView.dispose()
    }

    @MainActor
    final class Coordinator {
        var controller: RoomSceneController

        init(controller: RoomSceneController) {
            self.controller = controller
        }

        func attach(to view: LaundryRoomMetalView) {
            controller.metalView = view
            view.onSelectMachine = { [weak self] machineId in
                guard let self else { return }
                self.controller.selectedMachineId = machineId
                self.controller.onMachineTapped?(machineId)
            }
            view.onSelectFacility = { [weak self] facility in
                self?.controller.onFacilityTapped?(facility)
            }
            view.onQualityDowngradeToast = { [weak self] message in
                self?.controller.showToast(message, durationSeconds: 3.0)
            }
            view.onFatalRenderFailure = { [weak self] summary in
                self?.controller.handleRendererFailure(summary)
            }
            if let existingFailure = view.renderStatistics.failureEvent {
                controller.handleRendererFailure(existingFailure)
            }
        }
    }
}
