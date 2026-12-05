import Foundation

/// Minimal input record decoupled from network models so WeShirtRoomCore stays dependency-free.
public struct RoomMachineInput: Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let slot: String
    public let kind: String
    public let state: String
    public let finishAtMs: Int64?
    public let clockOffsetMs: Int64
    public let suspectedUncollected: Bool
    public let queueCount: Int

    public init(
        id: String,
        name: String,
        slot: String = "",
        kind: String = "washer",
        state: String = "idle",
        finishAtMs: Int64? = nil,
        clockOffsetMs: Int64 = 0,
        suspectedUncollected: Bool = false,
        queueCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.slot = slot
        self.kind = kind
        self.state = state
        self.finishAtMs = finishAtMs
        self.clockOffsetMs = clockOffsetMs
        self.suspectedUncollected = suspectedUncollected
        self.queueCount = queueCount
    }

    public func localFinishAtMs() -> Int64? {
        finishAtMs.map { $0 - clockOffsetMs }
    }
}

public struct WebRoomProjection: Equatable, Hashable, Sendable {
    public let machines: [RoomMachine]
    public let hasBoundMachines: Bool

    public init(machines: [RoomMachine], hasBoundMachines: Bool) {
        self.machines = machines
        self.hasBoundMachines = hasBoundMachines
    }
}

/// Projects board machines into the Guiyuan 9-slot layout using explicit bindings (or documented mock IDs).
/// Elapsed countdown (remaining <= 0) never implies IDLE while upstream still reports occupied.
public func projectWebRoom(machines: [RoomMachineInput], nowMs: Int64) -> WebRoomProjection {
    let slotOrder = ["D1", "1", "2", "3", "4", "D2", "7", "6", "5"]
    let slotSet = Set(slotOrder)

    var bindings: [String: [RoomMachineInput]] = [:]
    for machine in machines {
        let normalized = RoomLayout.normalizeSlot(machine.slot)
        if slotSet.contains(normalized) {
            bindings[normalized, default: []].append(machine)
        }
    }

    var bound = false
    let projected: [RoomMachine] = slotOrder.map { slot in
        let machine: RoomMachineInput?
        if let explicit = bindings[slot] {
            // Ambiguous bindings must not make the same door open an arbitrary machine.
            machine = explicit.count == 1 ? explicit[0] : nil
        } else {
            let mockId = slot.hasPrefix("D") ? "1F-\(slot)" : "1F-0\(slot)"
            let fallback = machines.filter {
                $0.id == mockId && $0.slot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            machine = fallback.count == 1 ? fallback[0] : nil
        }

        guard let machine else {
            return RoomMachine(
                id: "unbound:\(slot)",
                slot: slot,
                label: "机位 \(slot) 尚未绑定",
                state: .unknown,
                finishAtMs: nil,
                kind: slot.hasPrefix("D") ? "dryer" : "washer",
                queueCount: 0
            )
        }

        bound = true
        let localFinishAt = machine.localFinishAtMs()
        let rawState = machine.state.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let state: RoomMachineState
        if machine.suspectedUncollected || rawState == "pending_pickup" || rawState == "awaiting_pickup" {
            state = .awaitingPickup
        } else if rawState == "idle" {
            state = .idle
        } else if rawState == "occupied" {
            if let end = localFinishAt, (1...180_000).contains(end - nowMs) {
                state = .finishing
            } else {
                state = .running
            }
        } else if rawState == "abnormal" {
            state = .review
        } else if rawState == "faulty" {
            state = .fault
        } else {
            state = .unknown
        }

        return RoomMachine(
            id: machine.id,
            slot: slot,
            label: machine.name,
            state: state,
            finishAtMs: localFinishAt,
            kind: machine.kind,
            queueCount: machine.queueCount
        )
    }

    return WebRoomProjection(machines: projected, hasBoundMachines: bound)
}
