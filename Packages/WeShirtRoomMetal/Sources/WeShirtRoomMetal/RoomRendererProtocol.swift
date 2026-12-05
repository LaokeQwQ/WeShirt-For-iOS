import Foundation
import WeShirtRoomCore

@MainActor
public protocol RoomRendererProtocol: AnyObject {
    var onSelectMachine: ((String) -> Void)? { get set }
    var onSelectFacility: ((RoomFacilityKind) -> Void)? { get set }
    var onQualityDowngradeToast: ((String) -> Void)? { get set }
    var onFatalRenderFailure: ((String) -> Void)? { get set }

    var qualityState: QualityState { get }
    var renderStatistics: RoomRenderStatistics { get }

    func setScene(_ scene: RoomSceneKind)
    func setMachines(_ machines: [RoomMachine])
    func setPerformanceMode(_ mode: RoomPerformanceMode)
    func focusMachine(id: String?)
    func focusFacility(_ facility: RoomFacilityKind)
    func resetOverviewCamera()
    func setRenderingActive(_ active: Bool)
}
