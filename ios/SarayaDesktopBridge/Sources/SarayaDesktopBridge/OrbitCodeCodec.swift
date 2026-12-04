import Foundation

public struct OrbitCodePayload: Codable, Equatable, Sendable {
    public let host: String
    public let port: Int
    /// First 128 bits of the SHA-256 certificate fingerprint; only for first-contact bootstrap.
    public let certificatePrefix: String
    public let secret: String
    public init(host: String, port: Int, certificatePrefix: String, secret: String) {
        self.host = host; self.port = port; self.certificatePrefix = certificatePrefix; self.secret = secret
    }
}

/// Saraya Orbit v1. Exact wire format and geometry are shared with orbit-code.ts.
/// A shortened RS(53,45) code repairs up to four byte errors before CRC and LAN validation.
public enum OrbitCodeCodec {
    private static let markers = [[1, 1, 1, 0, 1, 0, 0, 1, 0, 1, 1, 0], [1, 0, 1, 1, 0, 0, 1, 1, 1, 0, 0, 1]]
    private static let tables: (exp: [Int], log: [Int]) = {
        var powers = [Int](repeating: 0, count: 512), logs = [Int](repeating: 0, count: 256), value = 1
        for index in 0..<255 {
            powers[index] = value; logs[value] = index
            value <<= 1; if value & 0x100 != 0 { value ^= 0x11d }
        }
        for index in 255..<512 { powers[index] = powers[index - 255] }
        return (powers, logs)
    }()
    private static func multiply(_ a: Int, _ b: Int) -> Int { a == 0 || b == 0 ? 0 : tables.exp[tables.log[a] + tables.log[b]] }
    private static func divide(_ a: Int, _ b: Int) -> Int {
        guard a != 0, b != 0 else { return 0 }
        return tables.exp[(tables.log[a] - tables.log[b] + 255) % 255]
    }
    private static func alpha(_ power: Int) -> Int { tables.exp[((power % 255) + 255) % 255] }
    private static func descending(_ values: [Int], _ x: Int) -> Int {
        var result = 0; for value in values { result = multiply(result, x) ^ value }; return result
    }
    private static func ascending(_ values: [Int], _ x: Int) -> Int { descending(Array(values.reversed()), x) }
    private static func correct(_ input: [UInt8]) -> [UInt8]? {
        guard input.count == 53 else { return nil }
        var frame = input.map(Int.init)
        let syndromes = (0..<8).map { descending(frame, alpha($0)) }
        if syndromes.allSatisfy({ $0 == 0 }) { return input }
        var locator = [Int](repeating: 0, count: 9); locator[0] = 1
        var previous = locator, degree = 0, distance = 1, previousDiscrepancy = 1
        for index in 0..<8 {
            var discrepancy = syndromes[index]
            if degree > 0 { for item in 1...degree { discrepancy ^= multiply(locator[item], syndromes[index - item]) } }
            if discrepancy == 0 { distance += 1; continue }
            let original = locator, factor = divide(discrepancy, previousDiscrepancy)
            if distance <= 8 { for item in 0...(8 - distance) { locator[item + distance] ^= multiply(factor, previous[item]) } }
            if 2 * degree <= index {
                degree = index + 1 - degree; previous = original; previousDiscrepancy = discrepancy; distance = 1
            } else { distance += 1 }
        }
        guard degree >= 1, degree <= 4 else { return nil }
        locator = Array(locator.prefix(degree + 1))
        var positions: [Int] = [], locations: [Int] = []
        for index in 0..<53 {
            let location = alpha(52 - index)
            if ascending(locator, divide(1, location)) == 0 { positions.append(index); locations.append(location) }
        }
        guard positions.count == degree else { return nil }
        var matrix = (0..<degree).map { row in locations.map { row == 0 ? 1 : alpha(tables.log[$0] * row) } + [syndromes[row]] }
        for column in 0..<degree {
            guard let pivot = (column..<degree).first(where: { matrix[$0][column] != 0 }) else { return nil }
            matrix.swapAt(column, pivot)
            let divisor = matrix[column][column]
            for item in column...degree { matrix[column][item] = divide(matrix[column][item], divisor) }
            for row in 0..<degree where row != column {
                let factor = matrix[row][column]
                for item in column...degree { matrix[row][item] ^= multiply(factor, matrix[column][item]) }
            }
        }
        for index in 0..<degree { frame[positions[index]] ^= matrix[index][degree] }
        guard (0..<8).allSatisfy({ descending(frame, alpha($0)) == 0 }) else { return nil }
        return frame.map(UInt8.init)
    }
    private static func crc32(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        var result: UInt32 = 0xffffffff
        for byte in bytes {
            result ^= UInt32(byte)
            for _ in 0..<8 { result = (result >> 1) ^ (result & 1 != 0 ? 0xedb88320 : 0) }
        }
        return result ^ 0xffffffff
    }
    private static func local(_ ip: [UInt8]) -> Bool {
        ip.count == 4 && (ip[0] == 10 || ip[0] == 127 || (ip[0] == 192 && ip[1] == 168) ||
            (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) || (ip[0] == 169 && ip[1] == 254))
    }
    public static func decodeFrame(_ input: [UInt8]) -> OrbitCodePayload? {
        guard let frame = correct(input), frame[0] == 0x53, frame[1] == 0x52, frame[2] == 1 else { return nil }
        let expected = (UInt32(frame[41]) << 24) | (UInt32(frame[42]) << 16) | (UInt32(frame[43]) << 8) | UInt32(frame[44])
        guard crc32(frame[0..<41]) == expected else { return nil }
        let ip = Array(frame[3..<7]), port = (Int(frame[7]) << 8) | Int(frame[8])
        guard local(ip), port > 0 else { return nil }
        let certificate = frame[9..<25].map { String(format: "%02x", $0) }.joined()
        let secret = Data(frame[25..<41]).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return OrbitCodePayload(host: ip.map(String.init).joined(separator: "."), port: port,
            certificatePrefix: certificate, secret: secret)
    }

    private struct Point { let x: Double; let y: Double }
    private struct Candidate { let point: Point; let area: Int; let primary: Bool }
    private static func homography(_ from: [Point], _ to: [Point]) -> [Double]? {
        var rows: [[Double]] = []
        for index in 0..<4 {
            let x = from[index].x, y = from[index].y, u = to[index].x, v = to[index].y
            rows.append([x, y, 1, 0, 0, 0, -u * x, -u * y, u])
            rows.append([0, 0, 0, x, y, 1, -v * x, -v * y, v])
        }
        for column in 0..<8 {
            var pivot = column
            if column + 1 < 8 { for row in (column + 1)..<8 where abs(rows[row][column]) > abs(rows[pivot][column]) { pivot = row } }
            guard abs(rows[pivot][column]) >= 1e-8 else { return nil }
            rows.swapAt(column, pivot)
            let divisor = rows[column][column]
            for item in column...8 { rows[column][item] /= divisor }
            for row in 0..<8 where row != column {
                let factor = rows[row][column]
                for item in column...8 { rows[row][item] -= factor * rows[column][item] }
            }
        }
        return rows.map { $0[8] }
    }
    /// Camera buffers must be copied without row padding before calling this routine.
    public static func decodeImage(luma: [UInt8], width: Int, height: Int) -> OrbitCodePayload? {
        guard width >= 80, height >= 80, width <= 4_000, height <= 4_000,
              width * height <= 4_000_000, luma.count == width * height else { return nil }
        let maximum = Double(luma.max() ?? 0)
        for factor in [0.85, 0.65, 0.45] {
            if let payload = decodeLuma(luma, width: width, height: height, threshold: max(50, maximum * factor)) { return payload }
        }
        return nil
    }
    private static func decodeLuma(_ luma: [UInt8], width: Int, height: Int, threshold: Double) -> OrbitCodePayload? {
        let count = width * height
        func sample(_ x: Double, _ y: Double) -> Double {
            guard x.isFinite, y.isFinite, x >= 0, y >= 0, x < Double(width), y < Double(height) else { return 0 }
            let ix = Int(x.rounded()), iy = Int(y.rounded())
            return ix >= 0 && iy >= 0 && ix < width && iy < height ? Double(luma[iy * width + ix]) : 0
        }
        var visited = [UInt8](repeating: 0, count: count), queue = [Int](repeating: 0, count: count)
        var candidates: [Candidate] = []
        for seed in 0..<count {
            if visited[seed] != 0 || Double(luma[seed]) < threshold { continue }
            var head = 0, tail = 1; queue[0] = seed; visited[seed] = 1
            var minX = width, minY = height, maxX = 0, maxY = 0
            while head < tail {
                let index = queue[head]; head += 1
                let x = index % width, y = index / width
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                for dy in -1...1 { for dx in -1...1 {
                    let nx = x + dx, ny = y + dy
                    if nx < 0 || ny < 0 || nx >= width || ny >= height { continue }
                    let next = ny * width + nx
                    if visited[next] == 0 && Double(luma[next]) >= threshold { visited[next] = 1; queue[tail] = next; tail += 1 }
                } }
            }
            let w = maxX - minX + 1, h = maxY - minY + 1
            if tail < 18 || w < 6 || h < 6 || Double(w) / Double(h) < 0.45 || Double(w) / Double(h) > 2.2 || Double(w) > Double(width) * 0.18 || Double(h) > Double(height) * 0.18 { continue }
            let x = Double(minX + maxX) / 2, y = Double(minY + maxY) / 2
            if sample(x, y) < threshold { continue }
            var black = 0, white = 0
            for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                if sample(x + dx * Double(w) * 0.20, y + dy * Double(h) * 0.20) < threshold * 0.7 { black += 1 }
                if sample(x + dx * Double(w) * 0.37, y + dy * Double(h) * 0.37) >= threshold { white += 1 }
            }
            if black >= 3 && white >= 3 {
                candidates.append(Candidate(point: Point(x: x, y: y), area: tail, primary: true))
            } else if white >= 3 && w >= 10 && h >= 10 && Double(w) / Double(h) >= 0.65 &&
                        Double(w) / Double(h) <= 1.55 && Double(tail) / Double(w * h) >= 0.55 {
                // Screen bloom can fill a locator's dark annulus. These fallback
                // blobs still require valid marker bits, Reed-Solomon and CRC.
                candidates.append(Candidate(point: Point(x: x, y: y), area: tail, primary: false))
            }
        }
        candidates.sort {
            if $0.primary != $1.primary { return $0.primary }
            return $0.area > $1.area
        }
        candidates = Array(candidates.prefix(12))
        guard candidates.count >= 4 else { return nil }
        let canonical = [Point(x: 192, y: 21), Point(x: 363, y: 192), Point(x: 192, y: 363), Point(x: 21, y: 192)]
        for a in 0..<(candidates.count - 3) { for b in (a + 1)..<(candidates.count - 2) {
            for c in (b + 1)..<(candidates.count - 1) { for d in (c + 1)..<candidates.count {
                var points = [candidates[a].point, candidates[b].point, candidates[c].point, candidates[d].point]
                let cx = points.reduce(0) { $0 + $1.x } / 4, cy = points.reduce(0) { $0 + $1.y } / 4
                points.sort { atan2($0.y - cy, $0.x - cx) < atan2($1.y - cy, $1.x - cx) }
                var area = 0.0, convex = true
                for index in 0..<4 {
                    let p = points[index], q = points[(index + 1) % 4], r = points[(index + 2) % 4]
                    area += p.x * q.y - q.x * p.y
                    if (q.x - p.x) * (r.y - q.y) - (q.y - p.y) * (r.x - q.x) <= 0 { convex = false }
                }
                if !convex || area < max(1600, Double(count) * 0.008) { continue }
                for mirror in 0..<2 { for rotation in 0..<4 {
                    let ordered = (0..<4).map { points[(rotation + (mirror == 1 ? -$0 + 4 : $0)) % 4] }
                    guard let h = homography(canonical, ordered) else { continue }
                    func readBit(_ ring: Int, _ slot: Int) -> Int {
                        let angle = -Double.pi / 2 + Double(slot) * Double.pi * 2 / 224
                        let radius = ring == 0 ? 144.0 : 116.0
                        let x = 192 + radius * cos(angle), y = 192 + radius * sin(angle)
                        var value = 0.0
                        for (dx, dy) in [(0.0, 0.0), (-0.35, 0.0), (0.35, 0.0), (0.0, -0.35), (0.0, 0.35)] {
                            let denominator = h[6] * (x + dx) + h[7] * (y + dy) + 1
                            value += sample((h[0] * (x + dx) + h[1] * (y + dy) + h[2]) / denominator,
                                (h[3] * (x + dx) + h[4] * (y + dy) + h[5]) / denominator)
                        }
                        return value / 5 >= threshold ? 1 : 0
                    }
                    // Prune false geometry before reading the 424 payload bits.
                    var markerErrors = 0
                    markerProbe: for ring in 0..<2 { for slot in 0..<12 {
                        if readBit(ring, slot) != markers[ring][slot] {
                            markerErrors += 1
                            if markerErrors > 4 { break markerProbe }
                        }
                    } }
                    if markerErrors > 4 { continue }
                    var bits: [Int] = []
                    for ring in 0..<2 { for slot in 12..<224 { bits.append(readBit(ring, slot)) } }
                    var frame = [UInt8](repeating: 0, count: 53)
                    for index in 0..<bits.count { frame[index >> 3] |= UInt8(bits[index] << (7 - (index & 7))) }
                    if let payload = decodeFrame(frame) { return payload }
                } }
            } }
        } }
        return nil
    }
}

// Optical layout shared with docs/pairing-protocol/prototype.html.
enum AppleRingReader {
    static func decode(luma: [UInt8], width: Int, height: Int) -> Data? {
        guard width > 0, height > 0, luma.count == width * height else { return nil }
        let step = max(1, (max(width, height) + 639) / 640)
        let w = width / step, h = height / step
        guard w > 12, h > 12 else { return nil }
        var plane = [UInt8](); plane.reserveCapacity(w * h)
        for y in 0..<h { for x in 0..<w { plane.append(luma[y * step * width + x * step]) } }
        let cutoff = Int(plane.max() ?? 0) * 3 / 4
        var visited = [Bool](repeating: false, count: plane.count)
        var candidates = [(Int, Int, Int, Int)]()
        for start in plane.indices where !visited[start] && Int(plane[start]) > cutoff {
            var queue = [start], cursor = 0
            visited[start] = true
            var left = start % w, right = left, top = start / w, bottom = top
            while cursor < queue.count {
                let pos = queue[cursor], x = pos % w, y = pos / w
                cursor += 1
                left = min(left,x); right = max(right,x); top = min(top,y); bottom = max(bottom,y)
                func enqueue(_ next: Int) {
                    if !visited[next] && Int(plane[next]) > cutoff { visited[next] = true; queue.append(next) }
                }
                if x > 0 { enqueue(pos - 1) }; if x + 1 < w { enqueue(pos + 1) }
                if y > 0 { enqueue(pos - w) }; if y + 1 < h { enqueue(pos + w) }
            }
            let dx = right-left+1, dy = bottom-top+1, fill = Double(queue.count)/Double(dx*dy)
            if dx >= 12 && abs(dx-dy) <= max(2,dx/8) && (0.48...0.88).contains(fill) {
                candidates.append((left,top,dx,dy))
            }
        }
        for (left,top,dx,dy) in candidates.sorted(by: { $0.2 > $1.2 }).prefix(12) {
            let cx = Double(left)+Double(dx-1)/2, cy = Double(top)+Double(dy-1)/2
            let sx = Double(dx)/256, sy = Double(dy)/256
            // The outer ring must fit even after the coordinates are rounded to pixels.
            guard cx-475*sx >= 0, cx+475*sx <= Double(w-1),
                  cy-475*sy >= 0, cy+475*sy <= Double(h-1) else { continue }
            let radii = [185,243,301,359,417,475], counts = [16,24,32,40,48,56]
            // Sample each ring once, then rotate the sampling index. Reject an angle
            // as soon as its marker, checksum or alternating padding disagrees.
            let samples = radii.map { r in (0..<720).map { i -> UInt8 in
                let angle = Double(i) * .pi/360 - .pi/2
                let x = Int((cx+Double(r)*sx*cos(angle)).rounded())
                let y = Int((cy+Double(r)*sy*sin(angle)).rounded())
                return plane[y*w+x]
            }}
            let sorted = samples.flatMap { $0 }.sorted()
            let lo = Int(sorted[sorted.count/20]), hi = Int(sorted[sorted.count*19/20])
            guard hi-lo > 30 else { continue }
            let threshold = lo + (hi-lo)*72/100
            for orientation in 0..<1440 {
                let shift = orientation % 720, direction = orientation < 720 ? 1 : -1
                var bytes = [UInt8](repeating: 0, count: 15), bit = 0, badPadding = 0, valid = true
                for (ring,count) in counts.enumerated() {
                    for slot in 0..<count {
                        let index = (720 + shift + direction * Int(((Double(slot)+0.5)*720/Double(count)).rounded())) % 720
                        let value = Int(samples[ring][index]) > threshold ? 1 : 0
                        if bit < 120 { bytes[bit/8] |= UInt8(value << (7-bit%8)) }
                        else if value != bit%2 { badPadding += 1 }
                        bit += 1
                        if bit == 8 && bytes[0] != 0x53 { valid = false; break }
                    }
                    if !valid { break }
                }
                guard valid && badPadding <= 4 else { continue }
                var crc: UInt16 = 0xffff
                for byte in bytes.prefix(13) {
                    crc ^= UInt16(byte)<<8
                    for _ in 0..<8 { crc = (crc & 0x8000 == 0) ? crc << 1 : (crc << 1) ^ 0x1021 }
                }
                if UInt8(crc>>8) == bytes[13] && UInt8(truncatingIfNeeded: crc) == bytes[14] {
                    return Data(bytes[1..<13])
                }
            }
        }
        return nil
    }
}
