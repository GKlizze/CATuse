import simd

/// Marks tied to particular clips. Times are clip times, so the Mechanism page can scrub them.
/// Each family of clips keeps its own faces and marks: EffectsRest, EffectsPaws, EffectsMoods, EffectsGaits.
public enum Effects {
    typealias Face = (eyes: Eyes, open: Float, mouth: Float)

    static func pop(_ t: Float, _ a: Float, _ b: Float, fadeIn: Float = 0.12, fadeOut: Float = 0.2) -> Float {
        smooth(a, a + fadeIn, t) * (1 - smooth(b - fadeOut, b, t))
    }

    /// Face for a clip at a time.
    public static func face(_ clip: String, _ t: Float) -> (eyes: Eyes, open: Float, mouth: Float) {
        restFace(clip, t) ?? moodFace(clip, t) ?? pawFace(clip, t) ?? lifeFace(clip, t) ?? gaitFace(clip, t) ?? (.open, 1, 0)
    }

    public static func marks(_ clip: String, _ t: Float, rig: Rig, world w: WorldPose, loud: Bool = true, heading: Float = 0) -> [Mark] {
        restMarks(clip, t, rig, w) + moodMarks(clip, t, rig, w, loud) + pawMarks(clip, t, heading) + lifeMarks(clip, t, rig, w)
    }

    /// Where the head is on the picture: the middle of the forehead.
    static func headPoint(_ rig: Rig, _ w: WorldPose) -> V2 { Camera.project(w.pos[rig.head] + w.rot[rig.head].act(V3(0, 0.06, 0.02))) }
}

typealias V4 = SIMD4<Float>
