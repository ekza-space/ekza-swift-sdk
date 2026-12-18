import Foundation
import RealityKit
import SceneKit
import CoreGraphics

/// One static triangle mesh and a palette texture per environment. Baking
/// soft facet lighting once gives both renderers the same look without a
/// separate draw call, material or collision body for each little prop.
public struct LocationGeometry {
    public typealias Point = SIMD3<Float>
    public private(set) var vertices: [Point] = []
    public private(set) var indices: [UInt32] = []
    public private(set) var palette: [UInt32] = []
    public private(set) var uv: [SIMD2<Float>] = []
    private var paletteIndices: [UInt32: Int] = [:]
    private static let light = simd_normalize(Point(-0.55, 0.94, 0.44))

    public init(_ set: MirrorSet) {
        for part in set.parts {
            let a = part.rotation
            let rx = simd_quatf(angle: a.x, axis: [1, 0, 0])
            let ry = simd_quatf(angle: a.y, axis: [0, 1, 0])
            let rz = simd_quatf(angle: a.z, axis: [0, 0, 1])
            let rotation = rx * ry * rz
            let local = Self.primitives[part.kind] ?? []
            for i in stride(from: 0, to: local.count, by: 3) {
                let p = rotation.act(local[i] * part.size)
                let q = rotation.act(local[i + 1] * part.size)
                let r = rotation.act(local[i + 2] * part.size)
                let normal = simd_normalize(simd_cross(q - p, r - p))
                let diffuse = max(0, simd_dot(normal, Self.light))
                let shade = part.unlit ? 1 : (0.77 + 0.12 * normal.y + 0.23 * diffuse)
                let level = (shade * 16).rounded() / 16
                let rgb = Self.shaded(part.color, level)
                let slot = paletteIndices[rgb] ?? palette.count
                if slot == palette.count { paletteIndices[rgb] = slot; palette.append(rgb) }
                let base = UInt32(vertices.count)
                vertices.append(part.position + p)
                vertices.append(part.position + q)
                vertices.append(part.position + r)
                indices.append(contentsOf: [base, base + 1, base + 2])
                let texel = SIMD2<Float>(Float(slot) + 0.5, 0.5)
                uv.append(contentsOf: [texel, texel, texel])
            }
        }
        let size = SIMD2<Float>(Float(max(1, palette.count)), 1)
        for i in uv.indices { uv[i] /= size }
        paletteIndices.removeAll()
    }

    private static func shaded(_ rgb: UInt32, _ shade: Float) -> UInt32 {
        func channel(_ shift: Int) -> UInt32 {
            let value = Float((rgb >> shift) & 255) * shade
            return UInt32(clamping: Int(min(255, max(0, value.rounded())))) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }

    // A single row sampled at pixel centers is independent of whether the
    // rendering backend measures texture coordinates from the top or bottom.
    private func texture() -> CGImage? {
        let width = max(1, palette.count)
        var pixels = [UInt8](repeating: 255, count: width * 4)
        for (index, color) in palette.enumerated() {
            let offset = index * 4
            pixels[offset] = UInt8(truncatingIfNeeded: color >> 16)
            pixels[offset + 1] = UInt8(truncatingIfNeeded: color >> 8)
            pixels[offset + 2] = UInt8(truncatingIfNeeded: color)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Reverse the winding for an inside-facing surface on iOS 17 too.
    @MainActor public static func skyboxMesh() throws -> MeshResource {
        let points = (primitives[.box] ?? []).reversed().map { $0 * 156 }
        var mesh = MeshDescriptor()
        mesh.positions = MeshBuffers.Positions(points)
        mesh.primitives = .triangles(points.indices.map(UInt32.init))
        return try MeshResource.generate(from: [mesh])
    }

    @MainActor public func realityKitModel() throws -> ModelEntity? {
        guard !vertices.isEmpty, let image = texture() else { return nil }
        var mesh = MeshDescriptor()
        mesh.positions = MeshBuffers.Positions(vertices)
        mesh.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        mesh.primitives = .triangles(indices)
        var material = UnlitMaterial()
        let map = try TextureResource.generate(from: image, options: .init(semantic: .color, mipmapsMode: .none))
        material.color = .init(tint: .white, texture: .init(map))
        return try ModelEntity(mesh: .generate(from: [mesh]), materials: [material])
    }

    #if os(iOS)
    @MainActor public func sceneKitNode() -> SCNNode? {
        guard !vertices.isEmpty, let image = texture() else { return nil }
        let positions = SCNGeometrySource(vertices: vertices.map { SCNVector3($0.x, $0.y, $0.z) })
        let coords = SCNGeometrySource(textureCoordinates: uv.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })
        let geometry = SCNGeometry(sources: [positions, coords],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = image
        material.diffuse.minificationFilter = .nearest
        material.diffuse.magnificationFilter = .nearest
        material.diffuse.mipFilter = .none
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    #endif

    private static let primitives: [MirrorPart.Kind: [Point]] = {
        let half: Float = 0.5
        var box: [Point] = [], cylinder: [Point] = [], cone: [Point] = [], globe: [Point] = []
        for axis in 0..<3 {
            for sign: Float in [-1, 1] {
                var n = Point.zero, u = Point.zero, v = Point.zero
                n[axis] = sign * half
                u[(axis + 1) % 3] = half
                v[(axis + 2) % 3] = sign * half
                let a = n - u - v, b = n + u - v, c = n + u + v, d = n - u + v
                box += [a, b, c, a, c, d]
            }
        }
        let top = Point(0, half, 0), bottom = -top
        let sides = 12, bands = 8
        for i in 0..<sides {
            let a = Float(i) * .pi * 2 / Float(sides)
            let b = Float(i + 1) * .pi * 2 / Float(sides)
            let l = Point(cos(a), 0, sin(a)) * half, r = Point(cos(b), 0, sin(b)) * half
            cylinder += [top, top + r, top + l, bottom, bottom + l, bottom + r]
            cylinder += [bottom + l, top + l, top + r, bottom + l, top + r, bottom + r]
            cone += [bottom, bottom + l, bottom + r, bottom + l, top, bottom + r]
            for j in 0..<bands {
                let x = Float(j) * .pi / Float(bands) - .pi / 2
                let y = Float(j + 1) * .pi / Float(bands) - .pi / 2
                let ll = l * cos(x) + top * sin(x), lr = r * cos(x) + top * sin(x)
                let ul = l * cos(y) + top * sin(y), ur = r * cos(y) + top * sin(y)
                if j < bands - 1 { globe += [ll, ul, ur] }
                if j > 0 { globe += [ll, ur, lr] }
            }
        }
        // Ekza Space rings lie in XY. The dimensions already include the
        // tube, so the reference mesh still needs unit outer extents.
        var ring: [Point] = []
        func point(_ i: Int, _ j: Int) -> Point {
            let u = Float(i) * .pi / 12
            let v = Float(j) * .pi / 4
            let radius = (0.55 + 0.18 * cos(v)) / 1.46
            return Point(radius * cos(u), radius * sin(u), 0.5 * sin(v))
        }
        for i in 0..<24 {
            for j in 0..<8 {
                let a = point(i, j), b = point(i + 1, j), c = point(i + 1, j + 1), d = point(i, j + 1)
                ring += [a, b, c, a, c, d]
            }
        }
        return [.box: box, .sphere: globe, .cylinder: cylinder, .cone: cone, .torus: ring]
    }()
}
