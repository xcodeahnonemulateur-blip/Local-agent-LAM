import Foundation
import simd

/// Original bureau-ovale/src/data.js coordinates, shared by the native scene and navigation.
enum VisionAOfficeLayout {
    struct Room {
        let id: String
        let center: SIMD2<Float>
        let size: SIMD2<Float>
        let side: Float
        let floor: UInt32
        let accent: UInt32
    }
    struct Agent {
        let id: String
        let home: SIMD2<Float>
        let side: Float
        let detour: Float
        let room: String
        let color: UInt32
    }
    static let ovalRadii = SIMD2<Float>(4.4, 3.4)
    static let deskZ: Float = -1.45
    static let rooms: [Room] = [
        .init(id: "trad", center: .init(-9.5,-5.5), size: .init(7,5.5), side: -1, floor: 0xd9b98f, accent: 0xf59e0b),
        .init(id: "dev", center: .init(9.5,-5.5), size: .init(7,5.5), side: 1, floor: 0xc9d3dc, accent: 0x38a8f5),
        .init(id: "rech", center: .init(9.5,5.75), size: .init(7,5.5), side: 1, floor: 0xd6c4a6, accent: 0x10b981),
        .init(id: "studio", center: .init(-9.5,5.75), size: .init(7,5.5), side: -1, floor: 0xe3d2c7, accent: 0x8b5cf6)
    ]
    static let agents: [Agent] = [
        .init(id: "sarah", home: .init(0,-2.35), side: 0, detour: 0, room: "", color: 0xff5fa2),
        .init(id: "yohan", home: .init(-11.1,-5.5), side: -1, detour: 1.2, room: "trad", color: 0xf59e0b),
        .init(id: "raphael", home: .init(11.1,-5.5), side: 1, detour: 1.2, room: "dev", color: 0x38a8f5),
        .init(id: "tom", home: .init(11.1,5.75), side: 1, detour: -1.2, room: "rech", color: 0x10b981),
        .init(id: "nathan", home: .init(-11.1,4.55), side: -1, detour: -1.2, room: "studio", color: 0x8b5cf6),
        .init(id: "ethel", home: .init(-11.1,6.95), side: -1, detour: 1.2, room: "studio", color: 0x3b6cf6)
    ]
    static func routeToSarah(_ agent: Agent) -> [SIMD2<Float>] {
        guard let room = rooms.first(where: { $0.id == agent.room }) else { return [agent.home] }
        let s = agent.side
        let inner = s * (abs(room.center.x) - room.size.x / 2)
        return [agent.home, .init(agent.home.x, agent.home.y + agent.detour),
                .init(inner + s * 1.2, agent.home.y + agent.detour),
                .init(inner + s * 0.9, room.center.y),
                .init(inner - s * 0.9, room.center.y),
                .init(s * 5.2, 0), .init(s * 3.5, 0), .init(s * 0.95, -0.1)]
    }
}
