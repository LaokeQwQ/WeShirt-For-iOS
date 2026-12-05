import Foundation
import simd

/// Static front decals merged into the cabinet enamel mesh: zero textures or extra draw calls.
public enum RoomNumberPlate {
    public static let inkColor: UInt32 = 0x163247

    private static let glyphs: [Character: String] = [
        "1": "010110010010111",
        "2": "111001111100111",
        "3": "111001111001111",
        "4": "101101111001001",
        "5": "111100111001111",
        "6": "111100111101111",
        "7": "111001010010010",
        "D": "110101101101110",
    ]

    private static let allowedLabels: Set<String> = ["1", "2", "3", "4", "5", "6", "7", "D1", "D2"]

    public static func mesh(for slot: RoomSlot) -> MeshData {
        let builder = MeshBuilder()
        let label = RoomLayout.normalizeSlot(slot.label)
        guard allowedLabels.contains(label) else { return builder.build() }

        let centerY: Float = (slot.isDryer ? 1.02 : 0.95) - 0.102
        let centerX: Float = -0.215
        let bg = RoomGeometry.rgb(0xFAFCF8)
        let ink = RoomGeometry.rgb(inkColor)

        builder.face(
            SIMD3<Double>(Double(centerX - 0.0875), Double(centerY - 0.051), 0.381),
            SIMD3<Double>(Double(centerX + 0.0875), Double(centerY - 0.051), 0.381),
            SIMD3<Double>(Double(centerX + 0.0875), Double(centerY + 0.051), 0.381),
            SIMD3<Double>(Double(centerX - 0.0875), Double(centerY + 0.051), 0.381),
            color: bg
        )

        let cell: Float = 0.014
        let width = Float(label.count * 4 - 1) * cell
        let chars = Array(label)
        for (letter, ch) in chars.enumerated() {
            guard let pattern = glyphs[ch] else { continue }
            for (pixel, bit) in pattern.enumerated() where bit == "1" {
                let x = centerX - width / 2.0 + Float(letter * 4 + pixel % 3) * cell
                let y = centerY + 2.5 * cell - Float(pixel / 3 + 1) * cell
                let z = 0.383
                builder.face(
                    SIMD3<Double>(Double(x), Double(y), z),
                    SIMD3<Double>(Double(x + cell), Double(y), z),
                    SIMD3<Double>(Double(x + cell), Double(y + cell), z),
                    SIMD3<Double>(Double(x), Double(y + cell), z),
                    color: ink
                )
            }
        }
        return builder.build()
    }
}
