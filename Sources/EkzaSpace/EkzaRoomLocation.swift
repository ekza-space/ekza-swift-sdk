import Foundation
import simd

/// Decode the static subset of a Space RoomLocationPreset or RoomProgramState.
/// A document cannot load URLs or run scripts.
public struct EkzaRoomLocation: Sendable {
    public let name: String
    public let set: MirrorSet

    public static let maximumBytes = 256 * 1024
    private static let maximumObjects = 200
    private typealias Record = [String: Any]
    private typealias Point = SIMD3<Float>

    public enum Failure: LocalizedError {
        case invalid, unsupported, tooLarge

        public var errorDescription: String? {
            switch self {
            case .invalid: "Invalid room JSON or object properties."
            case .unsupported: "Unsupported room fields, environment or object type."
            case .tooLarge: "A room may contain up to 200 objects and 256 KiB of JSON."
            }
        }
    }

    public static func decode(_ data: Data) throws -> EkzaRoomLocation {
        guard data.count <= maximumBytes else { throw Failure.tooLarge }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? Record else {
            throw Failure.invalid
        }
        let name: String
        let state: Record
        if let wrapped = root["state"] {
            try restrict(root, to: ["id", "label", "description", "state"])
            guard let payload = wrapped as? Record, validText(root["id"]),
                  let label = root["label"] as? String, validText(label),
                  root["description"] == nil || root["description"] is String else { throw Failure.invalid }
            name = label.trimmingCharacters(in: .whitespacesAndNewlines)
            state = payload
        } else {
            name = "Ekza Space"
            state = root
        }

        try restrict(state, to: ["version", "environmentId", "objects", "updatedAt"])
        guard let version = number(state["version"]), version == 1 || version == 2,
              let environment = state["environmentId"] as? String,
              let objects = state["objects"] as? [Record], !objects.isEmpty else { throw Failure.invalid }
        if let timestamp = state["updatedAt"] {
            guard let time = number(timestamp), time >= 0, time.rounded() == time else { throw Failure.invalid }
        }
        guard objects.count <= maximumObjects else { throw Failure.tooLarge }
        let sky: UInt32
        let floor: UInt32
        switch environment {
        case "cosmic-grass": (sky, floor) = (0x162440, 0x28554C)
        case "empty-space": (sky, floor) = (0x0C101C, 0x272D3D)
        case "studio-grid": (sky, floor) = (0x486084, 0x48546B)
        default: throw Failure.unsupported
        }

        var ids = Set<String>()
        var parts: [MirrorPart] = []
        var setback: Float = 0
        for object in objects {
            try restrict(object, to: ["id", "kind", "label", "color", "position", "rotation", "scale"])
            guard let id = object["id"] as? String, validText(id), ids.insert(id).inserted,
                  validText(object["label"], allowEmpty: true),
                  let hex = object["color"] as? String, hex.utf8.count == 7, hex.first == "#",
                  hex.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  let color = UInt32(hex.dropFirst(), radix: 16) else { throw Failure.invalid }

            let position = try vector(object["position"], range: -64...64)
            let rotation = try vector(object["rotation"], range: -10_000...10_000)
            let scale = try vector(object["scale"], range: 0.001...64)
            let kind: MirrorPart.Kind
            let size: Point
            // Match the base meshes in core/src/features/world-builder/RoomObjects.tsx.
            switch object["kind"] as? String {
            case "cube": (kind, size) = (.box, scale)
            case "sphere": (kind, size) = (.sphere, scale * 1.2)
            case "cone": (kind, size) = (.cone, scale * [1.1, 1.2, 1.1])
            case "torus": (kind, size) = (.torus, scale * [1.46, 1.46, 0.36])
            default: throw Failure.unsupported
            }

            // Some Space rooms have an entrance directly between our camera
            // and the performer. Move the *whole* room back, keeping relative
            // transforms intact. Flat floors and high ceilings need no clearance.
            let half = rotatedHalfExtents(size: size, angles: rotation)
            if abs(position.x) - half.x < 1.1, position.y + half.y > 0.001, position.y - half.y < 2.4 {
                setback = max(setback, position.z + half.z + 1)
            }
            parts.append(MirrorPart(kind: kind, position: position, size: size,
                                    rotation: rotation, color: color, unlit: false))
        }
        if setback > 0 {
            parts = parts.map {
                MirrorPart(kind: $0.kind, position: $0.position - [0, 0, setback],
                           size: $0.size, rotation: $0.rotation, color: $0.color, unlit: $0.unlit)
            }
        }
        // Provide a matte surface under a foot shadow even for floating sets.
        parts.append(MirrorPart(kind: .box, position: [0, -0.06, -7], size: [48, 0.1, 40],
                                rotation: .zero, color: floor, unlit: false))
        return EkzaRoomLocation(name: name, set: MirrorSet(sky: sky, parts: parts))
    }

    private static func rotatedHalfExtents(size: Point, angles: Point) -> Point {
        let x = simd_quatf(angle: angles.x, axis: [1, 0, 0])
        let y = simd_quatf(angle: angles.y, axis: [0, 1, 0])
        let z = simd_quatf(angle: angles.z, axis: [0, 0, 1])
        let axes = simd_float3x3(x * y * z)
        let dx = simd_abs(axes.columns.0) * size.x
        let dy = simd_abs(axes.columns.1) * size.y
        let dz = simd_abs(axes.columns.2) * size.z
        return (dx + dy + dz) * 0.5
    }

    private static func restrict(_ value: Record, to keys: Set<String>) throws {
        guard value.keys.allSatisfy(keys.contains) else { throw Failure.unsupported }
    }

    private static func validText(_ value: Any?, allowEmpty: Bool = false) -> Bool {
        guard let text = value as? String, text.utf8.count <= 64,
              text.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        return allowEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // JSONSerialization bridges true/false as NSNumber too. Never use one as
    // a schema version, dimension or coordinate.
    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite
        else { return nil }
        return n.doubleValue
    }

    private static func vector(_ value: Any?, range: ClosedRange<Double>) throws -> Point {
        guard let elements = value as? [Any], elements.count == 3 else { throw Failure.invalid }
        var point = Point.zero
        for i in 0..<3 {
            guard let component = number(elements[i]), range.contains(component) else { throw Failure.invalid }
            point[i] = Float(component)
        }
        return point
    }
}
