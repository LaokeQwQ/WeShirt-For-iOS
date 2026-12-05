import Foundation
import simd

public struct MeshData: Equatable, Sendable {
    public let positions: [Float]
    public let normals: [Float]
    public let colors: [Float]
    public let uvs: [Float]
    public let hasTextureCoords: Bool
    public let indices: [UInt32]

    public var vertexCount: Int { positions.count / 3 }
    public var triangleCount: Int { indices.count / 3 }

    public init(
        positions: [Float],
        normals: [Float],
        colors: [Float],
        indices: [UInt32],
        uvs: [Float]? = nil
    ) {
        self.positions = positions
        self.normals = normals
        self.colors = colors
        self.indices = indices
        if let uvs {
            self.uvs = uvs
            self.hasTextureCoords = true
        } else {
            self.uvs = Array(repeating: 0, count: (positions.count / 3) * 2)
            self.hasTextureCoords = false
        }
    }

    /// Möller–Trumbore ray-triangle intersection.
    /// When `cullBackFaces` is true, rejects triangles with `determinant < 0` (back faces under CCW winding).
    public func firstSurface(ray: RoomRay, cullBackFaces: Bool = false) -> Float? {
        var closest = Double.infinity
        func vertex(_ index: Int) -> SIMD3<Double> {
            let o = index * 3
            return SIMD3<Double>(Double(positions[o]), Double(positions[o + 1]), Double(positions[o + 2]))
        }
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = vertex(Int(indices[i]))
            let b = vertex(Int(indices[i + 1]))
            let c = vertex(Int(indices[i + 2]))
            let e1 = b - a
            let e2 = c - a
            let p = simd_cross(ray.direction, e2)
            let determinant = simd_dot(e1, p)
            if abs(determinant) < 1e-9 || (cullBackFaces && determinant < 0) {
                continue
            }
            let t = ray.origin - a
            let u = simd_dot(t, p) / determinant
            if u < -1e-8 || u > 1.00000001 { continue }
            let q = simd_cross(t, e1)
            let v = simd_dot(ray.direction, q) / determinant
            if v < -1e-8 || u + v > 1.00000001 { continue }
            let distance = simd_dot(e2, q) / determinant
            if distance >= 0 && distance < closest {
                closest = distance
            }
        }
        return closest.isFinite ? Float(closest) : nil
    }

    /// Signed volume sum `Σ v0 · (v1 × v2) / 6`. Positive for closed outward-facing CCW meshes.
    public func signedVolume() -> Double {
        var volume = 0.0
        func vertex(_ index: Int) -> SIMD3<Double> {
            let o = index * 3
            return SIMD3<Double>(Double(positions[o]), Double(positions[o + 1]), Double(positions[o + 2]))
        }
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = vertex(Int(indices[i]))
            let b = vertex(Int(indices[i + 1]))
            let c = vertex(Int(indices[i + 2]))
            volume += simd_dot(a, simd_cross(b, c)) / 6.0
        }
        return volume
    }

    public static func firstSurface(
        in meshes: some Collection<MeshData>,
        ray: RoomRay,
        cullBackFaces: Bool = false
    ) -> Float? {
        var closest: Float?
        for mesh in meshes {
            if let hit = mesh.firstSurface(ray: ray, cullBackFaces: cullBackFaces) {
                if closest == nil || hit < closest! {
                    closest = hit
                }
            }
        }
        return closest
    }
}

public struct SurfaceVertex: Sendable {
    public let point: SIMD3<Double>
    public let normal: SIMD3<Double>
    public let color: SIMD4<Float>

    public init(point: SIMD3<Double>, normal: SIMD3<Double>, color: SIMD4<Float>) {
        self.point = point
        self.normal = normal
        self.color = color
    }
}

public final class MeshBuilder {
    private var positions: [Float] = []
    private var normals: [Float] = []
    private var colors: [Float] = []
    private var indices: [UInt32] = []
    private var uvs: [Float]?

    public init(textured: Bool = false) {
        self.uvs = textured ? [] : nil
    }

    @discardableResult
    private func vertex(_ point: SIMD3<Double>, _ normal: SIMD3<Double>, _ color: SIMD4<Float>, u: Float = 0, v: Float = 0) -> UInt32 {
        let index = UInt32(positions.count / 3)
        positions.append(Float(point.x)); positions.append(Float(point.y)); positions.append(Float(point.z))
        normals.append(Float(normal.x)); normals.append(Float(normal.y)); normals.append(Float(normal.z))
        colors.append(color.x); colors.append(color.y); colors.append(color.z); colors.append(color.w)
        uvs?.append(u)
        uvs?.append(v)
        return index
    }

    private func quad(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, _ d: SIMD3<Double>, color: SIMD4<Float>) {
        let normal = roomNormalized(simd_cross(b - a, c - a))
        let base = vertex(a, normal, color)
        vertex(b, normal, color)
        vertex(c, normal, color)
        vertex(d, normal, color)
        indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
    }

    public func face(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, _ d: SIMD3<Double>, color: SIMD4<Float>) {
        quad(a, b, c, d, color: color)
    }

    public func smoothTriangle(_ a: SurfaceVertex, _ b: SurfaceVertex, _ c: SurfaceVertex) {
        for corner in [a, b, c] {
            indices.append(vertex(corner.point, corner.normal, corner.color))
        }
    }

    public func triangle(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, color: SIMD4<Float>) {
        let normal = roomNormalized(simd_cross(b - a, c - a))
        indices.append(vertex(a, normal, color))
        indices.append(vertex(b, normal, color))
        indices.append(vertex(c, normal, color))
    }

    public func box(_ x: Float, _ y: Float, _ z: Float, _ width: Float, _ height: Float, _ depth: Float, color: SIMD4<Float>) {
        let a = SIMD3<Double>(Double(x - width / 2), Double(y - height / 2), Double(z - depth / 2))
        let b = SIMD3<Double>(Double(x + width / 2), Double(y + height / 2), Double(z + depth / 2))
        quad(SIMD3(a.x, a.y, b.z), SIMD3(b.x, a.y, b.z), SIMD3(b.x, b.y, b.z), SIMD3(a.x, b.y, b.z), color: color)
        quad(SIMD3(b.x, a.y, a.z), SIMD3(a.x, a.y, a.z), SIMD3(a.x, b.y, a.z), SIMD3(b.x, b.y, a.z), color: color)
        quad(SIMD3(a.x, b.y, b.z), SIMD3(b.x, b.y, b.z), SIMD3(b.x, b.y, a.z), SIMD3(a.x, b.y, a.z), color: color)
        quad(SIMD3(a.x, a.y, a.z), SIMD3(b.x, a.y, a.z), SIMD3(b.x, a.y, b.z), SIMD3(a.x, a.y, b.z), color: color)
        quad(SIMD3(b.x, a.y, b.z), SIMD3(b.x, a.y, a.z), SIMD3(b.x, b.y, a.z), SIMD3(b.x, b.y, b.z), color: color)
        quad(SIMD3(a.x, a.y, a.z), SIMD3(a.x, a.y, b.z), SIMD3(a.x, b.y, b.z), SIMD3(a.x, b.y, a.z), color: color)
    }

    /// Shallow rounded-corner chamfer box. Outward CCW winding across all sides, bevels, and caps.
    public func beveledBox(
        _ x: Float, _ y: Float, _ z: Float,
        _ width: Float, _ height: Float, _ depth: Float,
        _ bevel: Float, color: SIMD4<Float>, front: Bool = true
    ) {
        let edge = max(0.001, min(bevel, min(width, height) / 4))
        func outline(inset: Float) -> [(Double, Double)] {
            let halfW = Double(width) / 2.0 - Double(inset)
            let halfH = Double(height) / 2.0 - Double(inset)
            let radius = Double(max(0.001, edge - inset))
            var pts: [(Double, Double)] = []
            pts.reserveCapacity(12)
            for corner in 0..<4 {
                let angle = Double(corner) * .pi / 2.0
                let cx = (corner == 0 || corner == 3) ? (halfW - radius) : (-halfW + radius)
                let cy = corner < 2 ? (halfH - radius) : (-halfH + radius)
                for seg in 0...2 {
                    let a = angle + Double(seg) * .pi / 4.0
                    pts.append((Double(x) + cx + cos(a) * radius, Double(y) + cy + sin(a) * radius))
                }
            }
            return pts
        }
        let outer = outline(inset: 0)
        let inner = outline(inset: edge * 0.42)
        let back = Double(z) - Double(depth) / 2.0
        let shoulder = Double(z) + Double(depth) / 2.0 - Double(min(edge * 0.42, depth * 0.3))
        let nose = Double(z) + Double(depth) / 2.0
        func pt(_ p: (Double, Double), _ at: Double) -> SIMD3<Double> { SIMD3(p.0, p.1, at) }

        for index in 0..<outer.count {
            let next = (index + 1) % outer.count
            // Counterclockwise outline viewed from +Z: keep side and bevel normals outward.
            quad(pt(outer[index], back), pt(outer[next], back), pt(outer[next], shoulder), pt(outer[index], shoulder), color: color)
            quad(pt(outer[index], shoulder), pt(outer[next], shoulder), pt(inner[next], nose), pt(inner[index], nose), color: color)
            triangle(SIMD3(Double(x), Double(y), back), pt(outer[next], back), pt(outer[index], back), color: color)
            if front {
                triangle(SIMD3(Double(x), Double(y), nose), pt(inner[index], nose), pt(inner[next], nose), color: color)
            }
        }
    }

    public static func beveledBox(
        width: Float, height: Float, depth: Float,
        bevel: Float, front: Bool = true, color: UInt32
    ) -> MeshData {
        let b = MeshBuilder()
        b.beveledBox(0, 0, 0, width, height, depth, bevel, color: RoomGeometry.rgb(color), front: front)
        return b.build()
    }

    /// Front sheet metal with circular porthole opening. Includes exact rectangle-corner rays to avoid gaps.
    public func panelWithHole(
        left: Float, right: Float, bottom: Float, top: Float,
        x: Float, y: Float, radius: Float, z: Float,
        color: SIMD4<Float>, segments: Int = 48
    ) {
        func pt(_ angle: Double, outer: Bool) -> SIMD3<Double> {
            let dx = cos(angle)
            let dy = sin(angle)
            let dist: Double
            if !outer {
                dist = Double(radius)
            } else {
                let tx = abs(dx) < 1e-9 ? Double.infinity : (Double(dx > 0 ? right : left) - Double(x)) / dx
                let ty = abs(dy) < 1e-9 ? Double.infinity : (Double(dy > 0 ? top : bottom) - Double(y)) / dy
                dist = min(tx, ty)
            }
            return SIMD3(Double(x) + dx * dist, Double(y) + dy * dist, Double(z))
        }

        var rawAngles = (0..<segments).map { Double($0) * .pi * 2.0 / Double(segments) }
        let cornerAngles = [
            atan2(Double(top - y), Double(right - x)),
            atan2(Double(top - y), Double(left - x)),
            atan2(Double(bottom - y), Double(left - x)),
            atan2(Double(bottom - y), Double(right - x)),
        ].map { $0 < 0 ? $0 + .pi * 2.0 : $0 }
        rawAngles.append(contentsOf: cornerAngles)
        rawAngles.sort()

        var angles: [Double] = []
        for a in rawAngles {
            if let last = angles.last, abs(a - last) < 1e-9 { continue }
            angles.append(a)
        }
        for i in 0..<angles.count {
            let a = angles[i]
            let b = angles[(i + 1) % angles.count]
            quad(pt(a, outer: false), pt(a, outer: true), pt(b, outer: true), pt(b, outer: false), color: color)
        }
    }

    /// Perforated stainless drum interior facing inward with continuous back-plate overlap.
    public func drumInterior(radius: Float) {
        let segments = 64
        let back = 0.111
        let rearRadius = Double(radius) - 0.009
        let wallRadius = Double(radius) - 0.006
        let profilePoints: [(Double, Double)] = [
            (rearRadius, back),
            (wallRadius - 0.0016, 0.113),
            (wallRadius, 0.116),
            (wallRadius, 0.301),
            (wallRadius - 0.0008, 0.309),
            (wallRadius - 0.003, 0.314),
        ]
        let slopes: [Double] = [0.0, 0.65, .pi / 2.0, .pi / 2.0, .pi / 2.0 + 0.30, .pi / 2.0 + 0.60]
        let ringColors: [SIMD4<Float>] = [0xA5AFB6, 0xA8B2B8, 0xAAB5BB, 0xB2BDC3, 0xB6C1C7, 0xBAC4CA].map(RoomGeometry.rgb)

        let firstRing = UInt32(positions.count / 3)
        for (ring, profile) in profilePoints.enumerated() {
            let (r, depth) = profile
            let slope = slopes[ring]
            for i in 0...segments {
                let angle = Double(i % segments) * .pi * 2.0 / Double(segments)
                let ca = cos(angle)
                let sa = sin(angle)
                vertex(
                    SIMD3(ca * r, 0.53 + sa * r, depth),
                    SIMD3(-ca * sin(slope), -sa * sin(slope), cos(slope)),
                    ringColors[ring],
                    u: 96.0 * Float(i) / Float(segments),
                    v: Float((depth - back) * 79.0)
                )
                if ring > 0 && i < segments {
                    let current = firstRing + UInt32(ring * (segments + 1) + i)
                    let previous = current - UInt32(segments + 1)
                    indices.append(contentsOf: [previous, current, current + 1, previous, current + 1, previous + 1])
                }
            }
        }

        let rear = UInt32(positions.count / 3)
        let forward = SIMD3<Double>(0, 0, 1)
        let backColor = ringColors[0]
        vertex(SIMD3(0, 0.53, back), forward, backColor, u: 0, v: 0)
        for i in 0..<segments {
            let angle = Double(i) * .pi * 2.0 / Double(segments)
            let x = cos(angle) * (wallRadius + 0.001)
            let y = sin(angle) * (wallRadius + 0.001)
            vertex(SIMD3(x, 0.53 + y, back), forward, backColor, u: Float(82.0 * x), v: Float(82.0 * y))
            indices.append(contentsOf: [rear, rear + UInt32(i + 1), rear + UInt32((i + 1) % segments + 1)])
        }
    }

    public func glassDome(x: Float, radius: Float) {
        let color = RoomGeometry.rgb(0xA9C4D0)
        let segments = 32
        let bands = 5
        let sag = 0.046
        let front = 0.030
        let center = vertex(SIMD3(Double(x), 0.0, front - sag), SIMD3(0, 0, 1), color)
        for ring in 1...bands {
            let t = Double(ring) / Double(bands)
            let r = Double(radius) * t
            for i in 0..<segments {
                let angle = Double(i) * .pi * 2.0 / Double(segments)
                let dx = cos(angle)
                let dy = sin(angle)
                let tilt = -2.0 * sag * t / Double(radius)
                let next = center + 1 + UInt32((ring - 1) * segments + (i + 1) % segments)
                let current = vertex(
                    SIMD3(Double(x) + dx * r, dy * r, front - sag * (1.0 - t * t)),
                    roomNormalized(SIMD3(dx * tilt, dy * tilt, 1.0)),
                    color
                )
                if ring == 1 {
                    indices.append(contentsOf: [center, current, next])
                } else {
                    let segU = UInt32(segments)
                    indices.append(contentsOf: [current - segU, current, next, current - segU, next, next - segU])
                }
            }
        }
    }

    /// Stamped steel rounded-trapezoid drum lifter: broad base on drum wall, flat narrow top toward drum center.
    public func drumPaddle(center: SIMD3<Double>, angle: Double, color: SIMD4<Float>) {
        let outline: [(Double, Double)] = [
            (-0.012, 0.003), (0.012, 0.003), (0.017, 0.0), (0.013, -0.009),
            (0.010, -0.016), (0.007, -0.019), (-0.007, -0.019), (-0.010, -0.016),
            (-0.013, -0.009), (-0.017, 0.0),
        ]
        let sections: [(Double, Double)] = [(-0.086, 0.74), (-0.077, 1.0), (0.077, 1.0), (0.086, 0.74)]
        let outward = SIMD3<Double>(cos(angle), sin(angle), 0)
        let across = SIMD3<Double>(sin(angle), -cos(angle), 0)
        let base = UInt32(positions.count / 3)
        let count = outline.count

        for (ring, section) in sections.enumerated() {
            let (z, scale) = section
            let capNormal: Double = ring == 0 ? -0.7 : (ring == sections.count - 1 ? 0.7 : 0.0)
            for (side, pt) in outline.enumerated() {
                let (w, h) = pt
                let (prevW, prevH) = outline[(side + count - 1) % count]
                let (nextW, nextH) = outline[(side + 1) % count]
                let normal = roomNormalized(across * (prevH - nextH) + outward * (nextW - prevW))
                let pos = center + across * (w * scale) + outward * ((h + 0.007) * scale - 0.007)
                vertex(pos + SIMD3(0, 0, z), roomNormalized(normal + SIMD3(0, 0, capNormal)), color)
                if ring > 0 {
                    let prevRing = base + UInt32((ring - 1) * count)
                    let p = prevRing + UInt32(side)
                    let n = prevRing + UInt32((side + 1) % count)
                    let step = UInt32(count)
                    indices.append(contentsOf: [p, n + step, n, p, p + step, n + step])
                }
            }
        }
        let last = base + UInt32((sections.count - 1) * count)
        for side in 1..<(count - 1) {
            let s = UInt32(side)
            indices.append(contentsOf: [base, base + s, base + s + 1, last, last + s + 1, last + s])
        }
    }

    public func annulus(_ x: Float, _ y: Float, _ z: Float, inner: Float, outer: Float, color: SIMD4<Float>, segments: Int = 40) {
        func pt(_ angle: Double, _ r: Float) -> SIMD3<Double> {
            SIMD3(Double(x) + cos(angle) * Double(r), Double(y) + sin(angle) * Double(r), Double(z))
        }
        for i in 0..<segments {
            let a = Double(i) * .pi * 2.0 / Double(segments)
            let b = Double(i + 1) * .pi * 2.0 / Double(segments)
            quad(pt(a, inner), pt(a, outer), pt(b, outer), pt(b, inner), color: color)
        }
    }

    /// Inward-facing cylindrical collar used for the porthole rubber boot.
    public func tube(_ x: Float, _ y: Float, _ z: Float, radius: Float, depth: Float, color: SIMD4<Float>, segments: Int) {
        func pt(_ angle: Double, _ offset: Double) -> SIMD3<Double> {
            SIMD3(Double(x) + cos(angle) * Double(radius), Double(y) + sin(angle) * Double(radius), Double(z) + offset)
        }
        let half = Double(depth) / 2.0
        for i in 0..<segments {
            let a = Double(i) * .pi * 2.0 / Double(segments)
            let b = Double(i + 1) * .pi * 2.0 / Double(segments)
            quad(pt(b, -half), pt(a, -half), pt(a, half), pt(b, half), color: color)
        }
    }

    public func cylinder(
        _ x: Float, _ y: Float, _ z: Float,
        radius: Float, depth: Float, color: SIMD4<Float>,
        axisZ: Bool = true, segments: Int = 28
    ) {
        func pt(_ angle: Double, _ h: Double) -> SIMD3<Double> {
            if axisZ {
                return SIMD3(Double(x) + cos(angle) * Double(radius), Double(y) + sin(angle) * Double(radius), Double(z) + h)
            } else {
                return SIMD3(Double(x) + cos(angle) * Double(radius), Double(y) + h, Double(z) - sin(angle) * Double(radius))
            }
        }
        let axis = axisZ ? SIMD3<Double>(0, 0, 1) : SIMD3<Double>(0, 1, 0)
        let half = Double(depth) / 2.0
        let center = SIMD3<Double>(Double(x), Double(y), Double(z))
        let frontCenter = vertex(center + axis * half, axis, color)
        let backCenter = vertex(center - axis * half, -axis, color)
        let caps = UInt32(positions.count / 3)

        for i in 0..<segments {
            let a = Double(i) * .pi * 2.0 / Double(segments)
            vertex(pt(a, half), axis, color)
            vertex(pt(a, -half), -axis, color)
            let current = caps + UInt32(i * 2)
            let next = caps + UInt32(((i + 1) % segments) * 2)
            indices.append(contentsOf: [frontCenter, current, next, backCenter, next + 1, current + 1])
        }
        for i in 0..<segments {
            let a = Double(i) * .pi * 2.0 / Double(segments)
            let b = Double(i + 1) * .pi * 2.0 / Double(segments)
            quad(pt(a, -half), pt(b, -half), pt(b, half), pt(a, half), color: color)
        }
    }

    public func torus(_ x: Float, _ y: Float, _ z: Float, radius: Float, tube: Float, color: SIMD4<Float>) {
        torusArc(x, y, z, radius: radius, tube: tube, start: 0, end: Float.pi * 2, color: color, segments: 48)
    }

    public func torusArc(
        _ x: Float, _ y: Float, _ z: Float,
        radius: Float, tube: Float, start: Float, end: Float,
        color: SIMD4<Float>, segments: Int = 14
    ) {
        let sides = 8
        let base = UInt32(positions.count / 3)
        for i in 0...segments {
            let a = Double(start) + Double(end - start) * Double(i) / Double(segments)
            let spine = SIMD3<Double>(Double(x) + Double(radius) * cos(a), Double(y) + Double(radius) * sin(a), Double(z))
            for j in 0..<sides {
                let b = Double(j) * .pi * 2.0 / Double(sides)
                let normal = SIMD3<Double>(cos(a) * cos(b), sin(a) * cos(b), sin(b))
                vertex(spine + normal * Double(tube), normal, color)
                if i == segments { continue }
                let row = base + UInt32(i * sides)
                let current = row + UInt32(j)
                let next = row + UInt32((j + 1) % sides)
                let sU = UInt32(sides)
                indices.append(contentsOf: [current, current + sU, next + sU, current, next + sU, next])
            }
        }
    }

    public func ellipsoid(
        _ x: Float, _ y: Float, _ z: Float,
        rx: Float, ry: Float, rz: Float,
        color: SIMD4<Float>, turns: Int = 10, bands: Int = 7
    ) {
        func pt(_ a: Double, _ b: Double) -> SIMD3<Double> {
            SIMD3(
                Double(x) + Double(rx) * cos(a) * sin(b),
                Double(y) + Double(ry) * cos(b),
                Double(z) + Double(rz) * sin(a) * sin(b)
            )
        }
        for i in 0..<turns {
            for j in 0..<bands {
                let a = Double(i) * .pi * 2.0 / Double(turns)
                let an = Double(i + 1) * .pi * 2.0 / Double(turns)
                let b = Double(j) * .pi / Double(bands)
                let bn = Double(j + 1) * .pi / Double(bands)
                quad(pt(a, b), pt(an, b), pt(an, bn), pt(a, bn), color: color)
            }
        }
    }

    /// Ear-clipping triangulation preserving concave silhouettes (garment necklines and trouser leg gaps).
    public func polygon(_ points: [(Float, Float)], z: Float, color: SIMD4<Float>, rotation: Float = 0) {
        let cr = Double(cos(rotation))
        let sr = Double(sin(rotation))
        let verts: [SIMD3<Double>] = points.map { px, py in
            let dx = Double(px)
            let dy = Double(py)
            return SIMD3(dx * cr - dy * sr, dx * sr + dy * cr, Double(z))
        }
        guard verts.count >= 3 else { return }
        var remaining = Array(0..<verts.count)
        var area = 0.0
        for i in 0..<verts.count {
            let a = verts[i]
            let b = verts[(i + 1) % verts.count]
            area += a.x * b.y - b.x * a.y
        }
        if area < 0 { remaining.reverse() }

        var guardCount = verts.count * verts.count
        while remaining.count > 2 && guardCount > 0 {
            guardCount -= 1
            var clipped = false
            for i in 0..<remaining.count {
                let a = remaining[(i + remaining.count - 1) % remaining.count]
                let b = remaining[i]
                let c = remaining[(i + 1) % remaining.count]
                if simd_cross(verts[b] - verts[a], verts[c] - verts[b]).z <= 1e-9 { continue }
                let hasInside = remaining.contains { idx in
                    idx != a && idx != b && idx != c && insideTriangle(verts[idx], verts[a], verts[b], verts[c])
                }
                if hasInside { continue }
                triangle(verts[a], verts[b], verts[c], color: color)
                remaining.remove(at: i)
                clipped = true
                break
            }
            if !clipped { break }
        }
    }

    private func insideTriangle(_ p: SIMD3<Double>, _ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> Bool {
        simd_cross(b - a, p - a).z >= -1e-9
            && simd_cross(c - b, p - b).z >= -1e-9
            && simd_cross(a - c, p - c).z >= -1e-9
    }

    public func spareFaucet(y: Float) {
        let chrome = RoomGeometry.rgb(0xB9C5CA)
        let darkMetal = RoomGeometry.rgb(0x68777F)
        cylinder(0, y, 0.009, radius: 0.034, depth: 0.016, color: chrome, segments: 16)
        cylinder(0, y, 0.041, radius: 0.018, depth: 0.053, color: chrome, segments: 12)
        cylinder(0, y, 0.086, radius: 0.023, depth: 0.045, color: chrome, segments: 12)
        ellipsoid(0, y - 0.008, 0.119, rx: 0.019, ry: 0.019, rz: 0.025, color: chrome, turns: 8, bands: 4)
        cylinder(0, y - 0.029, 0.125, radius: 0.014, depth: 0.033, color: chrome, axisZ: false, segments: 12)
        cylinder(0, y - 0.045, 0.125, radius: 0.009, depth: 0.002, color: darkMetal, axisZ: false, segments: 10)
        cylinder(0, y + 0.028, 0.074, radius: 0.012, depth: 0.035, color: chrome, axisZ: false, segments: 8)
    }

    public func washerValve(_ x: Float, _ y: Float, wallZ: Float) {
        let chrome = RoomGeometry.rgb(0xB8C3C7)
        let nut = RoomGeometry.rgb(0x8F9A9C)
        let outlet = wallZ + 0.10
        cylinder(x, y, wallZ + 0.01, radius: 0.036, depth: 0.019, color: chrome, segments: 16)
        cylinder(x, y, wallZ + 0.045, radius: 0.018, depth: 0.054, color: nut, segments: 6)
        cylinder(x, y, wallZ + 0.083, radius: 0.024, depth: 0.049, color: chrome, segments: 12)
        cylinder(x, y - 0.026, outlet, radius: 0.015, depth: 0.04, color: chrome, axisZ: false, segments: 10)
        cylinder(x, y - 0.055, outlet, radius: 0.021, depth: 0.024, color: nut, axisZ: false, segments: 6)
        cylinder(x, y - 0.070, outlet, radius: 0.017, depth: 0.012, color: chrome, axisZ: false, segments: 10)
        cylinder(x, y + 0.007, wallZ + 0.114, radius: 0.011, depth: 0.017, color: nut, segments: 8)
        beveledBox(x + 0.026, y + 0.007, wallZ + 0.125, 0.076, 0.018, 0.017, 0.006, color: RoomGeometry.rgb(0x337CA2))
    }

    public func hoseToCabinet(_ x: Float, top: Float, wallZ: Float, color: SIMD4<Float>) {
        let bottom: Float = 0.94
        cylinder(x, (top + bottom) / 2, wallZ, radius: 0.011, depth: top - bottom, color: color, axisZ: false, segments: 8)
        ellipsoid(x, bottom, wallZ, rx: 0.011, ry: 0.011, rz: 0.011, color: color, turns: 6, bands: 4)
        cylinder(x, bottom, (wallZ - 0.30) / 2, radius: 0.011, depth: -0.30 - wallZ, color: color, segments: 8)
    }

    public func coveredSocket(_ x: Float, _ y: Float, wallZ: Float) {
        let white = RoomGeometry.rgb(0xE4E9E8)
        let rim = RoomGeometry.rgb(0xC4CCCD)
        let cover = RoomGeometry.rgb(0xA2B2B9)
        beveledBox(x, y, wallZ + 0.013, 0.124, 0.126, 0.030, 0.010, color: white)
        box(x, y + 0.057, wallZ + 0.038, 0.105, 0.014, 0.042, color: rim)
        for side: Float in [-1, 1] {
            box(x + side * 0.052, y, wallZ + 0.039, 0.012, 0.108, 0.044, color: rim)
            box(x + side * 0.035, y - 0.054, wallZ + 0.038, 0.035, 0.017, 0.042, color: rim)
            beveledBox(x + side * 0.029, y + 0.065, wallZ + 0.046, 0.026, 0.012, 0.026, 0.005, color: white)
        }
        beveledBox(x, y + 0.007, wallZ + 0.064, 0.105, 0.107, 0.013, 0.009, color: cover)
        beveledBox(x, y - 0.044, wallZ + 0.071, 0.031, 0.014, 0.014, 0.004, color: white)
        box(x, y - 0.057, wallZ + 0.045, 0.020, 0.012, 0.022, color: RoomGeometry.rgb(0x41484C))
    }

    public func wallCable(_ x: Float, top: Float, wallZ: Float) {
        let black = RoomGeometry.rgb(0x343B40)
        cylinder(x, (top + 0.96) / 2, wallZ, radius: 0.006, depth: top - 0.96, color: black, axisZ: false, segments: 6)
        cylinder(x, 0.96, (wallZ - 0.31) / 2, radius: 0.006, depth: -0.31 - wallZ, color: black, segments: 6)
    }

    public func append(_ mesh: MeshData, slot: RoomSlot) {
        let base = UInt32(positions.count / 3)
        let cy = Double(cos(slot.yaw))
        let sy = Double(sin(slot.yaw))
        for index in 0..<mesh.vertexCount {
            let o = index * 3
            let c = index * 4
            let point = slot.point(mesh.positions[o], mesh.positions[o + 1], mesh.positions[o + 2])
            let nx = Double(mesh.normals[o])
            let ny = Double(mesh.normals[o + 1])
            let nz = Double(mesh.normals[o + 2])
            let rotNormal = SIMD3<Double>(nx * cy + nz * sy, ny, -nx * sy + nz * cy)
            let col = SIMD4<Float>(mesh.colors[c], mesh.colors[c + 1], mesh.colors[c + 2], mesh.colors[c + 3])
            let u = mesh.hasTextureCoords ? mesh.uvs[index * 2] : 0
            let v = mesh.hasTextureCoords ? mesh.uvs[index * 2 + 1] : 0
            vertex(point, rotNormal, col, u: u, v: v)
        }
        for idx in mesh.indices {
            indices.append(base + idx)
        }
    }

    public func build() -> MeshData {
        MeshData(positions: positions, normals: normals, colors: colors, indices: indices, uvs: uvs)
    }
}

/// Shared procedural 3D geometry merged by material. Zero network models or per-frame allocations.
public enum RoomGeometry {
    private static let cachedGarmentPile: MeshData = buildGarments()

    public static func rgb(_ hex: UInt32) -> SIMD4<Float> {
        SIMD4<Float>(
            Float((hex >> 16) & 0xFF) / 255.0,
            Float((hex >> 8) & 0xFF) / 255.0,
            Float(hex & 0xFF) / 255.0,
            1.0
        )
    }

    public static func environment(extraDepth: Float = 0) -> [RoomMaterialKind: MeshData] {
        let paint = MeshBuilder()
        let metal = MeshBuilder()
        let glow = MeshBuilder()
        let wall = rgb(0xBCAC88)
        let tile = rgb(0xAC966E)
        let frame = rgb(0x101418)
        let pipe = rgb(0x8A98A5)
        let end: Float = 4.42 + extraDepth
        let depth: Float = 6.52 + extraDepth
        let center: Float = 1.16 + extraDepth / 2.0

        paint.box(0, -0.055, center, 4.1, 0.11, depth, color: tile)
        for i in -4...4 {
            paint.box(Float(i) * 0.5, 0.004, center, 0.008, 0.005, depth, color: rgb(0x786949))
        }
        for i in 0...Int(depth / 0.5) {
            paint.box(0, 0.005, -2.1 + Float(i) * 0.5, 4.1, 0.005, 0.008, color: rgb(0x786949))
        }

        // Single-sided inward walls let the camera orbit outside without opaque or transparent occlusion.
        for side: Float in [-1, 1] {
            let x = Double(side * 2.05)
            let points = [
                SIMD3<Double>(x, 0.0, -2.1),
                SIMD3<Double>(x, 0.0, Double(end)),
                SIMD3<Double>(x, 2.6, Double(end)),
                SIMD3<Double>(x, 2.6, -2.1),
            ]
            let ordered = side < 0 ? Array(points.reversed()) : points
            paint.face(ordered[0], ordered[1], ordered[2], ordered[3], color: wall)
            for i in 0...Int(depth / 0.3) {
                paint.box(side * 2.011, 1.3, -2.1 + Float(i) * 0.3, 0.008, 2.6, 0.006, color: rgb(0x8C8068))
            }
            for row in 1...8 {
                paint.box(side * 2.009, Float(row) * 0.3, center, 0.008, 0.006, depth, color: rgb(0x8C8068))
            }
            metal.box(side * 1.97, 0.16, center, 0.025, 0.06, depth, color: pipe)
            metal.box(side * 1.97, 1.2, 0.55, 0.025, 0.035, 5.15, color: pipe)
        }

        // Inward-facing ceiling and two warm-white grid lamps.
        paint.face(
            SIMD3(-2.05, 2.7, -2.1), SIMD3(2.05, 2.7, -2.1),
            SIMD3(2.05, 2.7, Double(end)), SIMD3(-2.05, 2.7, Double(end)),
            color: rgb(0x4A4E56)
        )
        for x: Float in [-0.85, 0.85] {
            metal.box(x, 2.63, 0.6, 0.36, 0.06, 1.3, color: rgb(0x3A4048))
            glow.box(x, 2.595, 0.6, 0.29, 0.02, 1.2, color: rgb(0xFFF4E2))
        }

        // Rear wall assembled around two 1.35 x 1.30 m windows.
        paint.box(0, 0.425, -2.1, 4.1, 0.85, 0.07, color: wall)
        paint.box(0, 2.375, -2.1, 4.1, 0.45, 0.07, color: wall)
        paint.box(0, 1.5, -2.1, 0.34, 1.3, 0.07, color: wall)
        for side: Float in [-1, 1] {
            let x = side * 0.845
            paint.box(side * 1.785, 1.5, -2.1, 0.53, 1.3, 0.07, color: wall)
            glow.box(x, 1.5, -2.115, 1.29, 1.22, 0.025, color: rgb(0xA7C7DA))
            for dy: Float in [-0.65, 0.65] {
                metal.box(x, 1.5 + dy, -2.032, 1.35, 0.06, 0.06, color: frame)
            }
            for dx: Float in [-0.645, 0.645] {
                metal.box(x + dx, 1.5, -2.03, 0.045, 1.3, 0.06, color: frame)
            }
        }
        paint.box(0, 0.79, -1.99, 3.28, 0.06, 0.14, color: rgb(0x726452))

        // Open wooden door, entrance piers, breaker, and one-sided hall backdrop.
        for side: Float in [-1, 1] {
            paint.box(side * 1.6, 1.3, end - 0.07, 0.9, 2.6, 0.10, color: wall)
            metal.box(side * 0.84, 1.2, end - 0.07, 0.06, 2.4, 0.08, color: rgb(0xB4A697))
        }
        metal.box(0, 2.36, end - 0.07, 1.74, 0.08, 0.10, color: rgb(0xB4A697))
        paint.box(-1.38, 1.15, end + 0.40, 1.12, 2.26, 0.06, color: rgb(0x806044))
        paint.face(
            SIMD3(1.05, 0.0, Double(end) + 0.95), SIMD3(-1.05, 0.0, Double(end) + 0.95),
            SIMD3(-1.05, 2.6, Double(end) + 0.95), SIMD3(1.05, 2.6, Double(end) + 0.95),
            color: rgb(0xD9D6CF)
        )
        paint.face(
            SIMD3(0.45, 0.0, Double(end) + 0.91), SIMD3(-0.45, 0.0, Double(end) + 0.91),
            SIMD3(-0.45, 2.2, Double(end) + 0.91), SIMD3(0.45, 2.2, Double(end) + 0.91),
            color: rgb(0x775A3D)
        )
        glow.box(0, 0.011, end - 0.12, 2.6, 0.012, 0.08, color: rgb(0x22C55E))
        paint.box(1.62, 1.5, 3.95, 0.56, 0.24, 0.10, color: rgb(0xB4BAC2))
        for i in 0...4 {
            metal.box(1.42 + Float(i) * 0.1, 1.5, 3.88, 0.055, 0.10, 0.035, color: rgb(0x252C32))
        }

        // Entrance water boiler (no corner sink or drip tray).
        paint.box(-1.55, 0.76, 4.02, 0.42, 1.52, 0.38, color: rgb(0x252B32))
        glow.box(-1.33, 1.42, 4.02, 0.02, 0.13, 0.23, color: rgb(0x84C1D7))
        paint.box(-1.325, 1.2, 4.02, 0.025, 0.16, 0.15, color: rgb(0x536270))
        paint.box(-1.325, 0.69, 4.02, 0.025, 0.42, 0.29, color: rgb(0x11171D))
        metal.box(-1.295, 0.89, 4.02, 0.12, 0.027, 0.035, color: rgb(0xB7BEC5))
        metal.box(-1.29, 0.43, 4.02, 0.14, 0.035, 0.32, color: rgb(0x9DA6B0))

        // Spare wall faucet body (lever animates separately).
        let spareTap = MeshBuilder()
        spareTap.spareFaucet(y: 1.08)
        metal.append(spareTap.build(), slot: RoomSlot(slot: "spare-tap", x: RoomUtilityLayout.faucetWallX, z: RoomUtilityLayout.faucetZ, yaw: .pi / 2))

        // Entrance waste bin.
        metal.cylinder(-1.02, 0.17, 3.66, radius: 0.13, depth: 0.34, color: rgb(0x37414A), axisZ: false, segments: 16)

        // Two usage notice boards above the left-bank dosing boxes (>= 13.5 cm clearance).
        for z: Float in [0.32, 0.84] {
            metal.box(-1.99, RoomUtilityLayout.noticeCenterY, z, 0.035, RoomUtilityLayout.noticeHeight, 0.46, color: rgb(0x3A2F22))
            paint.box(-1.964, RoomUtilityLayout.noticeCenterY, z, 0.012, 0.50, 0.42, color: rgb(0xF2EDE0))
            paint.box(-1.952, 2.20, z, 0.008, 0.032, 0.28, color: rgb(0x8A4B1F))
            for line in 0...4 {
                metal.box(-1.952, 2.10 - Float(line) * 0.067, z, 0.008, 0.009, 0.30 - Float(line) * 0.018, color: rgb(0x66717A))
            }
        }

        // Entrance wire shoe rack & shoes.
        for x: Float in [1.36, 1.88] {
            for z: Float in [3.56, 3.88] {
                metal.box(x, 0.39, z, 0.025, 0.78, 0.025, color: pipe)
            }
        }
        for y: Float in [0.13, 0.39, 0.65] {
            for i in 0...4 {
                metal.box(1.62, y, 3.56 + Float(i) * 0.08, 0.55, 0.016, 0.018, color: pipe)
            }
        }
        for i in 0...3 {
            paint.ellipsoid(
                1.44 + Float(i % 2) * 0.24, 0.19 + Float(i / 2) * 0.26, 3.70,
                rx: 0.085, ry: 0.045, rz: 0.14,
                color: rgb(i % 2 == 0 ? 0xC9C5B8 : 0x4C5966)
            )
        }

        return [.paint: paint.build(), .metal: metal.build(), .glow: glow.build()]
    }

    public static func liuyuanEnvironment() -> [RoomMaterialKind: MeshData] {
        let paint = MeshBuilder()
        let metal = MeshBuilder()
        let glow = MeshBuilder()
        let wall = rgb(0xBCAC88)
        let floor = rgb(0xAC966E)
        let grout = rgb(0x786949)
        let wallGrout = rgb(0x8C8068)
        let frame = rgb(0x101418)
        let width: Float = 3.44
        let depth: Float = 5.94
        let back = RoomUtilityLayout.liuyuanRearWall
        let entrance = back + depth
        let center = back + depth / 2.0

        paint.box(0, -0.053, center, width, 0.10, depth, color: floor)
        for column in -3...3 {
            paint.box(Float(column) * 0.45, -0.001, center, 0.007, 0.005, depth, color: grout)
        }
        for row in 1...13 {
            paint.box(0, 0.001, back + Float(row) * 0.45, width, 0.004, 0.007, color: grout)
        }

        for side: Float in [-1, 1] {
            let x = side * width / 2.0
            let corners = [
                SIMD3<Double>(Double(x), 0.0, Double(back)),
                SIMD3<Double>(Double(x), 0.0, Double(entrance)),
                SIMD3<Double>(Double(x), 2.56, Double(entrance)),
                SIMD3<Double>(Double(x), 2.56, Double(back)),
            ]
            let faces = side < 0 ? Array(corners.reversed()) : corners
            paint.face(faces[0], faces[1], faces[2], faces[3], color: wall)
            for row in 1...5 {
                paint.box(x - side * 0.008, 0.43 * Float(row), center, 0.005, 0.006, depth, color: wallGrout)
            }
            for col in 1...10 {
                paint.box(x - side * 0.009, 1.28, back + 0.55 * Float(col), 0.005, 2.56, 0.006, color: wallGrout)
            }
            paint.box(x - side * 0.016, 0.076, center, 0.027, 0.15, depth, color: rgb(0xBAAF9D))
        }

        paint.face(
            SIMD3(-1.72, 2.59, Double(back)), SIMD3(1.72, 2.59, Double(back)),
            SIMD3(1.72, 2.59, Double(entrance)), SIMD3(-1.72, 2.59, Double(entrance)),
            color: rgb(0x4A4E56)
        )
        for z: Float in [0.14, 2.13] {
            paint.box(0.14, 2.545, z, 0.56, 0.05, 0.39, color: rgb(0x3A4048))
            glow.box(0.14, 2.515, z, 0.47, 0.015, 0.30, color: rgb(0xFFF4E2))
        }

        let winCenter = RoomUtilityLayout.liuyuanWindowCenter
        let winWidth = RoomUtilityLayout.liuyuanWindowWidth
        let sill = RoomUtilityLayout.liuyuanWindowSill
        let top = RoomUtilityLayout.liuyuanWindowTop
        let mid = (sill + top) / 2.0
        let winLeft = winCenter - winWidth / 2.0
        let winRight = winCenter + winWidth / 2.0

        paint.box(0, sill / 2.0, back, width, sill, 0.09, color: wall)
        paint.box(0, (top + 2.56) / 2.0, back, width, 2.56 - top, 0.09, color: wall)
        paint.box((winLeft - width / 2.0) / 2.0, mid, back, winLeft + width / 2.0, top - sill, 0.09, color: wall)
        paint.box((winRight + width / 2.0) / 2.0, mid, back, width / 2.0 - winRight, top - sill, 0.09, color: wall)
        paint.box(winCenter, sill - 0.014, back + 0.06, 1.37, 0.06, 0.19, color: rgb(0xD5CDBD))
        glow.box(winCenter, mid, back - 0.018, winWidth - 0.03, top - sill - 0.04, 0.018, color: rgb(0xB7D3D4))
        for offset: Float in [-0.38, 0.12, 0.42] {
            glow.box(winCenter + offset, mid - 0.21, back - 0.002, 0.18, 0.39, 0.009, color: rgb(0x9CBEB2))
        }
        for x in [winLeft, winRight] {
            metal.box(x, mid, back + 0.04, 0.061, top - sill, 0.055, color: frame)
        }
        for y in [sill, top] {
            metal.box(winCenter, y, back + 0.04, winWidth + 0.05, 0.046, 0.055, color: frame)
        }

        for (z, heading): (Float, UInt32) in [(0.24, 0x71647C), (-0.28, 0x9B744B)] {
            paint.box(-1.692, 2.025, z, 0.025, 0.49, 0.43, color: rgb(0x8D8274))
            paint.box(-1.676, 2.025, z, 0.009, 0.445, 0.382, color: rgb(0xECE5D8))
            paint.box(-1.668, 2.17, z, 0.005, 0.043, 0.275, color: rgb(heading))
            for line in 0...4 {
                paint.box(-1.668, 2.09 - Float(line) * 0.054, z, 0.005, 0.009, 0.27 - Float(line) * 0.016, color: rgb(0xA29A8D))
            }
        }

        return [.paint: paint.build(), .metal: metal.build(), .glow: glow.build()]
    }

    public static func machineBodies(slots: [RoomSlot] = RoomLayout.guiyuanSlots) -> [RoomMaterialKind: MeshData] {
        let paint = MeshBuilder()
        let metal = MeshBuilder()
        let steel = MeshBuilder()
        let drums = MeshBuilder(textured: true)

        for slot in slots {
            let body = MeshBuilder()
            let detail = MeshBuilder()
            let paddles = MeshBuilder()
            let height = slot.cabinetHeight
            let radius = slot.portholeRadius
            // Android v0.1.12 user-approved light enamel palette.
            let enamel = rgb(slot.isDryer ? 0xE1E4E3 : 0xF0F2F0)

            body.beveledBox(0, height / 2.0 + 0.025, 0, 0.68, height - 0.05, 0.65, 0.018, color: enamel, front: false)
            body.beveledBox(0, height + 0.006, -0.005, 0.69, 0.045, 0.67, 0.012, color: rgb(0xF5F6F3))
            body.panelWithHole(left: -0.336, right: 0.336, bottom: 0.052, top: height - 0.006, x: 0, y: 0.53, radius: radius + 0.019, z: 0.325, color: enamel)
            body.beveledBox(0, 0.105, 0.326, 0.63, 0.13, 0.035, 0.008, color: rgb(0xE1E5E4))
            body.beveledBox(0, height - 0.102, 0.327, 0.635, 0.154, 0.045, 0.009, color: rgb(slot.isDryer ? 0xBFC8CB : 0xE5E9E8))

            // Controls: detergent drawer, rotary dial, recessed display, start button.
            body.beveledBox(-0.218, height - 0.102, 0.356, 0.155, 0.066, 0.019, 0.005, color: rgb(0xC9D0D1))
            body.box(-0.218, height - 0.105, 0.369, 0.123, 0.004, 0.006, color: rgb(0x74838B))
            detail.cylinder(-0.045, height - 0.102, 0.364, radius: 0.044, depth: 0.031, color: rgb(0xAEBAC1), segments: 24)
            body.cylinder(-0.045, height - 0.102, 0.383, radius: 0.034, depth: 0.007, color: rgb(0xE4E8E7), segments: 24)
            body.box(-0.045, height - 0.077, 0.389, 0.004, 0.014, 0.006, color: rgb(0x44515C))
            body.beveledBox(0.123, height - 0.101, 0.356, 0.191, 0.072, 0.017, 0.005, color: rgb(0x182A34))
            body.cylinder(0.267, height - 0.101, 0.361, radius: 0.021, depth: 0.018, color: rgb(0x697C85), segments: 16)

            // Recessed perforated stainless drum + sealing rubber boot + 3 rounded-trapezoid lifters.
            let drum = MeshBuilder(textured: true)
            drum.drumInterior(radius: radius)
            drums.append(drum.build(), slot: slot)

            body.tube(0, 0.53, 0.313, radius: radius - 0.007, depth: 0.035, color: rgb(0x28343B), segments: 48)
            body.annulus(0, 0.53, 0.329, inner: radius - 0.010, outer: radius + 0.024, color: rgb(0x28343B), segments: 48)
            paddles.annulus(0, 0.53, 0.334, inner: radius + 0.004, outer: radius + 0.019, color: rgb(0x9AA7AD), segments: 48)

            let wall = Double(radius - 0.006)
            for blade in 0..<3 {
                let a = (Double(blade) + 0.25) * .pi * 2.0 / 3.0
                paddles.drumPaddle(center: SIMD3(cos(a) * wall, 0.53 + sin(a) * wall, 0.21), angle: a, color: rgb(0xA1B0B7))
            }

            // Plinth, feet, washer filter cap / dryer lint louver.
            body.box(0, 0.037, 0.015, 0.59, 0.035, 0.57, color: rgb(0x26363E))
            for dx: Float in [-0.26, 0.26] {
                for dz: Float in [-0.22, 0.22] {
                    detail.cylinder(dx, 0.026, dz, radius: 0.025, depth: 0.046, color: rgb(0x36434C), axisZ: false, segments: 8)
                }
            }
            if slot.isDryer {
                for row in 0...3 {
                    for col in 0...7 {
                        body.box(-0.245 + Float(col) * 0.07, 0.075 + Float(row) * 0.022, 0.349, 0.047, 0.005, 0.006, color: rgb(0x687C85))
                    }
                }
            } else {
                body.cylinder(0.231, 0.105, 0.349, radius: 0.037, depth: 0.008, color: rgb(0xAFBEC3), segments: 24)
                body.cylinder(0.231, 0.105, 0.356, radius: 0.028, depth: 0.006, color: enamel, segments: 24)
                body.box(-0.078, 0.105, 0.35, 0.28, 0.005, 0.005, color: rgb(0xBCC7C9))
            }

            // Static physical slot number decal merged into the enamel batch.
            body.append(RoomNumberPlate.mesh(for: slot), slot: RoomSlot(slot: "decal", x: 0, z: 0))

            // Rear splash-proof socket & cable (every machine); dosing & water valve (washers only).
            body.coveredSocket(0.29, 1.57, wallZ: -0.57)
            detail.wallCable(0.29, top: 1.509, wallZ: -0.525)
            if !slot.isDryer {
                body.beveledBox(0, RoomUtilityLayout.dosingCenterY, -0.53, 0.38, RoomUtilityLayout.dosingHeight, 0.14, 0.008, color: rgb(0x14181F))
                let bottleTop = RoomUtilityLayout.dosingCenterY - RoomUtilityLayout.dosingHeight / 2.0
                for (bx, hex): (Float, UInt32) in [(-0.078, 0x3F8FD2), (0.078, 0x3FAE86)] {
                    body.beveledBox(bx, bottleTop - 0.15, -0.53, 0.145, 0.30, 0.15, 0.012, color: rgb(hex))
                    body.box(bx, bottleTop - 0.022, -0.53, 0.085, 0.045, 0.085, color: rgb(0xE8EEF5))
                    body.box(bx, bottleTop - 0.15, -0.449, 0.092, 0.075, 0.006, color: rgb(0xE5EEF0))
                }
                body.box(0.12, 1.55, -0.454, 0.018, 0.018, 0.008, color: rgb(0x4ADE80))
                detail.box(0, bottleTop - 0.312, -0.53, 0.33, 0.018, 0.20, color: rgb(0x8B98A6))
                detail.washerValve(-0.29, 1.43, wallZ: -0.575)
                detail.hoseToCabinet(-0.29, top: 1.354, wallZ: -0.475, color: rgb(0x386B85))
                detail.hoseToCabinet(0.115, top: bottleTop - 0.30, wallZ: -0.51, color: rgb(0x7CA0A4))
            } else {
                for i in 0...4 {
                    detail.box(-0.14 + Float(i) * 0.07, height + 0.048, -0.13, 0.025, 0.012, 0.20, color: rgb(0x6D7A83))
                }
                detail.box(0, 0.55, -0.42, 0.07, 0.7, 0.07, color: rgb(0x8694A1))
            }

            paint.append(body.build(), slot: slot)
            metal.append(detail.build(), slot: slot)
            steel.append(paddles.build(), slot: slot)
        }

        return [.enamel: paint.build(), .metal: metal.build(), .steel: steel.build(), .drum: drums.build()]
    }

    public static func statusHex(for state: RoomMachineState) -> UInt32 {
        switch state {
        case .idle: return 0x22C55E
        case .running: return 0xF59E0B
        case .finishing: return 0xE2BD68
        case .review, .awaitingPickup: return 0xF97316
        case .fault: return 0xEF4444
        case .unknown: return 0x6B7280
        }
    }

    /// Status indicator lives strictly on the porthole outer ring (hinge-local coordinates).
    /// No top light strip and no fault red X.
    public static func statusRing(for slot: RoomSlot, state: RoomMachineState) -> MeshData {
        let radius = slot.portholeRadius
        let builder = MeshBuilder()
        builder.annulus(radius * 0.95, 0, 0.028, inner: radius + 0.008, outer: radius + 0.022, color: rgb(statusHex(for: state)), segments: 48)
        return builder.build()
    }

    public static func garments(slotIndex: Int = 0) -> MeshData {
        _ = slotIndex
        return cachedGarmentPile
    }

    private static func buildGarments() -> MeshData {
        let shirt: [(Float, Float)] = [
            (-0.24, 0.53), (-0.45, 0.48), (-0.58, 0.39), (-0.75, 0.16), (-0.77, 0.09),
            (-0.58, -0.035), (-0.53, -0.025), (-0.38, 0.12), (-0.36, -0.19), (-0.41, -0.46), (-0.38, -0.51),
            (-0.13, -0.535), (0.14, -0.50), (0.38, -0.52), (0.42, -0.47), (0.38, -0.19), (0.39, 0.16),
            (0.54, 0.004), (0.61, 0.011), (0.76, 0.15), (0.72, 0.21), (0.56, 0.42), (0.40, 0.48), (0.24, 0.53),
            (0.19, 0.43), (0.11, 0.38), (0.0, 0.36), (-0.11, 0.38), (-0.19, 0.43),
        ]
        let trousers: [(Float, Float)] = [
            (-0.37, 0.51), (-0.41, 0.26), (-0.43, -0.19), (-0.40, -0.49),
            (-0.35, -0.53), (-0.13, -0.55), (-0.09, -0.49), (-0.05, -0.21), (0.0, 0.048), (0.055, -0.20),
            (0.13, -0.51), (0.19, -0.54), (0.40, -0.50), (0.43, -0.46), (0.40, -0.14), (0.39, 0.23), (0.38, 0.51),
        ]

        func mix(_ a: (Float, Float), _ b: (Float, Float), _ t: Float) -> (Float, Float) {
            (a.0 * (1 - t) + b.0 * t, a.1 * (1 - t) + b.1 * t)
        }

        func easedOutline(_ points: [(Float, Float)]) -> [(Float, Float)] {
            var out: [(Float, Float)] = []
            out.reserveCapacity(points.count * 3)
            for idx in 0..<points.count {
                let corner = points[idx]
                let before = points[(idx + points.count - 1) % points.count]
                let after = points[(idx + 1) % points.count]
                let entry = mix(corner, before, 0.19)
                let exit = mix(corner, after, 0.19)
                out.append(entry)
                out.append(mix(mix(entry, corner, 0.5), mix(corner, exit, 0.5), 0.5))
                out.append(exit)
            }
            return out
        }

        let shirtCut = easedOutline(shirt)
        let trouserCut = easedOutline(trousers)
        let pile = MeshBuilder()

        func addPiece(
            outline: [(Float, Float)], isShirt: Bool, hex: UInt32,
            x: Float, y: Float, z: Float, sx: Float, sy: Float, sz: Float, angle: Float
        ) {
            let flatBuilder = MeshBuilder()
            flatBuilder.polygon(outline, z: 0, color: rgb(hex))
            let flat = flatBuilder.build()
            let tint = rgb(hex)
            let ca = cos(angle)
            let sa = sin(angle)

            func point(_ at: (Float, Float), lift: Float = 0) -> SIMD3<Double> {
                let (ox, oy) = at
                let px = ox * sx
                let py = oy * sy
                let fold = 0.044 * sin(ox * 5 + oy * 1.6)
                    + 0.030 * sin(oy * 6 - ox * 4)
                    + 0.010 * cos(ox * 12 + oy * 5)
                    + 0.018 * (1 - ox * ox - oy * oy)
                return SIMD3(
                    Double(x + px * ca - py * sa),
                    Double(y + px * sa + py * ca),
                    Double(z + fold * sz + lift)
                )
            }

            func outlinePt(_ idx: Int) -> (Float, Float) {
                (flat.positions[idx * 3], flat.positions[idx * 3 + 1])
            }
            func mid(_ a: (Float, Float), _ b: (Float, Float)) -> (Float, Float) {
                ((a.0 + b.0) / 2, (a.1 + b.1) / 2)
            }

            func foldTri(_ a: (Float, Float), _ b: (Float, Float), _ c: (Float, Float)) {
                func surface(_ at: (Float, Float)) -> SurfaceVertex {
                    let (ox, oy) = at
                    let along = point((ox + 0.001, oy)) - point((ox - 0.001, oy))
                    let across = point((ox, oy + 0.001)) - point((ox, oy - 0.001))
                    let shade: Float = 0.92 + 0.063 * cos(ox * 7 + oy * 1.4) + 0.023 * cos(oy * 8 - ox * 3)
                    return SurfaceVertex(
                        point: point(at),
                        normal: roomNormalized(simd_cross(along, across)),
                        color: SIMD4(tint.x * shade, tint.y * shade, tint.z * shade, 1)
                    )
                }
                pile.smoothTriangle(surface(a), surface(b), surface(c))
            }

            for i in stride(from: 0, to: flat.indices.count, by: 3) {
                let a = outlinePt(Int(flat.indices[i]))
                let b = outlinePt(Int(flat.indices[i + 1]))
                let c = outlinePt(Int(flat.indices[i + 2]))
                let ab = mid(a, b)
                let bc = mid(b, c)
                let caPt = mid(c, a)
                foldTri(a, ab, caPt)
                foldTri(ab, b, bc)
                foldTri(caPt, bc, c)
                foldTri(ab, bc, caPt)
            }

            let stitch = SIMD4<Float>(tint.x * 0.76, tint.y * 0.76, tint.z * 0.76, 1)
            let seams: [[(Float, Float)]] = isShirt ? [
                [(-0.215, 0.468), (-0.16, 0.389), (-0.08, 0.355), (0.0, 0.344), (0.08, 0.355), (0.16, 0.389), (0.215, 0.468)],
                [(-0.36, -0.47), (-0.12, -0.491), (0.15, -0.46), (0.37, -0.477)],
                [(-0.72, 0.119), (-0.60, 0.037), (-0.56, 0.029)],
                [(0.55, 0.062), (0.60, 0.069), (0.70, 0.155)],
            ] : [
                [(-0.35, 0.461), (-0.05, 0.453), (0.35, 0.461)],
                [(-0.025, 0.435), (-0.037, 0.313), (-0.021, 0.242)],
            ]
            for seam in seams {
                for j in 0..<(seam.count - 1) {
                    let a = seam[j]
                    let b = seam[j + 1]
                    let ap = (a.0, a.1 + 0.013)
                    let bp = (b.0, b.1 + 0.013)
                    pile.face(point(a, lift: 0.011), point(b, lift: 0.011), point(bp, lift: 0.011), point(ap, lift: 0.011), color: stitch)
                }
            }
        }

        addPiece(outline: trouserCut, isShirt: false, hex: 0x537BA6, x: -0.31, y: -0.31, z: -0.035, sx: 0.7, sy: 0.85, sz: 0.65, angle: -0.35)
        addPiece(outline: shirtCut, isShirt: true, hex: 0xC68A7E, x: 0.4, y: -0.1, z: -0.018, sx: 0.6, sy: 0.7, sz: 0.7, angle: 0.45)
        addPiece(outline: shirtCut, isShirt: true, hex: 0xF0EEE4, x: 0.0, y: 0.12, z: 0.045, sx: 1.05, sy: 1.05, sz: 0.75, angle: -0.12)
        return pile.build()
    }

    /// Vertices relative to the door hinge; opening only updates the door model matrix.
    public static func door(for slot: RoomSlot) -> MeshData {
        let radius = slot.portholeRadius
        let x = radius * 0.95
        let b = MeshBuilder()
        b.torus(x, 0, 0, radius: radius + 0.012, tube: 0.027, color: rgb(0xC0CBD1))
        b.annulus(x, 0, 0.028, inner: radius - 0.028, outer: radius + 0.006, color: rgb(0x233740), segments: 40)
        b.torusArc(x, 0, 0.031, radius: radius - 0.025, tube: 0.009, start: 0, end: Float.pi * 2, color: rgb(0x596E79), segments: 40)
        b.beveledBox(x + radius + 0.012, 0, 0.024, 0.043, 0.112, 0.052, 0.008, color: rgb(0x354C59))
        b.box(-0.017, -0.052, -0.006, 0.028, 0.055, 0.049, color: rgb(0x8C9EA6))
        b.box(-0.017, 0.052, -0.006, 0.028, 0.055, 0.049, color: rgb(0x8C9EA6))
        return b.build()
    }

    public static func doorGlass(for slot: RoomSlot) -> MeshData {
        let radius = slot.portholeRadius
        let b = MeshBuilder()
        b.glassDome(x: radius * 0.95, radius: radius - 0.026)
        return b.build()
    }

    public static func queueBuckets(for slot: RoomSlot, count: Int) -> MeshData {
        let clamped = min(max(count, 0), 3)
        guard clamped > 0 else { return MeshBuilder().build() }
        let bucketColors: [UInt32] = [0x3F8FD2, 0xD26A8A, 0x4FAE86]
        let local = MeshBuilder()
        for i in 0..<clamped {
            let x: Float = -0.28 + Float(i) * 0.24
            local.cylinder(x, 0.055, 0.62, radius: 0.085, depth: 0.11, color: rgb(bucketColors[i]), axisZ: false, segments: 14)
            local.cylinder(x, 0.11, 0.62, radius: 0.087, depth: 0.008, color: rgb(0xE8EDF3), axisZ: false, segments: 20)
            local.ellipsoid(x, 0.12, 0.62, rx: 0.067, ry: 0.028, rz: 0.08, color: rgb(i % 2 == 0 ? 0xE6E2D9 : 0x859CAE))
        }
        let world = MeshBuilder()
        world.append(local.build(), slot: slot)
        return world.build()
    }

    public static func water(for slot: RoomSlot) -> MeshData {
        let radius: Float = 0.205 * 0.82
        let outline: [(Float, Float)] = (0...20).map { i in
            let angle = Double.pi + Double(i) * Double.pi / 20.0
            return (Float(cos(angle)) * radius, 0.53 + Float(sin(angle)) * radius)
        }
        let local = MeshBuilder()
        local.polygon(outline, z: 0.204, color: rgb(0x4E8EA4))
        let world = MeshBuilder()
        world.append(local.build(), slot: slot)
        return world.build()
    }

    public static func windowSash(for window: RoomWindow) -> MeshData {
        let dir = window.direction
        let w = window.width
        let halfH = window.height / 2.0
        let x = dir * w / 2.0
        let b = MeshBuilder()
        for y in [-halfH, halfH] {
            b.box(x, y, 0, w, 0.035, 0.035, color: rgb(0x272F36))
        }
        for dx in [Float(0), dir * w] {
            b.box(dx, 0, 0, 0.028, window.height, 0.035, color: rgb(0x272F36))
        }
        b.box(window.handleX, 0, 0.035, 0.025, 0.15, 0.03, color: rgb(0xD5DEE8))
        b.box(x, 0.15, -0.012, w - 0.05, 0.012, 0.012, color: rgb(0xA7C7DA))
        return b.build()
    }

    public static func windowPane(for window: RoomWindow) -> MeshData {
        let near = Double(window.direction * 0.014)
        let far = Double(window.direction * (window.width - 0.014))
        let bottom = -Double(window.height) / 2.0 + 0.017
        let top = -bottom
        let left = min(near, far)
        let right = max(near, far)
        let b = MeshBuilder()
        b.face(SIMD3(left, bottom, 0), SIMD3(right, bottom, 0), SIMD3(right, top, 0), SIMD3(left, top, 0), color: rgb(0xB3CDD1))
        return b.build()
    }

    public static func faucetWater() -> MeshData {
        let b = MeshBuilder()
        b.cylinder(0, -0.508, 0, radius: 0.009, depth: 1.018, color: rgb(0x9EC9D4), axisZ: false, segments: 8)
        return b.build()
    }

    public static func faucetSplash() -> MeshData {
        let b = MeshBuilder()
        b.cylinder(0, 0.019, 0, radius: 0.063, depth: 0.004, color: rgb(0x83AFBF), axisZ: false, segments: 14)
        return b.build()
    }

    public static func faucetHandle() -> MeshData {
        let b = MeshBuilder()
        b.cylinder(0, 0.015, 0, radius: 0.016, depth: 0.022, color: rgb(0x68777F), axisZ: false, segments: 12)
        b.beveledBox(0.013, 0.025, 0, 0.058, 0.012, 0.019, 0.005, color: rgb(0x427A96))
        return b.build()
    }
}
