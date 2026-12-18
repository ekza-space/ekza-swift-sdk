/// A location is independent of the renderer and the avatar rig. Coordinates
/// are metres, with the performer at the origin and the camera on the +Z side.
public enum MirrorLocation: String, CaseIterable, Codable, Sendable {
    case green, forest, city, loft

    public var set: MirrorSet {
        switch self {
        case .green: MirrorSet(sky: 0x216147, parts: [])
        case .forest: .forest
        case .city: .city
        case .loft: .loft
        }
    }
}

public struct MirrorSet: Sendable {
    public let sky: UInt32
    public let parts: [MirrorPart]
}

public struct MirrorPart: Sendable {
    public enum Kind: String, Codable, Sendable { case box, sphere, cylinder, cone, torus }
    public let kind: Kind
    public let position: SIMD3<Float>
    public let size: SIMD3<Float>       // Full extents, centred pivot, cones point up.
    public let rotation: SIMD3<Float>   // Radians, composed qX * qY * qZ.
    public let color: UInt32            // 0xRRGGBB in sRGB.
    public let unlit: Bool
}

private struct SetBuilder {
    typealias Point = SIMD3<Float>
    private(set) var parts: [MirrorPart] = []

    mutating func add(
        _ kind: MirrorPart.Kind, _ color: UInt32, _ position: Point, _ size: Point,
        rotation: Point = .zero, unlit: Bool = false
    ) {
        parts.append(MirrorPart(kind: kind, position: position, size: size, rotation: rotation,
                                color: color, unlit: unlit))
    }

    /// Distant silhouettes keep their colours in both renderers. Offset the
    /// bands in depth to avoid coplanar seams on devices with a short Z buffer.
    mutating func skyBands(_ colors: [UInt32], step: Float) {
        for (i, color) in colors.enumerated() {
            let height = -3 + (Float(i) + 0.5) * step
            add(.box, color, [0, height, -30 - Float(i) * 0.035], [58, step + 0.01, 0.02], unlit: true)
        }
    }

    mutating func pine(x: Float, y: Float, z: Float, height h: Float, distant: Bool) {
        let canopy: [UInt32] = distant ? [0x286565, 0x357774, 0x448981] : [0x0E3F41, 0x135A50, 0x237962]
        add(.cylinder, 0x683F37, [x, y + h * 0.18, z], [h * 0.047, h * 0.36, h * 0.047])
        for (i, color) in canopy.enumerated() {
            let width = h * (0.39 - Float(i) * 0.071)
            let base = y + h * (0.16 + Float(i) * 0.22)
            add(.cone, color, [x, base + h * 0.2, z], [width, h * 0.4, width], unlit: distant)
        }
    }
}

extension MirrorSet {
    /// A cedar jetty in the foreground, an inlet and layered alpine ridges.
    fileprivate static let forest: Self = {
        var b = SetBuilder()
        b.skyBands([0xFFE7BA, 0xFFEBBE, 0xFFF0CE, 0xF3F0D4, 0xDFEEDB, 0xC6EBDE,
                    0xAFE7E1, 0x9DE2E1, 0x91DCE0, 0x85D6DF], step: 1.45)
        b.add(.sphere, 0xFFF7CF, [2.7, 8.35, -23], [3.6, 3.6, 0.56], unlit: true)
        b.add(.sphere, 0xFFF9E5, [-3.6, 6.88, -21], [5.3, 0.17, 0.7], unlit: true)
        b.add(.sphere, 0xFFF9E5, [-2.75, 7.12, -21.2], [2.35, 0.13, 0.4], unlit: true)
        b.add(.sphere, 0xFFFAE5, [3.25, 5.78, -19.7], [4.3, 0.15, 0.7], unlit: true)

        // Broad elliptical cones, with the snowy tips following the same slope.
        let peaks: [(Float, Float, Float, Float, UInt32)] = [
            (-8.6, -18, 5.3, 13, 0x99BFCE), (0.4, -17.4, 4.7, 11.2, 0x9ABFD1),
            (5.5, -16.8, 5.35, 12.2, 0x9DBDCF), (-1.8, -14.5, 5.65, 9.2, 0x789EBC),
            (2.05, -13.5, 3.85, 8.8, 0x7EAEC3), (-4.85, -12.1, 3.65, 7.8, 0x628EA3)
        ]
        for (x, z, h, width, color) in peaks {
            b.add(.cone, color, [x, h / 2 - 0.4, z], [width, h, 2.8], unlit: true)
            b.add(.cone, 0xF6F7EC, [x, h * 0.9 - 0.39, z], [width * 0.21, h * 0.2, 0.6], unlit: true)
        }
        b.add(.sphere, 0x497F8B, [-4.9, -0.3, -10], [12, 5.45, 3.1], unlit: true)
        b.add(.sphere, 0x579293, [4.3, -0.45, -9.3], [11.5, 5.2, 3.1], unlit: true)
        b.add(.sphere, 0x2C6461, [0, -0.42, -7.9], [22, 1.55, 2.1], unlit: true)
        let ridge: [Float] = [2.3, 1.65, 1.9, 1.1, 1.44, 0.82, 0.72, 1.14, 0.95, 1.45, 1.98, 1.4, 2.3]
        for (i, height) in ridge.enumerated() {
            let x = Float(i - 6) * 0.58
            let z: Float = i.isMultiple(of: 2) ? -7.4 : -7.86
            b.pine(x: x, y: 0.13, z: z, height: height, distant: true)
        }

        // Lake and thin, broken shafts of reflected light beneath the sun.
        b.add(.box, 0x38ADAD, [0, -0.35, -5.5], [30, 0.14, 17], unlit: true)
        let ripples: [SIMD3<Float>] = [
            [-0.45, -6.7, 3.1], [1.12, -6.25, 0.87], [0.79, -5.93, 0.44], [0.85, -5.43, 1.1],
            [-0.78, -4.98, 1], [0.98, -4.6, 0.62], [0.75, -4.25, 0.42], [-0.33, -3.83, 0.67],
            [0.58, -3.41, 0.58], [0.79, -3.05, 0.26], [-0.85, -2.94, 0.8], [0.65, -2.52, 0.4],
            [-0.38, -1.98, 0.37], [0.33, -1.74, 0.34]
        ]
        for r in ripples {
            b.add(.box, r.x > 0 ? 0xFFEBB0 : 0x8CE0CC, [r.x, -0.277, r.y], [r.z, 0.004, 0.052], unlit: true)
        }

        for side: Float in [-1, 1] {
            b.add(.sphere, 0x43765C, [side * 3.05, -0.38, -3.1], [3.9, 1.37, 5.55])
            b.pine(x: side * 1.78, y: 0.12, z: -4.18, height: side < 0 ? 2.92 : 2.26, distant: false)
            b.pine(x: side * 1.44, y: 0.06, z: -2.85, height: side < 0 ? 3.7 : 3, distant: false)
            b.pine(x: side * 1.16, y: -0.23, z: -1.83, height: side < 0 ? 1.95 : 1.46, distant: false)
            b.add(.sphere, 0x4A7375, [side * 1.12, -0.17, -2.25], [0.61, 0.45, 0.83])
            b.add(.sphere, 0x76968A, [side * 0.93, -0.24, -2.1], [0.38, 0.27, 0.44])
            b.add(.sphere, 0x92AC59, [side * 1.28, 0.09, -2.62], [0.57, 0.44, 0.64])
        }

        b.add(.box, 0x654433, [0, -0.17, 1.45], [4.2, 0.18, 5.5])
        let planks: [UInt32] = [0xBD8158, 0xD49663, 0xCC8E5D, 0xC68454, 0xDBA46B]
        for i in 0..<16 {
            b.add(.box, planks[i % planks.count], [0, -0.045, -1.15 + Float(i) * 0.34], [4.2, 0.09, 0.334])
        }
        for x: Float in [-1.09, 1.09] {
            b.add(.cylinder, 0x895133, [x, -0.06, -1.2], [0.135, 0.79, 0.135])
            b.add(.cylinder, 0xE7B36C, [x, 0.24, -1.2], [0.145, 0.048, 0.145])
        }
        return Self(sky: 0x7BCFDD, parts: b.parts)
    }()

    /// A tiled roof deck above a terraced skyline at sunset.
    fileprivate static let city: Self = {
        var b = SetBuilder()
        b.skyBands([0xFFD795, 0xFFCA89, 0xFFB77F, 0xFFA07B, 0xFF877A, 0xF67280,
                    0xDE6085, 0xC5598A, 0xA4548C, 0x8E508D, 0x784E90], step: 1.47)
        b.add(.sphere, 0xFFDE95, [-2.46, 7.2, -20], [4.12, 4.12, 0.55], unlit: true)
        b.add(.sphere, 0xFFBD86, [2.3, 6.08, -18.9], [4.15, 0.17, 0.8], unlit: true)
        b.add(.sphere, 0xFF9E83, [-2.9, 4.85, -17.4], [3.7, 0.11, 0.7], unlit: true)

        // Silhouettes in the distance. Reserve the gap at the centre for
        // the performer's face, even when they're framed slightly off axis.
        let distant: [Float] = [4.55, 3.5, 4.25, 3.58, 2.5, 3.05, 2.72, 2.6, 3.32, 4.1, 4.88, 3.25, 4.77]
        for (i, top) in distant.enumerated() {
            let x = Float(i - 6) * 0.89
            let z: Float = i.isMultiple(of: 2) ? -14.9 : -13.92
            b.add(.box, i.isMultiple(of: 2) ? 0xB05A79 : 0x974E77,
                  [x, top / 2 - 1, z], [0.93, top + 2, 0.85], unlit: true)
            if i.isMultiple(of: 3) {
                b.add(.box, 0xB05A79, [x, top + 0.09, z], [0.57, 0.18, 0.48], unlit: true)
            }
        }

        // Each block has a different roof profile, glazing and lit edge.
        let towers: [(Float, Float, Float, Float, UInt32)] = [
            (-3.16, -9.36, 0.88, 2.85, 0x543D6B), (-2.14, -8.26, 0.93, 3.52, 0x52335C),
            (-1.24, -9.11, 0.69, 2.31, 0x653764), (-0.45, -9.7, 0.94, 1.69, 0x71406E),
            (0.57, -8.7, 0.98, 2.19, 0x6A456F), (1.58, -8.9, 0.76, 3.83, 0x4A365E),
            (2.7, -8.2, 1.05, 3.05, 0x66416B)
        ]
        for (i, (x, z, width, top, color)) in towers.enumerated() {
            b.add(.box, color, [x, top / 2 - 1.5, z], [width, top + 3, 0.8], unlit: true)
            b.add(.box, 0xE77674, [x - width * 0.46, top / 2, z + 0.41],
                  [width * 0.08, top, 0.015], unlit: true)
            b.add(.box, color, [x, top + 0.08, z], [width * 0.72, 0.16, 0.54], unlit: true)
            for row in 0..<5 {
                let light: UInt32 = (i + row).isMultiple(of: 4) ? 0xFFD089 : 0xAB6283
                b.add(.box, light, [x + 0.025, top - Float(row) * 0.22 - 0.14, z + 0.419],
                      [width * 0.71, 0.055, 0.018], unlit: true)
            }
        }

        // Needle tower with a stepped crown, offset to the right of the sun.
        b.add(.box, 0x412C54, [1.58, 4.14, -8.9], [0.37, 0.44, 0.48], unlit: true)
        b.add(.box, 0xFFCC89, [1.58, 4.36, -8.9], [0.445, 0.048, 0.57], unlit: true)
        b.add(.cylinder, 0x492C56, [1.58, 4.78, -8.9], [0.057, 0.87, 0.057], unlit: true)
        b.add(.sphere, 0xFFDF97, [1.58, 5.22, -8.9], [0.105, 0.105, 0.105], unlit: true)

        let nearer: [Float] = [2.2, 1.6, 1.14, 0.98, 1.37, 2.19]
        for (i, top) in nearer.enumerated() {
            let x = Float(i) * 0.8 - 2
            let z: Float = i.isMultiple(of: 2) ? -4.45 : -5.36
            b.add(.box, 0x2E2449, [x, top / 2 - 1, z], [0.86, top + 2, 0.9], unlit: true)
            b.add(.box, 0x6E446E, [x, top - 0.115, z + 0.454], [0.76, 0.15, 0.01], unlit: true)
            for j in 0..<3 where !(i + j).isMultiple(of: 3) {
                let light: UInt32 = i.isMultiple(of: 2) ? 0xFFAC79 : 0xA19FED
                b.add(.box, light, [x + Float(j - 1) * 0.25, top - 0.116, z + 0.47],
                      [0.185, 0.093, 0.016], unlit: true)
            }
        }

        // Open parapet and runway beacons, low enough to leave the horizon clear.
        b.add(.box, 0x30253F, [0, 0.109, -1.89], [8, 0.22, 0.28])
        b.add(.box, 0xDB7163, [0, 0.231, -1.89], [8, 0.024, 0.305], unlit: true)
        for x: Float in [-1.19, -0.75, 0.75, 1.19] {
            b.add(.box, 0xFFBD77, [x, 0.12, -1.743], [0.16, 0.048, 0.018], unlit: true)
        }
        b.add(.box, 0x433852, [0, -0.1, 1.5], [8, 0.2, 7.1])
        for line in -2...2 {
            let i = Float(line)
            b.add(.box, 0x292841, [i * 0.79, 0.0002, 1.5], [0.009, 0.0006, 7], unlit: true)
            b.add(.box, 0x292841, [0, 0.0002, i * 0.79], [8, 0.0006, 0.009], unlit: true)
        }
        for x: Float in [-0.72, 0.72] {
            b.add(.box, 0xFF915F, [x, 0.0002, 0.02], [0.034, 0.001, 3.55], unlit: true)
        }
        return Self(sky: 0x724989, parts: b.parts)
    }()

    /// A midnight observatory. The broad bevelled frame and inset strip lights
    /// are real geometry, so both sides of the opening have depth on a pan.
    fileprivate static let loft: Self = {
        var b = SetBuilder()
        b.skyBands([0xC6789F, 0xA66FA7, 0x805EAD, 0x6756A9, 0x534E9E, 0x3A4389,
                    0x2B3777, 0x252F69, 0x20275A, 0x191F4C], step: 1.56)
        let stars: [SIMD2<Float>] = [
            [-4.2, 8.4], [-3.7, 7.8], [-2.4, 5.5], [-1.8, 8.7], [-1.2, 6.2],
            [-0.95, 5.1], [-0.65, 7.9], [-0.34, 6.6], [0.4, 4.8], [0.78, 7.7],
            [1.5, 8.15], [1.92, 4.1], [2.8, 8.24], [3.43, 4.37], [4.24, 5.63]
        ]
        for (i, star) in stars.enumerated() {
            let size: Float = i.isMultiple(of: 3) ? 0.076 : 0.043
            b.add(.box, 0xCCFFFF, [star.x, star.y, -20], [size, size, size], unlit: true)
        }
        b.add(.sphere, 0x80D5F0, [1.7, 5.65, -15.5], [2.52, 2.52, 2.52])
        // Incline the annulus in depth so it passes both in front of and
        // behind the planet as the camera moves.
        b.add(.torus, 0xDFC9FF, [1.7, 5.65, -15.5], [5.02, 5.02, 0.045],
              rotation: [1.63, 0.29, 0], unlit: true)
        for i in -4...4 {
            let x = Float(i) * 1.06
            let height: Float = i.isMultiple(of: 2) ? 2.13 : 2.69
            let depth: Float = i.isMultiple(of: 2) ? -9.8 : -10.85
            b.add(.cone, 0x4E447C, [x, 0.42, depth], [4.3, height, 1.72], unlit: true)
        }
        b.add(.box, 0x262442, [0, -0.41, -7.21], [24, 1.45, 8.5])

        // Graphite shell, recessed floor inlays, skylight and metallic sill.
        b.add(.box, 0x21233A, [0, -0.09, 1], [8, 0.18, 8])
        b.add(.box, 0x171A2E, [0, 3.12, 1], [8, 0.18, 8])
        b.add(.box, 0x34314B, [0, 0.22, -2.79], [8, 0.44, 0.5])
        b.add(.box, 0x181C33, [0, 0.46, -2.76], [8, 0.06, 0.65])
        b.add(.box, 0x9579EE, [0, 0.448, -2.426], [3.25, 0.019, 0.018], unlit: true)
        b.add(.box, 0x323851, [0, 2.94, -2.8], [8, 0.25, 0.46])
        b.add(.box, 0x84E8FF, [0, 2.829, -2.558], [2.03, 0.019, 0.028], unlit: true)
        for s: Float in [-1, 1] {
            b.add(.box, 0x202338, [s * 2.71, 1.53, -2.78], [2.52, 3.06, 0.48])
            b.add(.box, 0x383F58, [s * 1.43, 1.58, -2.69], [0.17, 2.44, 0.61])
            b.add(.box, 0x96F3FF, [s * 1.356, 1.58, -2.378], [0.026, 1.66, 0.022], unlit: true)
            for top: Float in [-1, 1] {
                let y: Float = top > 0 ? 2.658 : 0.643
                let tilt: SIMD3<Float> = [0, 0, -s * top * 0.7854]
                b.add(.box, 0x353C5B, [s * 1.23, y, -2.69], [0.69, 0.175, 0.6], rotation: tilt)
                b.add(.box, 0x80DBFF, [s * 1.185, y - top * 0.045, -2.376],
                      [0.495, 0.023, 0.021], rotation: tilt, unlit: true)
            }
            b.add(.box, 0x323854, [s * 0.71, 3.01, 0.24], [0.32, 0.084, 5.9])
            b.add(.box, 0xBCF4FF, [s * 0.71, 2.96, 0.24], [0.045, 0.019, 5.9], unlit: true)
            b.add(.box, 0x373C62, [s * 0.81, 0, 0.3], [0.24, 0.001, 5.58], unlit: true)
            b.add(.box, 0x91DFF6, [s * 0.69, 0, 0.3], [0.021, 0.0015, 5.58], unlit: true)
            b.add(.box, 0x282842, [s * 2.81, 1.5, 0.15], [0.21, 3.1, 5.45])
        }

        // A small modular sofa on the left, with a lamp and jade cushions.
        b.add(.box, 0x101226, [-1.36, 0.11, -1.8], [1.52, 0.22, 0.61])
        b.add(.box, 0x353E61, [-1.36, 0.47, -2.08], [1.63, 0.54, 0.16], rotation: [-0.16, 0, 0])
        for i in 0..<3 {
            let x = -0.814 - Float(i) * 0.55
            b.add(.box, 0x6570A0, [x, 0.288, -1.72], [0.536, 0.176, 0.65])
            b.add(.box, 0x53618D, [x, 0.57, -1.954], [0.536, 0.38, 0.14], rotation: [-0.14, 0, 0])
        }
        b.add(.box, 0x5FADAE, [-0.811, 0.542, -1.793], [0.31, 0.31, 0.115], rotation: [0, 0, 0.31])
        b.add(.box, 0xBC87A0, [-1.179, 0.51, -1.789], [0.331, 0.31, 0.115], rotation: [0, 0, -0.21])
        b.add(.cylinder, 0x484064, [-1.126, 2.562, -1.852], [0.016, 0.94, 0.016])
        b.add(.sphere, 0xFFD4A4, [-1.126, 2.02, -1.852], [0.259, 0.259, 0.259], unlit: true)
        b.add(.cylinder, 0xA16A68, [-1.126, 2.074, -1.852], [0.333, 0.052, 0.333])

        // A turned planter and a fan of leaves opposite the seating.
        b.add(.cylinder, 0xA397C6, [1.073, 0.287, -1.632], [0.401, 0.574, 0.401])
        b.add(.cylinder, 0x574D83, [1.073, 0.561, -1.632], [0.43, 0.071, 0.43])
        b.add(.cylinder, 0xEBB68C, [1.073, 0.123, -1.632], [0.41, 0.031, 0.41], unlit: true)
        let leaves: [(Float, Float, Float)] = [
            (-0.072, 0.865, 0.26), (0.17, 0.788, -0.73), (0.002, 0.958, -0.1),
            (-0.172, 0.742, 0.91), (0.063, 0.802, -0.38), (-0.049, 0.716, 0.46)
        ]
        for (i, (dx, y, tilt)) in leaves.enumerated() {
            b.add(.sphere, i.isMultiple(of: 2) ? 0x238992 : 0x48BCAC,
                  [1.073 + dx, y, -1.72 + Float(i) * 0.038], [0.121, (y - 0.48) * 2.1, 0.085],
                  rotation: [0, 0, tilt])
        }
        return Self(sky: 0x171839, parts: b.parts)
    }()
}
