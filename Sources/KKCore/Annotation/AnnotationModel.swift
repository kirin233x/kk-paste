import CoreGraphics
import Foundation

public enum AnnotationTool: String, Codable, CaseIterable, Identifiable {
    case select
    case rect, ellipse, line, polyline, arrow, pen, marker
    case mosaic, blur, text, eraser, counter, magnifier, spotlight, blackout
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blackout: return "纯黑遮盖"
        case .spotlight: return "聚光灯"
        case .select: return "选择"
        case .rect: return "矩形"
        case .ellipse: return "椭圆"
        case .line: return "直线"
        case .polyline: return "折线"
        case .arrow: return "箭头"
        case .pen: return "画笔"
        case .marker: return "记号笔"
        case .mosaic: return "马赛克"
        case .blur: return "模糊"
        case .text: return "文本"
        case .eraser: return "橡皮擦"
        case .counter: return "序号"
        case .magnifier: return "放大镜"
        }
    }

    public var symbol: String {
        switch self {
        case .blackout: return "rectangle.fill"
        case .spotlight: return "lightbulb"
        case .select: return "cursorarrow"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .polyline: return "point.topleft.down.to.point.bottomright.curvepath"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil.tip"
        case .marker: return "highlighter"
        case .mosaic: return "checkerboard.rectangle"
        case .blur: return "aqi.medium"
        case .text: return "textformat"
        case .eraser: return "eraser"
        case .counter: return "1.circle"
        case .magnifier: return "plus.magnifyingglass"
        }
    }

    /// 线条类工具（不支持旋转）。
    public var isLineLike: Bool { [.line, .polyline, .arrow, .pen].contains(self) }
    /// 支持矩形 / 椭圆 / 自由形状切换的区域工具。
    public var supportsAreaShape: Bool { [.marker, .mosaic, .blur, .eraser].contains(self) }
    /// 叠加在已有内容上使用的工具：在已有标注上按下时新建，而不是去拖动那个标注。
    /// 橡皮擦、马赛克、模糊、荧光笔、画笔本来就是要盖在别的东西上画的。
    public var drawsOverExisting: Bool { [.pen, .marker, .mosaic, .blur, .eraser, .spotlight, .blackout].contains(self) }
}

public enum DashStyle: String, Codable, CaseIterable, Identifiable {
    case solid, dashed, dotted
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .solid: return "实线"
        case .dashed: return "虚线"
        case .dotted: return "点线"
        }
    }
    /// 以线宽为单位的虚线模式。
    public func pattern(lineWidth w: CGFloat) -> [CGFloat] {
        switch self {
        case .solid: return []
        case .dashed: return [max(4, w * 3), max(3, w * 2)]
        case .dotted: return [0.01, max(2, w * 2)]
        }
    }
}

/// 区域工具的形状。
public enum AreaShape: String, Codable, CaseIterable, Identifiable {
    case freehand, rect, ellipse
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .freehand: return "自由"
        case .rect: return "矩形"
        case .ellipse: return "椭圆"
        }
    }
}

public enum ArrowHead: String, Codable, CaseIterable, Identifiable {
    case filled, open, line, none
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .filled: return "实心三角"
        case .open: return "空心三角"
        case .line: return "线形"
        case .none: return "无"
        }
    }
}

public enum ArrowEnds: String, Codable, CaseIterable, Identifiable {
    case end, start, both
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .end: return "正向"
        case .start: return "反向"
        case .both: return "双向"
        }
    }
}

public enum CounterStyle: String, Codable, CaseIterable, Identifiable {
    case filled, outlined, leader
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .filled: return "实心"
        case .outlined: return "空心"
        case .leader: return "带引线"
        }
    }
}

public struct AnnotationStyle: Codable, Equatable {
    public var color = RGBAColor(r: 255, g: 59, b: 48)
    public var lineWidth: Double = 3
    public var fill: RGBAColor?
    public var dash: DashStyle = .solid
    public var cornerRadius: Double = 0
    public var bend: Double = 0
    public var arrowHead: ArrowHead = .filled
    public var arrowEnds: ArrowEnds = .end
    public var alignMarker = true
    public var areaShape: AreaShape = .rect
    public var fontName: String = ""
    public var fontSize: Double = 20
    public var textStrokeColor: RGBAColor?
    public var textStrokeWidth: Double = 0
    public var textBackground: RGBAColor?
    public var mosaicBlock: Double = 12
    public var blurRadius: Double = 10
    public var counterStyle: CounterStyle = .filled
    public var dimming: Double = 55
    public var magnification: Double = 2

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AnnotationStyle()
        color = c.value(.color, default: d.color)
        lineWidth = c.value(.lineWidth, default: d.lineWidth)
        fill = c.value(.fill, default: d.fill)
        dash = c.value(.dash, default: d.dash)
        cornerRadius = c.value(.cornerRadius, default: d.cornerRadius)
        bend = min(1, max(-1, c.value(.bend, default: d.bend)))
        arrowHead = c.value(.arrowHead, default: d.arrowHead)
        arrowEnds = c.value(.arrowEnds, default: d.arrowEnds)
        alignMarker = c.value(.alignMarker, default: d.alignMarker)
        areaShape = c.value(.areaShape, default: d.areaShape)
        fontName = c.value(.fontName, default: d.fontName)
        fontSize = c.value(.fontSize, default: d.fontSize)
        textStrokeColor = c.value(.textStrokeColor, default: d.textStrokeColor)
        textStrokeWidth = c.value(.textStrokeWidth, default: d.textStrokeWidth)
        textBackground = c.value(.textBackground, default: d.textBackground)
        mosaicBlock = c.value(.mosaicBlock, default: d.mosaicBlock)
        blurRadius = c.value(.blurRadius, default: d.blurRadius)
        counterStyle = c.value(.counterStyle, default: d.counterStyle)
        dimming = min(95, max(5, c.value(.dimming, default: d.dimming)))
        magnification = c.value(.magnification, default: d.magnification)
    }

    private enum CodingKeys: String, CodingKey {
        case color, lineWidth, fill, dash, cornerRadius, bend, arrowHead, arrowEnds, alignMarker, areaShape, fontName, fontSize
        case textStrokeColor, textStrokeWidth, textBackground, mosaicBlock, blurRadius, counterStyle, magnification, dimming
    }

    /// 工具的默认样式。
    public static func defaults(for tool: AnnotationTool) -> AnnotationStyle {
        var s = AnnotationStyle()
        switch tool {
        case .spotlight:
            s.cornerRadius = 12
        case .marker:
            s.color = RGBAColor(r: 255, g: 230, b: 0, a: 110)
            s.lineWidth = 18
            s.areaShape = .freehand
        case .mosaic, .blur, .eraser:
            s.areaShape = .rect
            s.lineWidth = 24
        case .text:
            s.fontSize = 22
        case .counter:
            s.fontSize = 16
        default:
            break
        }
        return s
    }
}

/// 一个标注对象。所有坐标为底图像素坐标（左上原点，y 向下）。
public struct Annotation: Codable, Equatable, Identifiable {
    public var id: UUID
    public var tool: AnnotationTool
    public var style: AnnotationStyle
    /// 几何点：
    /// - 矩形 / 椭圆 / 区域（矩形或椭圆形状）/ 直线 / 箭头：[起点, 终点]
    /// - 折线 / 画笔 / 自由区域：全部点
    /// - 文本：[左上角]
    /// - 序号：[圆心] 或 [圆心, 引线终点]
    /// - 放大镜：[源区域起点, 源区域终点, 放大圆心]
    public var points: [CGPoint]
    /// 旋转角（弧度，绕外接矩形中心，线条类不使用）。
    public var rotation: Double
    public var text: String
    public var counterValue: Int

    public init(id: UUID = UUID(), tool: AnnotationTool, style: AnnotationStyle, points: [CGPoint],
                rotation: Double = 0, text: String = "", counterValue: Int = 0) {
        self.id = id
        self.tool = tool
        self.style = style
        self.points = points
        self.rotation = rotation
        self.text = text
        self.counterValue = counterValue
    }

    public var supportsRotation: Bool { !tool.isLineLike && !(tool.supportsAreaShape && style.areaShape == .freehand) }

    /// 由前两点决定的矩形（标准化）。
    public var twoPointRect: CGRect {
        guard points.count >= 2 else { return CGRect(origin: points.first ?? .zero, size: .zero) }
        return CGRect(x: min(points[0].x, points[1].x), y: min(points[0].y, points[1].y),
                      width: abs(points[1].x - points[0].x), height: abs(points[1].y - points[0].y))
    }

    public var isFreehandArea: Bool { tool.supportsAreaShape && style.areaShape == .freehand }
}

/// 标注文档：标注列表（后面的在上层）+ 计数器状态。
public struct AnnotationDocument: Codable, Equatable {
    public var items: [Annotation] = []
    public var nextCounter: Int = 1

    public init() {}

    public func index(of id: UUID) -> Int? { items.firstIndex { $0.id == id } }

    public mutating func update(_ id: UUID, _ body: (inout Annotation) -> Void) {
        guard let i = index(of: id) else { return }
        body(&items[i])
    }

    public mutating func remove(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) }
    }

    /// 平移所有坐标（例如截图后裁剪到选区）。
    public func translated(by d: CGVector) -> AnnotationDocument {
        var doc = self
        for i in doc.items.indices {
            doc.items[i].points = doc.items[i].points.map { CGPoint(x: $0.x + d.dx, y: $0.y + d.dy) }
        }
        return doc
    }
}

/// 基于快照的撤销栈。
public struct UndoStack<State: Equatable> {
    public private(set) var undoStates: [State] = []
    public private(set) var redoStates: [State] = []
    public let limit: Int

    public init(limit: Int = 200) {
        self.limit = limit
    }

    public var canUndo: Bool { !undoStates.isEmpty }
    public var canRedo: Bool { !redoStates.isEmpty }

    /// 在修改前调用，记录修改前的状态。与栈顶相同则忽略。
    public mutating func record(_ state: State) {
        if undoStates.last == state { return }
        undoStates.append(state)
        if undoStates.count > limit { undoStates.removeFirst() }
        redoStates.removeAll()
    }

    public mutating func undo(current: State) -> State? {
        guard let prev = undoStates.popLast() else { return nil }
        redoStates.append(current)
        return prev
    }

    public mutating func redo(current: State) -> State? {
        guard let next = redoStates.popLast() else { return nil }
        undoStates.append(current)
        return next
    }

    public mutating func clear() {
        undoStates.removeAll()
        redoStates.removeAll()
    }
}
