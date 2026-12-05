import Foundation

public struct MachineBoardStatus: Equatable, Hashable, Sendable {
    public let rank: MachineOrdering.AvailabilityRank
    public let label: String
    public let detail: String?

    public init(rank: MachineOrdering.AvailabilityRank, label: String, detail: String?) {
        self.rank = rank
        self.label = label
        self.detail = detail
    }
}

/// 5-tier fastest-available ordering matching Web `machineOrder.js` and Android `MachineOrdering.kt`.
public enum MachineOrdering {
    public enum AvailabilityRank: Int, Comparable, Hashable, Sendable {
        case idle = 0
        case running = 1
        case finishingOrUncollected = 2
        case unknown = 3
        case faulty = 4

        public static func < (lhs: AvailabilityRank, rhs: AvailabilityRank) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// Never infers idle from an elapsed estimate.
    public static func rank(of machine: MachineSnapshot, now: Date) -> AvailabilityRank {
        if machine.state == .idle && !machine.suspectedUncollected {
            return .idle
        }
        if machine.state == .occupied, let finishAt = machine.finishAt, finishAt > now {
            return .running
        }
        if machine.suspectedUncollected
            || machine.state == .occupied
            || machine.state == .abnormal
            || machine.state == .pendingPickup
            || machine.state == .awaitingPickup
            || machine.suspectedFault {
            return .finishingOrUncollected
        }
        if machine.state == .faulty || machine.confirmedFault {
            return .faulty
        }
        return .unknown
    }

    public static func boardStatus(of machine: MachineSnapshot, now: Date) -> MachineBoardStatus {
        if machine.suspectedUncollected || machine.state == .pendingPickup || machine.state == .awaitingPickup {
            return MachineBoardStatus(rank: .finishingOrUncollected, label: "疑似未取", detail: "请先确认现场衣物")
        }
        switch machine.state {
        case .idle:
            return MachineBoardStatus(rank: .idle, label: "空闲", detail: nil)
        case .occupied:
            guard let finishAt = machine.finishAt else {
                return MachineBoardStatus(rank: .finishingOrUncollected, label: "使用中", detail: "剩余时间待同步")
            }
            if finishAt <= now {
                return MachineBoardStatus(rank: .finishingOrUncollected, label: "即将完成", detail: "即将完成，等待设备确认")
            }
            let remaining = max(1, Int(ceil(finishAt.timeIntervalSince(now) / 60.0)))
            return MachineBoardStatus(rank: .running, label: "使用中", detail: "预计剩余 \(remaining) 分钟")
        case .abnormal:
            return MachineBoardStatus(rank: .finishingOrUncollected, label: "待复核", detail: "设备状态待复核")
        case .faulty:
            return MachineBoardStatus(rank: .faulty, label: "暂不可用", detail: "请使用其他机器")
        case .unknown, .pendingPickup, .awaitingPickup:
            return MachineBoardStatus(rank: .unknown, label: "状态待更新", detail: "暂无法判断是否可用")
        }
    }

    public static func sortByAvailability(_ machines: [MachineSnapshot], now: Date) -> [MachineSnapshot] {
        let zhLocale = Locale(identifier: "zh-Hans-CN")
        return machines.sorted { lhs, rhs in
            let lRank = rank(of: lhs, now: now)
            let rRank = rank(of: rhs, now: now)
            if lRank != rRank {
                return lRank < rRank
            }
            if lRank == .running, let lEnd = lhs.finishAt, let rEnd = rhs.finishAt, lEnd != rEnd {
                return lEnd < rEnd
            }
            let lName = lhs.displayName.isEmpty ? lhs.id : lhs.displayName
            let rName = rhs.displayName.isEmpty ? rhs.id : rhs.displayName
            let cmp = naturalCompare(lName, rName, locale: zhLocale)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }

    /// Digit-run natural comparison with Simplified Chinese locale collation for non-digit segments.
    public static func naturalCompare(_ lhs: String, _ rhs: String, locale: Locale = Locale(identifier: "zh-Hans-CN")) -> ComparisonResult {
        let leftChars = Array(lhs)
        let rightChars = Array(rhs)
        var li = 0
        var ri = 0
        while li < leftChars.count && ri < rightChars.count {
            let lDigit = leftChars[li].isASCII && leftChars[li].isNumber
            let rDigit = rightChars[ri].isASCII && rightChars[ri].isNumber
            var le = li + 1
            var re = ri + 1
            while le < leftChars.count && (leftChars[le].isASCII && leftChars[le].isNumber) == lDigit { le += 1 }
            while re < rightChars.count && (rightChars[re].isASCII && rightChars[re].isNumber) == rDigit { re += 1 }
            let lSeg = String(leftChars[li..<le])
            let rSeg = String(rightChars[ri..<re])
            let result: ComparisonResult
            if lDigit && rDigit {
                let a = lSeg.drop(while: { $0 == "0" })
                let b = rSeg.drop(while: { $0 == "0" })
                let normA = a.isEmpty ? "0" : String(a)
                let normB = b.isEmpty ? "0" : String(b)
                if normA.count != normB.count {
                    result = normA.count < normB.count ? .orderedAscending : .orderedDescending
                } else if normA != normB {
                    result = normA < normB ? .orderedAscending : .orderedDescending
                } else {
                    result = .orderedSame
                }
            } else {
                result = lSeg.compare(rSeg, options: [], range: nil, locale: locale)
            }
            if result != .orderedSame {
                return result
            }
            li = le
            ri = re
        }
        if li == leftChars.count && ri == rightChars.count { return .orderedSame }
        return li == leftChars.count ? .orderedAscending : .orderedDescending
    }
}
