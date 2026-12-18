import Foundation

/// How a tracked USDZ is fitted onto ARKit's skeleton.
public enum AvatarRigFit: String, Codable, Equatable, Sendable, CaseIterable {
    /// Only joint rotations come from ARKit. Bone offsets and scale stay as
    /// authored, so the character keeps its own proportions. Right for any
    /// rig that was not modelled to ARKit's neutral skeleton.
    case authored
    /// Joint translations are taken from ARKit too, stretching every bone to
    /// ARKit's neutral skeleton lengths. Meant for rigs built for exactly
    /// that skeleton; on other rigs it distorts the mesh.
    case arkitSkeleton = "arkit-skeleton"

    /// Unknown catalog values fall back to `authored` instead of failing the
    /// whole avatar decode, so a newer backend cannot break an older app.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AvatarRigFit(rawValue: raw) ?? .authored
    }
}
