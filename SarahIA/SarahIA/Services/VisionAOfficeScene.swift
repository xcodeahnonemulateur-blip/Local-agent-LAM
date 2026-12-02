import RealityKit
import UIKit
import simd

@MainActor
final class VisionAOfficeScene {
    let anchor = AnchorEntity(world: SIMD3<Float>.zero)
    let camera = PerspectiveCamera()
    private(set) var robots: [String: Robot] = [:]
    private var boxes: [SIMD4<Float>: MeshResource] = [:]
    private var cylinders: [SIMD3<Float>: MeshResource] = [:]
    private var sphere: MeshResource?
    private var textures: [String: TextureResource] = [:]
    private let gold: UInt32 = 0xd6b35a
    private let dark: UInt32 = 0x2b2f3a
    private let wallColor: UInt32 = 0xf4eee3

    init() {
        buildOffice()
        for (index, agent) in VisionAOfficeLayout.agents.enumerated() {
            robots[agent.id] = makeRobot(agent, index: index)
        }

        let sun = DirectionalLight()
        sun.light.color = color(0xfff4e0)
        sun.light.intensity = 3600
        sun.look(at: .zero, from: [9, 20, 12], relativeTo: nil)
        anchor.addChild(sun)

        let fill = DirectionalLight()
        fill.light.color = color(0xe4eeff)
        fill.light.intensity = 1100
        fill.look(at: .zero, from: [10, 14, -12], relativeTo: nil)
        anchor.addChild(fill)

        camera.camera.fieldOfViewInDegrees = 38
        anchor.addChild(camera)
    }

    func positionCamera(aspect: Float, zoom: Float, azimuth: Float) {
        let portrait = aspect < 1 / 1.1
        let distance = portrait
            ? min(56, 32 / max(0.42, aspect))
            : max(22, 26 * min(1.4, 1.6 / aspect))
        let heading = portrait ? azimuth - .pi / 2 : azimuth
        let reach = distance * (portrait ? 0.55 : 0.68) / zoom
        camera.look(at: [0, 0.45, 0.5], from: [
            sin(heading) * reach,
            distance * (portrait ? 0.84 : 0.78) / zoom,
            0.5 + cos(heading) * reach
        ], relativeTo: nil)
    }

    private func color(_ rgb: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }

    @discardableResult
    private func group(_ parent: Entity, _ x: Float, _ z: Float, _ angle: Float = 0) -> Entity {
        let entity = Entity()
        entity.position = [x, 0, z]
        entity.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
        parent.addChild(entity)
        return entity
    }

    @discardableResult
    private func box(
        _ parent: Entity, _ w: Float, _ h: Float, _ d: Float, _ rgb: UInt32,
        _ x: Float, _ y: Float, _ z: Float, round: Float = 0,
        alpha: CGFloat = 1, lit: Bool = true
    ) -> ModelEntity {
        let key = SIMD4(w, h, d, round)
        let mesh = boxes[key] ?? MeshResource.generateBox(size: [w, h, d], cornerRadius: round)
        boxes[key] = mesh
        let tint = color(rgb, alpha: alpha)
        let material: RealityKit.Material
        if alpha < 1 {
            var glass = PhysicallyBasedMaterial()
            glass.baseColor = .init(tint: color(rgb))
            glass.roughness = 0.1
            glass.blending = .transparent(opacity: .init(floatLiteral: Float(alpha)))
            material = glass
        } else if lit {
            material = SimpleMaterial(color: tint, roughness: 0.78, isMetallic: false)
        } else {
            material = UnlitMaterial(color: tint)
        }
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.position = [x, y + h / 2, z]
        parent.addChild(entity)
        return entity
    }

    @discardableResult
    private func cylinder(
        _ parent: Entity, _ radius: Float, _ height: Float, _ rgb: UInt32,
        _ x: Float, _ y: Float, _ z: Float, topRadius: Float? = nil
    ) -> ModelEntity {
        let top = topRadius ?? radius
        let key = SIMD3(radius, height, top)
        let mesh = cylinders[key] ?? radialMesh(radius: radius, topRadius: top, height: height)
        cylinders[key] = mesh
        let entity = ModelEntity(mesh: mesh, materials: [SimpleMaterial(color: color(rgb), isMetallic: false)])
        entity.position = [x, y + height / 2, z]
        parent.addChild(entity)
        return entity
    }

    // Build the original round furniture on the app's iOS 16.2 deployment target.
    private func radialMesh(radius: Float, topRadius: Float, height: Float) -> MeshResource {
        let segments = 32
        let halfHeight = height / 2
        let slope = (radius - topRadius) / height
        let circle = (0..<segments).map { index -> SIMD2<Float> in
            let angle = Float(index) * 2 * .pi / Float(segments)
            return [cos(angle), sin(angle)]
        }
        var vertices: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var triangles: [UInt32] = []
        for point in circle {
            vertices.append([point.x * radius, -halfHeight, point.y * radius])
            vertices.append([point.x * topRadius, halfHeight, point.y * topRadius])
            let normal = simd_normalize(SIMD3(point.x, slope, point.y))
            normals += [normal, normal]
        }
        for index in 0..<segments {
            let lower = UInt32(index * 2)
            let next = UInt32((index + 1) % segments * 2)
            triangles += [lower, lower + 1, next]
            if topRadius > 0 {
                triangles += [lower + 1, next + 1, next]
            }
        }
        for top in [false, true] {
            let capRadius = top ? topRadius : radius
            guard capRadius > 0 else { continue }
            let y = top ? halfHeight : -halfHeight
            let normal = SIMD3<Float>(0, top ? 1 : -1, 0)
            let center = UInt32(vertices.count)
            vertices.append([0, y, 0])
            normals.append(normal)
            for point in circle {
                vertices.append([point.x * capRadius, y, point.y * capRadius])
                normals.append(normal)
            }
            for index in 0..<segments {
                let current = center + 1 + UInt32(index)
                let next = center + 1 + UInt32((index + 1) % segments)
                triangles += top ? [center, next, current] : [center, current, next]
            }
        }
        var descriptor = MeshDescriptor(name: "Round furniture")
        descriptor.positions = MeshBuffers.Positions(vertices)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(triangles)
        return (try? MeshResource.generate(from: [descriptor]))
            ?? .generateBox(width: 2 * radius, height: height, depth: 2 * radius)
    }

    private func ball(_ parent: Entity, _ radius: Float, _ rgb: UInt32, _ position: SIMD3<Float>) {
        let mesh = sphere ?? MeshResource.generateSphere(radius: 1)
        sphere = mesh
        let entity = ModelEntity(mesh: mesh, materials: [SimpleMaterial(color: color(rgb), isMetallic: false)])
        entity.position = position
        entity.scale = SIMD3(repeating: radius)
        parent.addChild(entity)
    }

    private func texturePlane(
        _ parent: Entity, _ name: String, mesh: MeshResource,
        position: SIMD3<Float>, transparent: Bool = false
    ) {
        let texture: TextureResource
        if let cached = textures[name] {
            texture = cached
        } else {
            guard let image = UIImage(named: "VisionA-" + name)?.cgImage,
                  let loaded = try? TextureResource.generate(
                    from: image, withName: "VisionA-" + name, options: .init(semantic: .color)
                  ) else { return }
            textures[name] = loaded
            texture = loaded
        }
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(texture: .init(texture))
        material.roughness = .init(floatLiteral: 0.85)
        if transparent {
            material.blending = .transparent(opacity: .init(floatLiteral: 1))
        }
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.position = position
        parent.addChild(entity)
    }

    private func wall(
        _ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float,
        door: Float = 0, windows: Bool = false, height: Float = 1.7, tint: UInt32? = nil
    ) {
        let delta = SIMD2(x1 - x0, z1 - z0)
        let length = simd_length(delta)
        let section = group(anchor, x0, z0, -atan2(delta.y, delta.x))
        let paint = tint ?? wallColor
        func piece(_ start: Float, _ end: Float, glass: Bool = false) {
            let width = end - start
            let center = (end + start) / 2
            box(section, width, glass ? 0.75 : height, 0.16, paint, center, 0, 0)
            if glass {
                box(section, width, height - 0.95, 0.04, 0xbfe4f7, center, 0.75, 0, alpha: 0.28)
                box(section, width, 0.2, 0.16, paint, center, height - 0.2, 0)
                box(section, 0.05, height - 0.95, 0.06, 0xffffff, center, 0.75, 0)
            }
            box(section, width + 0.02, 0.05, 0.22, 0xc9b79a, center, height, 0)
        }
        if door > 0 {
            let start = (length - door) / 2
            piece(0, start)
            piece(start + door, length)
            for x in [start, start + door] {
                box(section, 0.08, height + 0.05, 0.24, 0xb8946a, x, 0, 0)
            }
        } else if windows {
            let count = max(1, Int((length - 0.6) / 2.2))
            let span = (length - 0.6) / Float(count)
            piece(0, 0.3)
            for index in 0..<count {
                let start = 0.3 + Float(index) * span
                piece(start, start + 0.35)
                piece(start + 0.35, start + span - 0.35, glass: true)
                piece(start + span - 0.35, start + span)
            }
            piece(length - 0.3, length)
        } else {
            piece(0, length)
        }
    }

    private func plant(_ x: Float, _ z: Float, scale: Float = 1, on parent: Entity? = nil) -> Entity {
        let pot = group(parent ?? anchor, x, z)
        pot.scale = SIMD3(repeating: scale)
        cylinder(pot, 0.15, 0.36, 0xe9e1d3, 0, 0, 0, topRadius: 0.20)
        cylinder(pot, 0.18, 0.03, 0x6b4a2b, 0, 0.34, 0)
        ball(pot, 0.32, 0x3f9a5a, [0, 0.75, 0])
        ball(pot, 0.22, 0x57b56f, [0.15, 0.6, 0.1])
        ball(pot, 0.24, 0x57b56f, [-0.14, 0.62, -0.08])
        ball(pot, 0.2, 0x57b56f, [0.02, 1, 0.02])
        return pot
    }

    private func bookshelf(_ x: Float, _ z: Float, angle: Float = 0, width: Float = 1.6) {
        let shelf = group(anchor, x, z, angle)
        box(shelf, width, 1.5, 0.34, 0x8a5a35, 0, 0, 0)
        let colors: [UInt32] = [0xe5484d, 0x3b82f6, 0xf59e0b, 0x10b981, 0x8b5cf6, 0xf4f1ea, 0xec4899]
        for row in 0..<3 {
            let base = 0.1 + Float(row) * 0.46
            box(shelf, width - 0.1, 0.4, 0.05, 0x6e4527, 0, base, 0.15)
            for index in 0..<Int((width - 0.2) / 0.1) {
                let height = 0.24 + Float((index + row * 3) % 4) * 0.035
                box(shelf, 0.083, height, 0.22, colors[(index * 5 + row) % colors.count],
                    -width / 2 + 0.15 + Float(index) * 0.1, base, 0.18)
            }
        }
    }

    private func desk(_ x: Float, _ z: Float, angle: Float, accent: UInt32, agentID: String, central: Bool = false) {
        let desk = group(anchor, x, z, angle)
        let width: Float = central ? 2.4 : 1.5
        let depth: Float = central ? 0.95 : 0.7
        let wood: UInt32 = central ? 0x7a4a2a : 0xa8764a
        box(desk, width, 0.07, depth, wood, 0, 0.72, 0, round: 0.02)
        if central {
            box(desk, width - 0.08, 0.7, depth - 0.1, wood, 0, 0.02, 0)
            box(desk, width - 0.04, 0.04, depth - 0.06, gold, 0, 0.02, 0)
            plant(-0.7, -0.05, scale: 0.25, on: desk).position.y = 0.79
        } else {
            for side in [-1, 1] as [Float] {
                box(desk, 0.05, 0.72, depth - 0.08, 0x8c5f3a, side * (width / 2 - 0.06), 0, 0)
            }
            box(desk, width - 0.1, 0.4, 0.04, 0x8c5f3a, 0, 0.32, depth / 2 - 0.06)
        }
        let emblem = group(desk, 0, depth / 2 - 0.025)
        emblem.position.y = central ? 0.36 : 0.52
        emblem.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        cylinder(emblem, central ? 0.22 : 0.16, 0.015, accent, 0, 0, 0)
        let badgeSize: Float = central ? 0.49 : 0.24
        texturePlane(desk, central ? "saraya" : agentID,
                     mesh: .generatePlane(width: badgeSize, height: badgeSize),
                     position: [0, emblem.position.y, depth / 2 - 0.013], transparent: true)
        let screenX: Float = central ? 0.55 : 0
        let screenZ = -depth / 2 + 0.18
        box(desk, 0.08, 0.16, 0.08, dark, screenX, 0.79, screenZ)
        box(desk, central ? 0.6 : 0.56, 0.36, 0.04, dark, screenX, 0.93, screenZ)
        box(desk, central ? 0.54 : 0.5, 0.3, 0.01, accent, screenX, 0.96, screenZ - 0.025, lit: false)
        box(desk, 0.42, 0.02, 0.14, 0xdfe3ea, central ? 0.4 : 0, 0.79, -depth / 2 + 0.36)
    }

    private func sofa(_ x: Float, _ z: Float, angle: Float = 0, tint: UInt32, width: Float) {
        let sofa = group(anchor, x, z, angle)
        box(sofa, width, 0.4, 0.8, tint, 0, 0.04, 0, round: 0.08)
        box(sofa, width, 0.5, 0.22, tint, 0, 0.3, -0.3, round: 0.08)
        for side in [-1, 1] as [Float] {
            box(sofa, 0.2, 0.3, 0.8, tint, side * (width / 2 - 0.1), 0.36, 0, round: 0.08)
        }
        box(sofa, 0.34, 0.26, 0.12, 0xf4d06f, -width / 4, 0.44, -0.12, round: 0.05)
    }

    private func buildOffice() {
        cylinder(anchor, 60, 0.03, 0xcfe3c4, 0, -0.34, 0)
        box(anchor, 28.6, 0.3, 19.6, 0xd3c8b6, 0, -0.31, 0, round: 0.1)
        box(anchor, 28.2, 0.012, 19.2, 0xefe9de, 0, -0.012, 0)
        texturePlane(anchor, "hall", mesh: .generatePlane(width: 28.2, depth: 19.2), position: [0, 0.001, 0])
        wall(-14, -9.6, 14, -9.6, windows: true, tint: 0xebe3d4)
        wall(-14, 9.6, -1.2, 9.6, height: 0.5, tint: 0xebe3d4)
        wall(1.2, 9.6, 14, 9.6, height: 0.5, tint: 0xebe3d4)
        for x in [-14, 14] as [Float] {
            wall(x, -9.6, x, 9.6, windows: true, tint: 0xebe3d4)
        }

        for room in VisionAOfficeLayout.rooms {
            let lo = room.center - room.size / 2
            let hi = room.center + room.size / 2
            let rear = room.center.y < 0
            let outerZ = rear ? lo.y : hi.y
            let innerZ = rear ? hi.y : lo.y
            let innerX = room.side < 0 ? hi.x : lo.x
            let outerX = room.side < 0 ? lo.x : hi.x
            box(anchor, room.size.x, 0.01, room.size.y, room.floor, room.center.x, 0, room.center.y)
            texturePlane(anchor, room.id, mesh: .generatePlane(width: room.size.x, depth: room.size.y),
                         position: [room.center.x, 0.011, room.center.y])
            wall(innerX, lo.y, innerX, hi.y, door: 1.5)
            wall(lo.x, innerZ, hi.x, innerZ)
            wall(lo.x, outerZ, hi.x, outerZ, windows: true)
            let rugColors: [String: UInt32] = ["trad": 0xfbce91, "dev": 0xb0dcfb, "rech": 0x9de3cf, "studio": 0xd5c4fc]
            box(anchor, 3.2, 0.02, 2.4, rugColors[room.id] ?? room.accent,
                room.center.x + room.side * 0.4, 0.01, room.center.y, round: 0.01)
            _ = plant(outerX - room.side * 1.1, outerZ + (rear ? 0.55 : -0.55), scale: 0.9)
        }

        bookshelf(-9.5, -8)
        cylinder(anchor, 0.28, 0.02, 0x6b4a2b, -7.6, 0, -7.6)
        cylinder(anchor, 0.02, 0.62, 0x6b4a2b, -7.6, 0.02, -7.6)
        ball(anchor, 0.26, 0x4aa3df, [-7.6, 0.9, -7.6])
        sofa(12.2, -7.4, angle: -.pi / 4, tint: 0x9fb7d6, width: 1.4)
        box(anchor, 0.5, 0.9, 0.5, dark, 7.6, 0, -7.6)
        box(anchor, 0.44, 0.04, 0.02, 0x38f5a0, 7.6, 0.7, -7.34, lit: false)
        bookshelf(9.5, 8.3, angle: .pi, width: 2.2)
        cylinder(anchor, 0.19, 0.04, dark, 7.4, 0, 7.9)
        cylinder(anchor, 0.02, 1.4, dark, 7.4, 0.04, 7.9)
        cylinder(anchor, 0.24, 0.3, 0xfff3d0, 7.4, 1.4, 7.9, topRadius: 0.12)
        box(anchor, 0.06, 1.3, 0.06, 0x8a5a35, -7.4, 0, 7.8)
        box(anchor, 0.8, 0.6, 0.04, 0xffffff, -7.4, 0.65, 7.72)
        box(anchor, 0.3, 0.06, 0.12, 0xef4444, -7.55, 1, 7.7)
        box(anchor, 0.2, 0.06, 0.12, 0x3b6cf6, -7.25, 0.85, 7.7)
        cylinder(anchor, 0.02, 1.2, dark, -12.6, 0, 3.6)
        box(anchor, 0.3, 0.2, 0.2, dark, -12.6, 1.2, 3.6)

        buildOval()
        for x in [-5.2, 5.2] as [Float] {
            _ = plant(x, -8.6)
            _ = plant(x, 8.6)
        }
        _ = plant(-2.2, 8.7, scale: 0.8)
        _ = plant(2.2, 8.7, scale: 0.8)
        sofa(0, -8.7, tint: 0xc7d3e6, width: 2.2)
        for agent in VisionAOfficeLayout.agents where agent.side != 0 {
            let direction = -agent.side
            desk(agent.home.x + direction * 0.85, agent.home.y,
                 angle: direction * .pi / 2, accent: agent.color, agentID: agent.id)
        }
    }

    private func buildOval() {
        let radii = VisionAOfficeLayout.ovalRadii
        let carpet = cylinder(anchor, 1, 0.008, 0xe8d6b0, 0, 0.002, 0)
        carpet.scale = [radii.x, 1, radii.y]
        texturePlane(anchor, "carpet", mesh: .generatePlane(width: radii.x * 2, depth: radii.y * 2),
                     position: [0, 0.012, 0], transparent: true)
        for index in 0..<44 {
            let start = Float(index) * 2 * .pi / 44
            let end = Float(index + 1) * 2 * .pi / 44
            let middle = (start + end) / 2
            if abs(sin(middle)) < 0.22 && abs(cos(middle)) > 0.9 { continue }
            let a = SIMD2(cos(start), sin(start)) * radii
            let b = SIMD2(cos(end), sin(end)) * radii
            let delta = b - a
            let midpoint = (a + b) / 2
            let length = simd_length(delta)
            let yaw = -atan2(delta.y, delta.x)
            if sin(middle) > 0.15 {
                let segment = group(anchor, midpoint.x, midpoint.y, yaw)
                box(segment, length + 0.04, 0.55, 0.16, 0xf6f0e4, 0, 0, 0)
                box(segment, length + 0.04, 0.05, 0.22, gold, 0, 0.55, 0)
                box(segment, length + 0.04, 1.1, 0.03, 0xbfe4f7, 0, 0.6, 0, alpha: 0.28)
                box(segment, length + 0.06, 0.05, 0.07, gold, 0, 1.7, 0)
            } else {
                wall(a.x, a.y, b.x, b.y, height: 2.1, tint: 0xf8f3ea)
                if index % 3 == 1 {
                    let pane = group(anchor, midpoint.x * 0.96, midpoint.y * 0.96, yaw)
                    box(pane, length * 0.7, 1.15, 0.03, 0x9fd0ef, 0, 0.6, 0)
                    box(pane, length * 0.7 + 0.1, 0.06, 0.06, 0xffffff, 0, 0.57, 0)
                    box(pane, 0.04, 1.15, 0.05, 0xffffff, 0, 0.6, 0)
                }
            }
        }

        for side in [-1, 1] as [Float] {
            for z in [-0.75, 0.75] as [Float] {
                cylinder(anchor, 0.07, 2.1, gold, side * radii.x * 0.995, 0, z)
            }
        }
        desk(0, VisionAOfficeLayout.deskZ, angle: 0, accent: 0xff5fa2, agentID: "sarah", central: true)
        bookshelf(0, -3.05, width: 1.8)
        _ = plant(-1.75, -2.5, scale: 0.85)
        _ = plant(1.75, -2.5, scale: 0.85)
        sofa(-2.85, 1.55, angle: .pi / 2, tint: 0xf2e6cf, width: 1.5)
        sofa(2.85, 1.55, angle: -.pi / 2, tint: 0xf2e6cf, width: 1.5)
        cylinder(anchor, 0.5, 0.05, 0x7a4a2a, 0, 0.4, 2.1)
        cylinder(anchor, 0.06, 0.4, 0x7a4a2a, 0, 0, 2.1)
        box(anchor, 0.22, 0.12, 0.16, 0xffffff, 0.1, 0.45, 2.1, round: 0.03)
    }

    private func makeRobot(_ agent: VisionAOfficeLayout.Agent, index: Int) -> Robot {
        let root = group(anchor, agent.home.x, agent.home.y)
        let body = group(root, 0, 0)
        let boss = agent.side == 0
        let headColor: UInt32 = agent.id == "ethel" ? 0xef4444 : agent.color
        let glow: [UInt32] = [0xffe0ef, 0xfff3d0, 0xd3f3ff, 0xd0ffec, 0xe6dcff, 0xffe2e2]
        var limbs: [Entity] = []
        for side in [-1, 1] as [Float] {
            let leg = group(body, side * 0.12, 0)
            leg.position.y = 0.24
            box(leg, 0.14, 0.24, 0.15, dark, 0, -0.24, 0, round: 0.04)
            let arm = group(body, side * 0.31, 0)
            arm.position.y = 0.58
            box(arm, 0.1, 0.3, 0.13, agent.color, 0, -0.29, 0, round: 0.04)
            limbs += [leg, arm]
        }
        box(body, 0.52, 0.38, 0.4, agent.color, 0, 0.23, 0, round: 0.08)
        let chest = group(body, 0, 0.20)
        chest.position.y = 0.42
        chest.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        cylinder(chest, 0.11, 0.012, dark, 0, 0, 0)

        texturePlane(body, agent.id, mesh: .generatePlane(width: 0.16, height: 0.16),
                     position: [0, 0.42, 0.214], transparent: true)

        let head = group(body, 0, 0)
        head.position.y = 0.62
        box(head, 0.74, 0.58, 0.62, headColor, 0, 0, 0, round: 0.11)
        box(head, 0.6, 0.4, 0.04, 0x151a26, 0, 0.09, 0.30, round: 0.015)
        let eyes = [-0.13 as Float, 0.13].map {
            box(head, 0.09, 0.13, 0.02, glow[index], $0, 0.265, 0.325, round: 0.008, lit: false)
        }
        let mouth = box(head, 0.14, 0.03, 0.02, glow[index], 0, 0.185, 0.325, round: 0.008, lit: false)
        texturePlane(head, agent.id, mesh: .generatePlane(width: 0.25, depth: 0.25),
                     position: [0, 0.582, 0], transparent: true)
        let rear = group(head, 0, -0.313, .pi)
        texturePlane(rear, agent.id, mesh: .generatePlane(width: 0.24, height: 0.24),
                     position: [0, 0.30, 0], transparent: true)
        cylinder(head, 0.015, 0.16, dark, 0, 0.58, 0)
        ball(head, 0.055, boss ? 0xffd34d : agent.color, [0, 0.75, 0])
        if boss {
            let ring = cylinder(head, 0.214, 0.035, 0xffcf3f, 0, 0.59, 0)
            ring.scale.z = 0.85
            let pointMesh = radialMesh(radius: 0.06, topRadius: 0, height: 0.16)
            let pointMaterial = SimpleMaterial(color: color(0xffcf3f), roughness: 0.35, isMetallic: true)
            for point in 0..<5 {
                let angle = Float(point) * 2 * .pi / 5
                let spike = ModelEntity(mesh: pointMesh, materials: [pointMaterial])
                spike.position = [cos(angle) * 0.2, 0.66, sin(angle) * 0.17]
                head.addChild(spike)
            }
        }
        return Robot(layout: agent, root: root, body: body, limbs: limbs, eyes: eyes, mouth: mouth, phase: Float(index))
    }

    @MainActor
    final class Robot {
        let layout: VisionAOfficeLayout.Agent
        let root: Entity
        private let body: Entity
        private let limbs: [Entity]
        private let eyes: [ModelEntity]
        private let mouth: ModelEntity
        private let phase: Float
        private let route: [SIMD2<Float>]
        private var waypoint = 0
        private var visiting = false
        private var heading: Float

        init(layout: VisionAOfficeLayout.Agent, root: Entity, body: Entity, limbs: [Entity],
             eyes: [ModelEntity], mouth: ModelEntity, phase: Float) {
            self.layout = layout
            self.root = root
            self.body = body
            self.limbs = limbs
            self.eyes = eyes
            self.mouth = mouth
            self.phase = phase
            self.route = VisionAOfficeLayout.routeToSarah(layout)
            self.heading = -layout.side * .pi / 2
            root.orientation = simd_quatf(angle: heading, axis: [0, 1, 0])
        }

        func update(delta: Float, time: Float, visit: Bool, speaking: Bool, animate: Bool) {
            if visit != visiting {
                // Invert the current leg so a cancelled request never crosses a wall.
                waypoint = max(0, min(route.count - 1, waypoint + (visit ? 1 : -1)))
                visiting = visit
            }
            if !animate {
                waypoint = visit ? route.count - 1 : 0
                root.position = [route[waypoint].x, 0, route[waypoint].y]
            }
            let target = route[waypoint]
            let offset = target - SIMD2(root.position.x, root.position.z)
            let distance = simd_length(offset)
            let walking = animate && distance > 0.01
            let desired: Float
            if walking {
                let next = SIMD2(root.position.x, root.position.z) + offset / distance * min(distance, 3.8 * delta)
                root.position = [next.x, 0, next.y]
                desired = atan2(offset.x, offset.y)
            } else {
                if animate {
                    root.position = [target.x, 0, target.y]
                    waypoint = min(route.count - 1, max(0, waypoint + (visiting ? 1 : -1)))
                }
                desired = visiting || speaking ? 0 : -layout.side * .pi / 2
            }
            let turn = atan2(sin(desired - heading), cos(desired - heading))
            heading += animate ? turn * min(1, delta * 10) : turn
            root.orientation = simd_quatf(angle: heading, axis: [0, 1, 0])
            let stride = walking ? sin(time * 13) * 0.55 : 0
            for (index, limb) in limbs.enumerated() {
                let swing = (index == 0 || index == 3) ? stride : -stride
                limb.orientation = simd_quatf(angle: swing, axis: [1, 0, 0])
            }
            body.position.y = walking ? abs(stride) * 0.17 : 0
            let blink = animate && (time + phase * 0.73).truncatingRemainder(dividingBy: 4.7) > 4.56
            for eye in eyes {
                eye.scale.y = blink ? 0.15 : 1
            }
            mouth.scale.y = speaking && animate ? 1 + abs(sin(time * 17)) * 1.8 : 1
        }
    }
}
