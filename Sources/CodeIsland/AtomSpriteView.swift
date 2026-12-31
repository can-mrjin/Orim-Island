import AppKit
import Foundation
import ImageIO
import SwiftUI

/// Selectable mascot skin for Google Antigravity / Gemini agents.
/// Sprite sheets adapted from https://github.com/Arnav8452/atom (MIT License).
enum AtomSkin: String, CaseIterable, Identifiable {
    case classic
    case atom
    case chibi
    case baseQT = "base-qt"
    case neonCat = "neon-cat"
    case madScientist = "mad-scientist"
    case v2

    var id: String { rawValue }

    init(storedValue: String?) {
        self = storedValue.flatMap(AtomSkin.init(rawValue:)) ?? .atom
    }

    var displayName: String {
        switch self {
        case .classic: return "默认星标"
        case .atom: return "Atom"
        case .chibi: return "Chibi Q版"
        case .baseQT: return "Base QT"
        case .neonCat: return "Neon Cat"
        case .madScientist: return "Scientist"
        case .v2: return "V2"
        }
    }

    var isSpriteSkin: Bool { self != .classic }
}

private struct AtomSpriteMeta: Decodable {
    let w: Int
    let h: Int
    let cols: Int
    let durations: [Int]
    let loop: [Int]?
}

private struct AtomSpriteSheet {
    let frames: [CGImage]
    let loopStart: Int
    let loopEnd: Int
    /// Cumulative end times (seconds) for frames in `loopStart...loopEnd`.
    let loopCumulativeEnd: [Double]
    let loopTotalDuration: Double

    init(frames: [CGImage], durationsSec: [Double], loopStart: Int, loopEnd: Int) {
        self.frames = frames
        let start = max(0, min(loopStart, max(0, frames.count - 1)))
        let end = max(start, min(loopEnd, max(0, frames.count - 1)))
        self.loopStart = start
        self.loopEnd = end

        var total = 0.0
        var ends: [Double] = []
        if !frames.isEmpty {
            ends.reserveCapacity(end - start + 1)
            for idx in start...end {
                let d = durationsSec.indices.contains(idx) ? durationsSec[idx] : 0.1
                total += d
                ends.append(total)
            }
        }
        self.loopCumulativeEnd = ends
        self.loopTotalDuration = total
    }

    func frameIndex(at elapsed: Double) -> Int {
        guard !frames.isEmpty else { return 0 }
        guard loopTotalDuration > 0, !loopCumulativeEnd.isEmpty else { return loopStart }
        var t = elapsed.truncatingRemainder(dividingBy: loopTotalDuration)
        if t < 0 { t += loopTotalDuration }
        // Binary search on cumulative end times
        var lo = 0
        var hi = loopCumulativeEnd.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if t < loopCumulativeEnd[mid] {
                hi = mid
            } else {
                lo = mid + 1
            }
        }
        return loopStart + lo
    }
}

/// Selectable mascot skin for Codex (OpenAI) agents.
/// Sprite sheets adapted from https://github.com/crafter-station/petdex (MIT License).
enum CodexSkin: String, CaseIterable, Identifiable {
    case classic
    case cloud
    case boba
    case silverKitten = "silver-kitten"
    case zodiacSheep = "zodiac-sheep"

    var id: String { rawValue }

    init(storedValue: String?) {
        self = storedValue.flatMap(CodexSkin.init(rawValue:)) ?? .cloud
    }

    var displayName: String {
        switch self {
        case .classic: return "默认云朵"
        case .cloud: return "Cloud"
        case .boba: return "Boba"
        case .silverKitten: return "银虎斑猫"
        case .zodiacSheep: return "小羊"
        }
    }

    var isSpriteSkin: Bool { self != .classic }
}

private enum AtomSpriteCache {
    private static let lock = NSLock()
    private static var cache: [String: AtomSpriteSheet] = [:]
    private static var missingKeys: Set<String> = []

    static func sheet(folder: String = "AtomSkins", skin: String, state: String) -> AtomSpriteSheet? {
        let key = "\(folder)/\(skin)/\(state)"
        lock.lock()
        if let hit = cache[key] {
            lock.unlock()
            return hit
        }
        if missingKeys.contains(key) {
            lock.unlock()
            return nil
        }
        lock.unlock()

        guard let loaded = loadSheet(folder: folder, skin: skin, state: state) else {
            lock.lock()
            missingKeys.insert(key)
            lock.unlock()
            return nil
        }
        lock.lock()
        cache[key] = loaded
        lock.unlock()
        return loaded
    }

    private static func resourceURL(folder: String, skin: String, state: String, ext: String) -> URL? {
        Bundle.appModule.url(forResource: state, withExtension: ext, subdirectory: "Resources/\(folder)/\(skin)")
            ?? Bundle.appModule.url(forResource: state, withExtension: ext, subdirectory: "\(folder)/\(skin)")
    }

    private static func loadSheet(folder: String, skin: String, state: String) -> AtomSpriteSheet? {
        guard let imgURL = resourceURL(folder: folder, skin: skin, state: state, ext: "webp"),
              let jsonURL = resourceURL(folder: folder, skin: skin, state: state, ext: "json"),
              let metaData = try? Data(contentsOf: jsonURL),
              let meta = try? JSONDecoder().decode(AtomSpriteMeta.self, from: metaData),
              meta.w > 0, meta.h > 0, meta.cols > 0,
              let src = CGImageSourceCreateWithURL(imgURL as CFURL, nil),
              let atlas = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }

        let rows = max(1, atlas.height / meta.h)
        let maxCount = min(meta.durations.count, meta.cols * rows)
        var frames: [CGImage] = []
        frames.reserveCapacity(maxCount)

        for i in 0..<maxCount {
            let col = i % meta.cols
            let row = i / meta.cols
            let rect = CGRect(x: col * meta.w, y: row * meta.h, width: meta.w, height: meta.h)
            guard let crop = atlas.cropping(to: rect) else { continue }
            frames.append(crop)
        }
        guard !frames.isEmpty else { return nil }

        // Auto-trim shared transparent margins across frames so every skin
        // fills its notch/card slot sharply instead of appearing tiny.
        let tightFrames = trimTransparentMargins(frames: frames, width: meta.w, height: meta.h)

        let durationsSec = meta.durations.prefix(tightFrames.count).map { max(0.03, Double($0) / 1000.0) }
        let loopStart = meta.loop.flatMap { $0.count >= 2 ? $0[0] : nil } ?? 0
        let loopEnd = meta.loop.flatMap { $0.count >= 2 ? $0[1] : nil } ?? (tightFrames.count - 1)
        return AtomSpriteSheet(frames: tightFrames, durationsSec: durationsSec, loopStart: loopStart, loopEnd: loopEnd)
    }

    private static func trimTransparentMargins(frames: [CGImage], width: Int, height: Int) -> [CGImage] {
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1

        // Sample up to 10 evenly spaced frames with 2px stride (4x fewer pixel reads)
        // to compute the union content box quickly without losing crop accuracy.
        let step = max(1, frames.count / 10)
        for idx in stride(from: 0, to: frames.count, by: step) {
            let img = frames[idx]
            guard let data = img.dataProvider?.data,
                  let ptr = CFDataGetBytePtr(data) else { continue }
            let bpp = img.bitsPerPixel / 8
            guard bpp >= 4 else { continue }
            let bpr = img.bytesPerRow
            for y in stride(from: 0, to: img.height, by: 2) {
                let rowBase = y * bpr
                for x in stride(from: 0, to: img.width, by: 2) {
                    if ptr[rowBase + x * bpp + (bpp - 1)] > 16 {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                        if y < minY { minY = y }
                        if y > maxY { maxY = y }
                    }
                }
            }
        }

        guard maxX >= minX, maxY >= minY else { return frames }
        let pad = 3
        let x0 = max(0, minX - pad)
        let y0 = max(0, minY - pad)
        let x1 = min(width - 1, maxX + pad)
        let y1 = min(height - 1, maxY + pad)
        let cropRect = CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
        return frames.compactMap { $0.cropping(to: cropRect) }
    }
}

/// Renders crisp pixel-art sprite sheets from `Arnav8452/atom` (MIT) with
/// integer-safe nearest-neighbor scaling and shared `MascotTimeline` gating.
struct AtomSpriteView: View {
    let skin: AtomSkin
    let status: MascotAgentStatus
    var size: CGFloat = 27
    var isCompleted: Bool = false

    private var stateName: String {
        switch status {
        case .idle:
            return isCompleted ? "done" : "idle"
        case .processing:
            return "thinking"
        case .running:
            return "typing"
        case .waitingApproval, .waitingQuestion:
            return "asking"
        }
    }

    var body: some View {
        if skin.isSpriteSkin,
           let sheet = AtomSpriteCache.sheet(folder: "AtomSkins", skin: skin.rawValue, state: stateName) {
            MascotTimeline(interval: 0.08, staticTime: 0.8) { t in
                let idx = sheet.frameIndex(at: t)
                let frame = sheet.frames[idx]
                Image(decorative: frame, scale: 1.0)
                    .resizable()
                    .interpolation(.none)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size * 1.24, height: size * 1.24)
            }
            .frame(width: size, height: size)
        } else {
            GeminiView(status: status, size: size)
        }
    }
}

/// Renders crisp pixel-art Codex sprite sheets adapted from `crafter-station/petdex` (MIT),
/// sharing `AtomSpriteCache` and `MascotTimeline` gating with `AtomSpriteView`.
struct CodexSpriteView: View {
    let skin: CodexSkin
    let status: MascotAgentStatus
    var size: CGFloat = 27
    var isCompleted: Bool = false

    private var stateName: String {
        switch status {
        case .idle:
            return isCompleted ? "done" : "idle"
        case .processing:
            return "thinking"
        case .running:
            return "typing"
        case .waitingApproval, .waitingQuestion:
            return "asking"
        }
    }

    var body: some View {
        if skin.isSpriteSkin,
           let sheet = AtomSpriteCache.sheet(folder: "CodexSkins", skin: skin.rawValue, state: stateName) {
            MascotTimeline(interval: 0.08, staticTime: 0.8) { t in
                let idx = sheet.frameIndex(at: t)
                let frame = sheet.frames[idx]
                Image(decorative: frame, scale: 1.0)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size * 1.18, height: size * 1.18)
            }
            .frame(width: size, height: size)
        } else {
            DexView(status: status, size: size)
        }
    }
}
