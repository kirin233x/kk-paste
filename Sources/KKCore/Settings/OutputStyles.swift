import Foundation

public struct BorderStyle: Codable, Equatable {
    public var width: Double
    public var color: RGBAColor
    public init(width: Double = 2, color: RGBAColor = RGBAColor(r: 0, g: 0, b: 0)) {
        self.width = width
        self.color = color
    }
}

public struct ShadowStyle: Codable, Equatable {
    public var radius: Double
    public var offsetX: Double
    public var offsetY: Double
    public var color: RGBAColor
    public init(radius: Double = 16, offsetX: Double = 0, offsetY: Double = 6,
                color: RGBAColor = RGBAColor(r: 0, g: 0, b: 0, a: 110)) {
        self.radius = radius
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.color = color
    }
}
