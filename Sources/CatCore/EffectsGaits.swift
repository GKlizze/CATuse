import simd

extension Effects {
    static func gaitFace(_ clip: String, _ t: Float) -> Face? { clip == "Sprint" ? (.focused, 1, 0) : nil }
}
