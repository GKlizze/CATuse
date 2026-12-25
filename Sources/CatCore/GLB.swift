import Foundation
import simd

public enum GLBError: Error { case missing, malformed(String) }

/// Minimal reader for the one skinned mesh and its animations that Blender exports.
struct GLB {
    let json: [String: Any]
    let bin: Data
    private let accessors, views, nodes: [[String: Any]]

    init(_ data: Data) throws {
        func u32(_ o: Int) -> Int { Int(data.subdata(in: o..<o + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }) }
        guard data.count > 28, u32(0) == 0x46546C67 else { throw GLBError.malformed("header") }
        let jl = u32(12)
        guard data.count >= 28 + jl, let j = try JSONSerialization.jsonObject(with: data.subdata(in: 20..<20 + jl)) as? [String: Any]
        else { throw GLBError.malformed("json") }
        json = j
        let bl = u32(20 + jl)
        guard data.count >= 28 + jl + bl else { throw GLBError.malformed("truncated") }
        bin = data.subdata(in: 28 + jl..<28 + jl + bl)
        accessors = j["accessors"] as? [[String: Any]] ?? []
        views = j["bufferViews"] as? [[String: Any]] ?? []
        nodes = j["nodes"] as? [[String: Any]] ?? []
    }

    private func numbers(_ index: Int) throws -> (values: [Float], width: Int) {
        guard accessors.indices.contains(index) else { throw GLBError.malformed("accessor") }
        let a = accessors[index]
        guard let count = a["count"] as? Int, let type = a["type"] as? String, let ct = a["componentType"] as? Int,
              let vi = a["bufferView"] as? Int, views.indices.contains(vi) else { throw GLBError.malformed("accessor \(index)") }
        let width = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16][type] ?? 1
        let size = [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4][ct] ?? 4
        let v = views[vi]
        let base = (v["byteOffset"] as? Int ?? 0) + (a["byteOffset"] as? Int ?? 0)
        let stride = v["byteStride"] as? Int ?? width * size
        guard count == 0 || base + (count - 1) * stride + width * size <= bin.count else { throw GLBError.malformed("range") }
        var out = [Float](repeating: 0, count: count * width)
        bin.withUnsafeBytes { raw in
            for i in 0..<count {
                for k in 0..<width {
                    let o = base + i * stride + k * size
                    switch ct {
                    case 5121: out[i * width + k] = Float(raw.loadUnaligned(fromByteOffset: o, as: UInt8.self))
                    case 5123: out[i * width + k] = Float(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self))
                    case 5125: out[i * width + k] = Float(raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))
                    default: out[i * width + k] = raw.loadUnaligned(fromByteOffset: o, as: Float.self)
                    }
                }
            }
        }
        return (out, width)
    }

    private func vec3(_ i: Int) throws -> [V3] {
        let n = try numbers(i).values
        return stride(from: 0, to: n.count - 2, by: 3).map { V3(n[$0], n[$0 + 1], n[$0 + 2]) }
    }

    private var skin: [String: Any] { (json["skins"] as? [[String: Any]])?.first ?? [:] }

    struct Order {
        var joints: [Int]                 // sorted joint -> glTF node
        var fromSkin: [Int]               // skin slot -> sorted joint
        var restGlobal: [simd_float4x4]
        var restRotInv: [Quat]
    }

    /// Joints sorted parents first.
    func rig() throws -> (Rig, Order) {
        guard let joints = skin["joints"] as? [Int], let ibm = skin["inverseBindMatrices"] as? Int else { throw GLBError.malformed("skin") }
        var parentNode = [Int: Int]()
        for (i, n) in nodes.enumerated() { for c in n["children"] as? [Int] ?? [] { parentNode[c] = i } }
        func depth(_ n: Int) -> Int { parentNode[n].map { depth($0) + 1 } ?? 0 }
        let slots = joints.indices.sorted { (depth(joints[$0]), $0) < (depth(joints[$1]), $1) }
        let sorted = slots.map { joints[$0] }
        var fromSkin = [Int](repeating: 0, count: joints.count)
        for (s, slot) in slots.enumerated() { fromSkin[slot] = s }
        let m = try numbers(ibm).values
        let rest: [simd_float4x4] = slots.map { s in
            func c(_ k: Int) -> SIMD4<Float> { SIMD4(m[s * 16 + k * 4], m[s * 16 + k * 4 + 1], m[s * 16 + k * 4 + 2], m[s * 16 + k * 4 + 3]) }
            return simd_float4x4(c(0), c(1), c(2), c(3)).inverse
        }
        let parents = sorted.map { n in parentNode[n].flatMap { sorted.firstIndex(of: $0) } ?? -1 }
        let names = sorted.map { nodes[$0]["name"] as? String ?? "?" }
        for need in ["root", "hips", "head", "tail12", "front3.L", "hind3.R"] where !names.contains(need) {
            throw GLBError.malformed("joint \(need)")
        }
        let positions = rest.map { V3($0.columns.3.x, $0.columns.3.y, $0.columns.3.z) }
        return (Rig(names: names, parents: parents, rest: positions),
                Order(joints: sorted, fromSkin: fromSkin, restGlobal: rest, restRotInv: rest.map { Quat($0).inverse }))
    }

    func mesh() throws -> CatMesh {
        guard let me = (json["meshes"] as? [[String: Any]])?.first, let p = (me["primitives"] as? [[String: Any]])?.first,
              let at = p["attributes"] as? [String: Int], let pi = at["POSITION"], let ni = at["NORMAL"],
              let ji = at["JOINTS_0"], let wi = at["WEIGHTS_0"], let ti = at["TEXCOORD_0"], let ii = p["indices"] as? Int else { throw GLBError.malformed("mesh") }
        let order = try rig().1
        var out = CatMesh()
        out.positions = try vec3(pi); out.normals = try vec3(ni)
        let t = try numbers(ti).values
        out.uvs = out.positions.indices.map { V2(t[$0 * 2], t[$0 * 2 + 1]) }
        let j = try numbers(ji).values, w = try numbers(wi).values
        for i in out.positions.indices {
            out.joints.append(SIMD4<UInt16>(UInt16(order.fromSkin[Int(j[i * 4])]), UInt16(order.fromSkin[Int(j[i * 4 + 1])]),
                                            UInt16(order.fromSkin[Int(j[i * 4 + 2])]), UInt16(order.fromSkin[Int(j[i * 4 + 3])])))
            out.weights.append(SIMD4(w[i * 4], w[i * 4 + 1], w[i * 4 + 2], w[i * 4 + 3]))
        }
        out.indices = try numbers(ii).values.map { UInt32($0) }
        return out
    }

    func clips(rig: Rig, order: Order) throws -> [Clip] {
        let slot = Dictionary(uniqueKeysWithValues: order.joints.enumerated().map { ($1, $0) })
        let n = rig.count
        return try (json["animations"] as? [[String: Any]] ?? []).map { anim in
            var name = anim["name"] as? String ?? "?"
            let loops = name.hasSuffix("_loop")
            if loops { name.removeLast(5) }
            guard let ch = anim["channels"] as? [[String: Any]], let sa = anim["samplers"] as? [[String: Any]] else { throw GLBError.malformed("animation") }
            var times: [Int: [Float]] = [:]
            func input(_ i: Int) throws -> [Float] { if let t = times[i] { return t }; let t = try numbers(i).values; times[i] = t; return t }
            var end: Float = 0
            for s in sa { end = max(end, try input(s["input"] as? Int ?? -1).last ?? 0) }
            let frames = Int((end * Clip.fps).rounded()) + 1
            // start from the node's own local transform
            var lr = [Quat](repeating: identityQuat, count: frames * n), lp = [V3](repeating: .zero, count: frames * n)
            for j in 0..<n {
                let nd = nodes[order.joints[j]]
                let r = (nd["rotation"] as? [NSNumber])?.map(\.floatValue) ?? [0, 0, 0, 1]
                let t = (nd["translation"] as? [NSNumber])?.map(\.floatValue) ?? [0, 0, 0]
                for f in 0..<frames { lr[f * n + j] = Quat(ix: r[0], iy: r[1], iz: r[2], r: r[3]); lp[f * n + j] = V3(t[0], t[1], t[2]) }
            }
            for c in ch {
                guard let tg = c["target"] as? [String: Any], let node = tg["node"] as? Int, let j = slot[node],
                      let path = tg["path"] as? String, let s = c["sampler"] as? Int, path != "scale" else { continue }
                let t = try input(sa[s]["input"] as? Int ?? -1), (v, w) = try numbers(sa[s]["output"] as? Int ?? -1)
                var k = 0
                for f in 0..<frames {
                    let x = Float(f) / Clip.fps
                    while k + 1 < t.count - 1, t[k + 1] <= x + 1e-4 { k += 1 }
                    let k1 = min(k + 1, t.count - 1)
                    let a = k1 == k ? 0 : saturate((x - t[k]) / (t[k1] - t[k]))
                    if path == "rotation" {
                        lr[f * n + j] = nlerp(Quat(ix: v[k * w], iy: v[k * w + 1], iz: v[k * w + 2], r: v[k * w + 3]),
                                              Quat(ix: v[k1 * w], iy: v[k1 * w + 1], iz: v[k1 * w + 2], r: v[k1 * w + 3]), a)
                    } else {
                        let p = V3(v[k * w], v[k * w + 1], v[k * w + 2]), q = V3(v[k1 * w], v[k1 * w + 1], v[k1 * w + 2])
                        lp[f * n + j] = p + (q - p) * a
                    }
                }
            }
            // glTF local -> model -> change from rest
            var gr = [Quat](repeating: identityQuat, count: n), gp = [V3](repeating: .zero, count: n), dr = gr
            var rot = lr, pos = lp
            for f in 0..<frames {
                for j in 0..<n {
                    let p = rig.parents[j], o = f * n + j
                    gr[j] = p < 0 ? lr[o] : gr[p] * lr[o]
                    gp[j] = p < 0 ? lp[o] : gp[p] + gr[p].act(lp[o])
                    dr[j] = (gr[j] * order.restRotInv[j]).normalized
                    rot[o] = p < 0 ? dr[j] : dr[p].inverse * dr[j]
                    pos[o] = p < 0 ? gp[j] : dr[p].inverse.act(gp[j] - gp[p])
                }
            }
            return Clip(name: name, loops: loops, frames: frames, joints: n, rot: rot, pos: pos)
        }
    }
}
