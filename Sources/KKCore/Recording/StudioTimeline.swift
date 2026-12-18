import Foundation

/// 仅在本次录制的预览窗口内存中保留，位置为视频左上原点的归一化坐标。
public struct StudioTimeline {
    public struct Sample {
        public let time: Double
        public let point: CGPoint
    }
    public private(set) var cursor = [Sample]()
    public private(set) var clicks = [Sample]()
    public var replacesCursor: Bool
    public var showClicks: Bool

    public init(replacesCursor: Bool = false, showClicks: Bool = false) {
        self.replacesCursor = replacesCursor
        self.showClicks = showClicks
    }

    public mutating func record(_ point: CGPoint, at time: Double, clicked: Bool) {
        guard time.isFinite, time >= 0, time >= (cursor.last?.time ?? 0) else { return }
        let inside = (0...1).contains(point.x) && (0...1).contains(point.y)
        let sample = Sample(time: time, point: inside ? point : CGPoint(x: -1, y: -1))
        if replacesCursor && (cursor.last == nil || time - (cursor.last?.time ?? 0) >= 1.0 / 60 || clicked) {
            cursor.append(sample)
        }
        if clicked && inside { clicks.append(sample) }
    }

    // 二分查找，避免视频时长影响每帧渲染开销。
    private func index(_ samples: [Sample], at time: Double) -> Int {
        var lo = 0, hi = samples.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].time <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo - 1
    }

    public func pointer(at time: Double, smooth: Bool) -> CGPoint? {
        let i = index(cursor, at: time)
        guard i >= 0, cursor[i].point.x >= 0 else { return nil }
        if !smooth { return cursor[i].point }
        var x = 0.0, y = 0.0, sum = 0.0
        for j in max(0, i - 6)...min(cursor.count - 1, i + 6) {
            let s = cursor[j]
            let weight = 1 - abs(s.time - time) / 0.105
            guard s.point.x >= 0, weight > 0 else { continue }
            x += Double(s.point.x) * weight
            y += Double(s.point.y) * weight
            sum += weight
        }
        return sum > 0 ? CGPoint(x: x / sum, y: y / sum) : cursor[i].point
    }

    public func lastClick(at time: Double) -> Sample? {
        let i = index(clicks, at: time)
        return i < 0 ? nil : clicks[i]
    }

    /// 相邻点击之间平滑移动镜头，边缘夹紧，避免露出画面外区域。
    public func zoom(at time: Double, factor: Double) -> (scale: Double, center: CGPoint) {
        let neutral = (1.0, CGPoint(x: 0.5, y: 0.5))
        let i = index(clicks, at: time + 0.32)
        guard factor > 1, i >= 0 else { return neutral }
        func ease(_ t: Double) -> Double {
            let v = min(1, max(0, t))
            return v * v * (3 - 2 * v)
        }
        func strength(_ s: Sample) -> Double {
            ease((time - s.time + 0.32) / 0.42) * ease((s.time + 1.9 - time) / 0.48)
        }
        let event = clicks[i]
        var center = event.point
        var value = strength(event)
        if i > 0 && strength(clicks[i - 1]) > 0 {
            let from = clicks[i - 1].point
            let blend = ease((time - event.time + 0.32) / 0.42)
            center = CGPoint(x: from.x + (center.x - from.x) * blend, y: from.y + (center.y - from.y) * blend)
            value = max(value, strength(clicks[i - 1]))
        }
        let scale = 1 + (factor - 1) * value
        let half = 0.5 / scale
        return (scale, CGPoint(x: max(half, min(1 - half, center.x)), y: max(half, min(1 - half, center.y))))
    }
}
