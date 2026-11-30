/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room SwiftUI.framework Color, ShapeStyle, Material, Gradient, Font,
 * Path, StrokeStyle, Shape, InsettableShape, and built-in geometric shapes.
 */

import CoreGraphics
import Foundation
@_exported import KidoSwiftUIShim
@_implementationOnly import KidoSwiftUIHelpers

/* --- Color (Exact @frozen 8B ABI Layout: AnyColorBox) --- */

@usableFromInline
internal class AnyColorBox: @unchecked Sendable {
  internal let r: Double
  internal let g: Double
  internal let b: Double
  internal let a: Double
  internal let semanticTag: Int

  internal init(r: Double, g: Double, b: Double, a: Double, semanticTag: Int = 0) {
    self.r = r
    self.g = g
    self.b = b
    self.a = a
    self.semanticTag = semanticTag
  }
}

@frozen
public struct Color: Hashable, CustomStringConvertible, Sendable {
  @usableFromInline
  internal var provider: AnyColorBox

  public enum RGBColorSpace: Hashable, Sendable {
    case sRGB
    case sRGBLinear
    case displayP3
  }

  internal init(_box: AnyColorBox) {
    self.provider = _box
  }

  public init(
    _ colorSpace: Color.RGBColorSpace = .sRGB,
    red: Double,
    green: Double,
    blue: Double,
    opacity: Double = 1
  ) {
    _ = colorSpace
    self.provider = AnyColorBox(r: red, g: green, b: blue, a: opacity)
  }

  public init(
    _ colorSpace: Color.RGBColorSpace = .sRGB,
    white: Double,
    opacity: Double = 1
  ) {
    _ = colorSpace
    self.provider = AnyColorBox(r: white, g: white, b: white, a: opacity)
  }

  public init(hue: Double, saturation: Double, brightness: Double, opacity: Double = 1) {
    let safeHue = _suiFiniteD(hue, fallback: 0)
    let safeSat = max(0.0, min(1.0, _suiFiniteD(saturation, fallback: 0)))
    let safeBri = max(0.0, min(1.0, _suiFiniteD(brightness, fallback: 0)))
    let safeOp = max(0.0, min(1.0, _suiFiniteD(opacity, fallback: 1)))
    let hRaw = ((safeHue.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0) * 6.0
    let h = hRaw.isFinite ? max(0.0, min(5.999999, hRaw)) : 0.0
    let c = safeBri * safeSat
    let x = c * (1.0 - abs(h.truncatingRemainder(dividingBy: 2.0) - 1.0))
    let m = safeBri - c
    let (rr, gg, bb): (Double, Double, Double)
    switch Int(h) {
    case 0: (rr, gg, bb) = (c, x, 0)
    case 1: (rr, gg, bb) = (x, c, 0)
    case 2: (rr, gg, bb) = (0, c, x)
    case 3: (rr, gg, bb) = (0, x, c)
    case 4: (rr, gg, bb) = (x, 0, c)
    default: (rr, gg, bb) = (c, 0, x)
    }
    self.provider = AnyColorBox(r: rr + m, g: gg + m, b: bb + m, a: safeOp)
  }

  public init(nsColor: NSColor) {
    let rgba = kido_sui_rgba_from_nscolor(nsColor)
    self.provider = AnyColorBox(r: rgba.r, g: rgba.g, b: rgba.b, a: rgba.a)
  }

  public init(uiColor: UIColor) {
    let rgba = kido_sui_rgba_from_uicolor(uiColor)
    self.provider = AnyColorBox(r: rgba.r, g: rgba.g, b: rgba.b, a: rgba.a)
  }

  public init(_ uiColor: UIColor) {
    self.init(uiColor: uiColor)
  }

  public init(_ name: String, bundle: _SuiBundle? = nil) {
    var found = false
    let rgba = kido_sui_rgba_from_named_color(name, bundle, &found)
    if found {
      self.provider = AnyColorBox(r: rgba.r, g: rgba.g, b: rgba.b, a: rgba.a)
    } else {
      self.provider = AnyColorBox(r: 0.2, g: 0.55, b: 0.98, a: 1.0)
    }
  }

  internal func _resolvedRGBA(in scheme: ColorScheme = .light) -> kido_sui_rgba_t {
    if provider.semanticTag == 1 {
      // .primary
      return scheme == .dark
        ? kido_sui_rgba_t(r: 0.95, g: 0.96, b: 0.98, a: provider.a)
        : kido_sui_rgba_t(r: 0.10, g: 0.11, b: 0.13, a: provider.a)
    }
    if provider.semanticTag == 2 {
      // .secondary
      return scheme == .dark
        ? kido_sui_rgba_t(r: 0.65, g: 0.68, b: 0.74, a: provider.a)
        : kido_sui_rgba_t(r: 0.42, g: 0.45, b: 0.50, a: provider.a)
    }
    return kido_sui_rgba_t(r: provider.r, g: provider.g, b: provider.b, a: provider.a)
  }

  public func opacity(_ opacity: Double) -> Color {
    return Color(_box: AnyColorBox(
      r: provider.r, g: provider.g, b: provider.b,
      a: provider.a * opacity,
      semanticTag: provider.semanticTag
    ))
  }

  public var description: String {
    return "Color(r:\(provider.r), g:\(provider.g), b:\(provider.b), a:\(provider.a))"
  }

  public static func == (lhs: Color, rhs: Color) -> Bool {
    return lhs.provider.semanticTag == rhs.provider.semanticTag &&
      lhs.provider.r == rhs.provider.r &&
      lhs.provider.g == rhs.provider.g &&
      lhs.provider.b == rhs.provider.b &&
      lhs.provider.a == rhs.provider.a
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(provider.semanticTag)
    hasher.combine(provider.r)
    hasher.combine(provider.g)
    hasher.combine(provider.b)
    hasher.combine(provider.a)
  }

  public static let clear = Color(_box: AnyColorBox(r: 0, g: 0, b: 0, a: 0))
  public static let black = Color(_box: AnyColorBox(r: 0, g: 0, b: 0, a: 1))
  public static let white = Color(_box: AnyColorBox(r: 1, g: 1, b: 1, a: 1))
  public static let gray = Color(_box: AnyColorBox(r: 0.56, g: 0.56, b: 0.58, a: 1))
  public static let red = Color(_box: AnyColorBox(r: 1.0, g: 0.23, b: 0.19, a: 1))
  public static let green = Color(_box: AnyColorBox(r: 0.20, g: 0.78, b: 0.35, a: 1))
  public static let blue = Color(_box: AnyColorBox(r: 0.0, g: 0.48, b: 1.0, a: 1))
  public static let orange = Color(_box: AnyColorBox(r: 1.0, g: 0.58, b: 0.0, a: 1))
  public static let yellow = Color(_box: AnyColorBox(r: 1.0, g: 0.80, b: 0.0, a: 1))
  public static let pink = Color(_box: AnyColorBox(r: 1.0, g: 0.18, b: 0.33, a: 1))
  public static let purple = Color(_box: AnyColorBox(r: 0.69, g: 0.32, b: 0.87, a: 1))
  public static let indigo = Color(_box: AnyColorBox(r: 0.35, g: 0.34, b: 0.84, a: 1))
  public static let teal = Color(_box: AnyColorBox(r: 0.19, g: 0.69, b: 0.78, a: 1))
  public static let mint = Color(_box: AnyColorBox(r: 0.0, g: 0.78, b: 0.75, a: 1))
  public static let cyan = Color(_box: AnyColorBox(r: 0.20, g: 0.68, b: 0.90, a: 1))
  public static let brown = Color(_box: AnyColorBox(r: 0.64, g: 0.52, b: 0.37, a: 1))
  public static let primary = Color(_box: AnyColorBox(r: 0.10, g: 0.11, b: 0.13, a: 1, semanticTag: 1))
  public static let secondary = Color(_box: AnyColorBox(r: 0.42, g: 0.45, b: 0.50, a: 1, semanticTag: 2))
  public static let accentColor = Color(_box: AnyColorBox(r: 0.0, g: 0.48, b: 1.0, a: 1))
}

extension NSColor {
  public convenience init(_ color: Color) {
    let rgba = color._resolvedRGBA()
    self.init(
      srgbRed: CGFloat(rgba.r),
      green: CGFloat(rgba.g),
      blue: CGFloat(rgba.b),
      alpha: CGFloat(rgba.a)
    )
  }
}

extension UIColor {
  public convenience init(_ color: Color) {
    let rgba = color._resolvedRGBA()
    self.init(
      red: CGFloat(rgba.r),
      green: CGFloat(rgba.g),
      blue: CGFloat(rgba.b),
      alpha: CGFloat(rgba.a)
    )
  }
}

/* --- ShapeStyle, AnyShapeStyle, ForegroundStyle, HierarchicalShapeStyle, Material, Gradients --- */

public protocol ShapeStyle: Sendable {
  static func _makeView<S: Shape>(view: _GraphValue<_ShapeView<S, Self>>, inputs: _ViewInputs) -> _ViewOutputs
  func _apply(to shape: inout _ShapeStyle_Shape)
  static func _apply(to type: inout _ShapeStyle_ShapeType)
  associatedtype Resolved: ShapeStyle = Never
  func resolve(in environment: EnvironmentValues) -> Self.Resolved
}

extension Never: ShapeStyle {
  public typealias Resolved = Never
  public static func _makeView<S: Shape>(view: _GraphValue<_ShapeView<S, Never>>, inputs: _ViewInputs) -> _ViewOutputs {
    return _ViewOutputs()
  }
}

extension ShapeStyle where Resolved == Never {
  public func resolve(in environment: EnvironmentValues) -> Never {
    _ = environment
    fatalError("ShapeStyle.resolve(in:) should not be called directly on \(Self.self)")
  }
}

extension ShapeStyle {
  public static func _makeView<S: Shape>(view: _GraphValue<_ShapeView<S, Self>>, inputs: _ViewInputs) -> _ViewOutputs {
    return _ViewOutputs()
  }
  public func _apply(to shape: inout _ShapeStyle_Shape) {}
  public static func _apply(to type: inout _ShapeStyle_ShapeType) {}

  internal func _suiColor(in env: EnvironmentValues) -> Color? {
    if let c = self as? Color { return c }
    if let any = self as? AnyShapeStyle { return any._color(in: env) }
    if self is ForegroundStyle { return env.foregroundColor ?? .primary }
    if let h = self as? HierarchicalShapeStyle {
      let base = env.foregroundColor ?? .primary
      switch h.id {
      case 0: return base
      case 1: return base.opacity(0.65)
      case 2: return base.opacity(0.40)
      default: return base.opacity(0.22)
      }
    }
    if let m = self as? Material { return m._fallbackColor(in: env.colorScheme) }
    if let lg = self as? LinearGradient { return lg.gradient.stops.first?.color }
    if let ag = self as? AngularGradient { return ag.gradient.stops.first?.color }
    return nil
  }
}

extension Color: ShapeStyle {}

@usableFromInline
internal class AnyShapeStyleBox: @unchecked Sendable {
  internal let resolve: (EnvironmentValues) -> Color?
  internal init(_ resolve: @escaping (EnvironmentValues) -> Color?) {
    self.resolve = resolve
  }
}

@frozen
public struct AnyShapeStyle: ShapeStyle, @unchecked Sendable {
  @usableFromInline
  @frozen
  internal struct Storage: @unchecked Sendable {
    @usableFromInline
    internal var box: AnyShapeStyleBox
  }

  @usableFromInline
  internal var storage: AnyShapeStyle.Storage

  public init<S: ShapeStyle>(_ style: S) {
    self.storage = Storage(box: AnyShapeStyleBox { env in style._suiColor(in: env) })
  }

  internal func _color(in env: EnvironmentValues) -> Color? {
    return storage.box.resolve(env)
  }
}

@frozen
public struct ForegroundStyle: ShapeStyle, Sendable {
  @inlinable public init() {}
}

@frozen
public struct HierarchicalShapeStyle: ShapeStyle, Sendable {
  @usableFromInline
  internal var id: UInt32

  internal init(id: UInt32) { self.id = id }

  public static let primary = HierarchicalShapeStyle(id: 0)
  public static let secondary = HierarchicalShapeStyle(id: 1)
  public static let tertiary = HierarchicalShapeStyle(id: 2)
  public static let quaternary = HierarchicalShapeStyle(id: 3)
}

public struct Material: ShapeStyle, Sendable {
  internal let _level: UInt8
  internal init(_ level: UInt8) { self._level = level }

  public static let ultraThin = Material(0)
  public static let thin = Material(1)
  public static let regular = Material(2)
  public static let thick = Material(3)
  public static let ultraThick = Material(4)
  public static let bar = Material(5)

  internal func _fallbackColor(in scheme: ColorScheme) -> Color {
    if scheme == .dark {
      let alpha: Double
      switch _level {
      case 0: alpha = 0.085
      case 1: alpha = 0.115
      case 2: alpha = 0.145
      case 3: alpha = 0.185
      default: alpha = 0.22
      }
      return Color(red: 1.0, green: 1.0, blue: 1.0, opacity: alpha)
    }
    let alpha: Double
    switch _level {
    case 0: alpha = 0.62
    case 1: alpha = 0.72
    case 2: alpha = 0.82
    case 3: alpha = 0.88
    default: alpha = 0.94
    }
    return Color(red: 0.96, green: 0.97, blue: 0.99, opacity: alpha)
  }
}

@frozen
public struct Gradient: Equatable, Hashable, Sendable {
  @frozen
  public struct Stop: Equatable, Hashable, Sendable {
    public var color: Color
    public var location: CGFloat
    public init(color: Color, location: CGFloat) {
      self.color = color
      self.location = location
    }
  }

  public var stops: [Stop]

  public init(stops: [Stop]) {
    self.stops = stops
  }

  public init(colors: [Color]) {
    if colors.count <= 1 {
      self.stops = colors.map { Stop(color: $0, location: 0) }
    } else {
      let denom = CGFloat(colors.count - 1)
      self.stops = colors.enumerated().map { Stop(color: $0.element, location: CGFloat($0.offset) / denom) }
    }
  }
}

@frozen
public struct LinearGradient: ShapeStyle, View, Sendable {
  @usableFromInline
  internal var gradient: Gradient
  @usableFromInline
  internal var startPoint: UnitPoint
  @usableFromInline
  internal var endPoint: UnitPoint

  public init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) {
    self.gradient = gradient
    self.startPoint = startPoint
    self.endPoint = endPoint
  }

  public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {
    self.gradient = Gradient(colors: colors)
    self.startPoint = startPoint
    self.endPoint = endPoint
  }

  public init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) {
    self.gradient = Gradient(stops: stops)
    self.startPoint = startPoint
    self.endPoint = endPoint
  }

  public var body: _ShapeView<Rectangle, LinearGradient> {
    return _ShapeView(shape: Rectangle(), style: self)
  }
}

@frozen
public struct AngularGradient: ShapeStyle, View, Sendable {
  @usableFromInline
  internal var gradient: Gradient
  @usableFromInline
  internal var center: UnitPoint
  @usableFromInline
  internal var startAngle: Angle
  @usableFromInline
  internal var endAngle: Angle

  public init(gradient: Gradient, center: UnitPoint, startAngle: Angle = .zero, endAngle: Angle = .zero) {
    self.gradient = gradient
    self.center = center
    self.startAngle = startAngle
    self.endAngle = endAngle
  }

  public init(colors: [Color], center: UnitPoint, startAngle: Angle, endAngle: Angle) {
    self.gradient = Gradient(colors: colors)
    self.center = center
    self.startAngle = startAngle
    self.endAngle = endAngle
  }

  public init(stops: [Gradient.Stop], center: UnitPoint, startAngle: Angle, endAngle: Angle) {
    self.gradient = Gradient(stops: stops)
    self.center = center
    self.startAngle = startAngle
    self.endAngle = endAngle
  }

  public init(gradient: Gradient, center: UnitPoint, angle: Angle = .zero) {
    self.gradient = gradient
    self.center = center
    self.startAngle = angle
    self.endAngle = Angle(degrees: angle.degrees + 360)
  }

  public init(colors: [Color], center: UnitPoint, angle: Angle = .zero) {
    self.init(gradient: Gradient(colors: colors), center: center, angle: angle)
  }

  public init(stops: [Gradient.Stop], center: UnitPoint, angle: Angle = .zero) {
    self.init(gradient: Gradient(stops: stops), center: center, angle: angle)
  }

  public var body: _ShapeView<Rectangle, AngularGradient> {
    return _ShapeView(shape: Rectangle(), style: self)
  }
}

/* --- Font (Exact @frozen 8B ABI Layout: AnyFontBox) --- */

@usableFromInline
internal class AnyFontBox: @unchecked Sendable {
  internal let name: String?
  internal let size: CGFloat
  internal let weightIdx: Int32
  internal let designIdx: Int32
  internal let monospacedDigits: Bool
  internal let italic: Bool

  internal init(
    name: String? = nil,
    size: CGFloat = 14,
    weightIdx: Int32 = 3,
    designIdx: Int32 = 0,
    monospacedDigits: Bool = false,
    italic: Bool = false
  ) {
    self.name = name
    self.size = size
    self.weightIdx = weightIdx
    self.designIdx = designIdx
    self.monospacedDigits = monospacedDigits
    self.italic = italic
  }
}

@frozen
public struct Font: Hashable, Sendable {
  @usableFromInline
  internal var provider: AnyFontBox

  @frozen
  public struct Weight: Hashable, Sendable {
    @usableFromInline
    internal var value: CGFloat

    @usableFromInline
    internal init(value: CGFloat) { self.value = value }

    public static let ultraLight = Weight(value: -0.8)
    public static let thin = Weight(value: -0.6)
    public static let light = Weight(value: -0.4)
    public static let regular = Weight(value: 0.0)
    public static let medium = Weight(value: 0.23)
    public static let semibold = Weight(value: 0.3)
    public static let bold = Weight(value: 0.4)
    public static let heavy = Weight(value: 0.56)
    public static let black = Weight(value: 0.62)

    internal var _idx: Int32 {
      if value <= -0.7 { return 0 }
      if value <= -0.5 { return 1 }
      if value <= -0.2 { return 2 }
      if value < 0.15 { return 3 }
      if value < 0.27 { return 4 }
      if value < 0.35 { return 5 }
      if value < 0.48 { return 6 }
      if value < 0.59 { return 7 }
      return 8
    }
  }

  public enum Design: Hashable, Sendable {
    case `default`
    case serif
    case rounded
    case monospaced

    internal var _idx: Int32 {
      switch self {
      case .default: return 0
      case .serif: return 1
      case .rounded: return 2
      case .monospaced: return 3
      }
    }
  }

  public enum TextStyle: CaseIterable, Hashable, Sendable {
    case largeTitle
    case title
    case title2
    case title3
    case headline
    case subheadline
    case body
    case callout
    case footnote
    case caption
    case caption2

    internal var _pointSize: CGFloat {
      switch self {
      case .largeTitle: return 26
      case .title: return 22
      case .title2: return 17
      case .title3: return 15
      case .headline: return 13
      case .subheadline: return 12
      case .body: return 13
      case .callout: return 12
      case .footnote: return 11
      case .caption: return 10
      case .caption2: return 10
      }
    }
  }

  internal init(_box: AnyFontBox) {
    self.provider = _box
  }

  public static let largeTitle = Font.system(.largeTitle)
  public static let title = Font.system(.title)
  public static let title2 = Font.system(.title2)
  public static let title3 = Font.system(.title3)
  public static let headline = Font(_box: AnyFontBox(size: 13, weightIdx: 6))
  public static let subheadline = Font.system(.subheadline)
  public static let body = Font.system(.body)
  public static let callout = Font.system(.callout)
  public static let footnote = Font.system(.footnote)
  public static let caption = Font.system(.caption)
  public static let caption2 = Font.system(.caption2)

  public static func system(
    size: CGFloat,
    weight: Font.Weight = .regular,
    design: Font.Design = .default
  ) -> Font {
    return Font(_box: AnyFontBox(size: size, weightIdx: weight._idx, designIdx: design._idx))
  }

  @_disfavoredOverload
  public static func system(
    size: CGFloat,
    weight: Font.Weight? = nil,
    design: Font.Design? = nil
  ) -> Font {
    return Font(_box: AnyFontBox(
      size: size,
      weightIdx: (weight ?? .regular)._idx,
      designIdx: (design ?? .default)._idx
    ))
  }

  public static func system(_ style: Font.TextStyle, design: Font.Design = .default) -> Font {
    return Font(_box: AnyFontBox(
      size: style._pointSize,
      weightIdx: style == .headline ? 6 : 3,
      designIdx: design._idx
    ))
  }

  public static func custom(_ name: String, size: CGFloat) -> Font {
    return Font(_box: AnyFontBox(name: name, size: size))
  }

  public func weight(_ weight: Font.Weight) -> Font {
    return Font(_box: AnyFontBox(
      name: provider.name,
      size: provider.size,
      weightIdx: weight._idx,
      designIdx: provider.designIdx,
      monospacedDigits: provider.monospacedDigits,
      italic: provider.italic
    ))
  }

  public func bold() -> Font { return weight(.bold) }

  public func italic() -> Font {
    return Font(_box: AnyFontBox(
      name: provider.name,
      size: provider.size,
      weightIdx: provider.weightIdx,
      designIdx: provider.designIdx,
      monospacedDigits: provider.monospacedDigits,
      italic: true
    ))
  }

  public func monospacedDigit() -> Font {
    return Font(_box: AnyFontBox(
      name: provider.name,
      size: provider.size,
      weightIdx: provider.weightIdx,
      designIdx: provider.designIdx,
      monospacedDigits: true,
      italic: provider.italic
    ))
  }

  public static func == (lhs: Font, rhs: Font) -> Bool {
    return lhs.provider.name == rhs.provider.name &&
      lhs.provider.size == rhs.provider.size &&
      lhs.provider.weightIdx == rhs.provider.weightIdx &&
      lhs.provider.designIdx == rhs.provider.designIdx &&
      lhs.provider.monospacedDigits == rhs.provider.monospacedDigits &&
      lhs.provider.italic == rhs.provider.italic
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(provider.name)
    hasher.combine(provider.size)
    hasher.combine(provider.weightIdx)
    hasher.combine(provider.designIdx)
    hasher.combine(provider.monospacedDigits)
    hasher.combine(provider.italic)
  }
}

/* --- Path (Exact @frozen 33B ABI Layout) & StrokeStyle (Exact @frozen 40B) --- */

@frozen
public struct StrokeStyle: Equatable, Sendable {
  public var lineWidth: CGFloat
  public var lineCap: CGLineCap
  public var lineJoin: CGLineJoin
  public var miterLimit: CGFloat
  public var dash: [CGFloat]
  public var dashPhase: CGFloat

  public init(
    lineWidth: CGFloat = 1,
    lineCap: CGLineCap = .butt,
    lineJoin: CGLineJoin = .miter,
    miterLimit: CGFloat = 10,
    dash: [CGFloat] = [],
    dashPhase: CGFloat = 0
  ) {
    self.lineWidth = lineWidth
    self.lineCap = lineCap
    self.lineJoin = lineJoin
    self.miterLimit = miterLimit
    self.dash = dash
    self.dashPhase = dashPhase
  }
}

@usableFromInline
internal struct FixedRoundedRect: Equatable, Sendable {
  internal var rect: CGRect
  internal var cornerSize: CGSize
  internal var style: RoundedCornerStyle

  @usableFromInline
  internal init(rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle) {
    self.rect = rect
    self.cornerSize = cornerSize
    self.style = style
  }
}

@usableFromInline
internal struct StrokedPath: Equatable, @unchecked Sendable {
  internal var path: Path
  internal var style: StrokeStyle

  @usableFromInline
  internal init(path: Path, style: StrokeStyle) {
    self.path = path
    self.style = style
  }
}

@usableFromInline
internal struct TrimmedPath: Equatable, @unchecked Sendable {
  internal var path: Path
  internal var from: CGFloat
  internal var to: CGFloat

  @usableFromInline
  internal init(path: Path, from: CGFloat, to: CGFloat) {
    self.path = path
    self.from = from
    self.to = to
  }
}

@frozen
public struct Path: Equatable, @unchecked Sendable {
  @usableFromInline
  internal final class PathBox: Equatable, @unchecked Sendable {
    internal var elements: [Element]
    internal init(elements: [Element] = []) {
      self.elements = elements
    }
    @usableFromInline
    internal static func == (lhs: PathBox, rhs: PathBox) -> Bool {
      return lhs.elements == rhs.elements
    }
  }

  @usableFromInline
  @frozen
  internal enum Storage: Equatable {
    case empty
    case rect(CGRect)
    case ellipse(CGRect)
    indirect case roundedRect(FixedRoundedRect)
    indirect case stroked(StrokedPath)
    indirect case trimmed(TrimmedPath)
    case path(PathBox)
  }

  @frozen
  public enum Element: Equatable {
    case move(to: CGPoint)
    case line(to: CGPoint)
    case quadCurve(to: CGPoint, control: CGPoint)
    case curve(to: CGPoint, control1: CGPoint, control2: CGPoint)
    case closeSubpath
  }

  @usableFromInline
  internal var storage: Storage

  public init() {
    self.storage = .empty
  }

  public init(_ rect: CGRect) {
    self.storage = .rect(rect)
  }

  public init(ellipseIn rect: CGRect) {
    self.storage = .ellipse(rect)
  }

  public init(roundedRect rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle = .continuous) {
    self.storage = .roundedRect(FixedRoundedRect(rect: rect, cornerSize: cornerSize, style: style))
  }

  public init(roundedRect rect: CGRect, cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) {
    self.init(roundedRect: rect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius), style: style)
  }

  public init(_ callback: (inout Path) -> Void) {
    var p = Path()
    callback(&p)
    self = p
  }

  public var isEmpty: Bool {
    switch storage {
    case .empty: return true
    case .rect(let r), .ellipse(let r): return r.size.width <= 0 || r.size.height <= 0
    case .roundedRect(let fr): return fr.rect.size.width <= 0 || fr.rect.size.height <= 0
    case .stroked(let sp): return sp.path.isEmpty
    case .trimmed(let tp): return tp.path.isEmpty || tp.from >= tp.to
    case .path(let box): return box.elements.isEmpty
    }
  }

  public var boundingRect: CGRect {
    switch storage {
    case .empty:
      return CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: 0, height: 0))
    case .rect(let r), .ellipse(let r):
      return r
    case .roundedRect(let fr):
      return fr.rect
    case .stroked(let sp):
      return sp.path.boundingRect
    case .trimmed(let tp):
      return tp.path.boundingRect
    case .path(let box):
      var minX = CGFloat.greatestFiniteMagnitude
      var minY = CGFloat.greatestFiniteMagnitude
      var maxX = -CGFloat.greatestFiniteMagnitude
      var maxY = -CGFloat.greatestFiniteMagnitude
      var anyPt = false
      func track(_ pt: CGPoint) {
        guard pt.x.isFinite && pt.y.isFinite else { return }
        anyPt = true
        if pt.x < minX { minX = pt.x }
        if pt.y < minY { minY = pt.y }
        if pt.x > maxX { maxX = pt.x }
        if pt.y > maxY { maxY = pt.y }
      }
      for el in box.elements {
        switch el {
        case .move(let p), .line(let p): track(p)
        case .quadCurve(let p, let c): track(p); track(c)
        case .curve(let p, let c1, let c2): track(p); track(c1); track(c2)
        case .closeSubpath: break
        }
      }
      if !anyPt { return CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: 0, height: 0)) }
      return CGRect(origin: CGPoint(x: minX, y: minY), size: CGSize(width: maxX - minX, height: maxY - minY))
    }
  }

  private mutating func _ensureBox() -> PathBox {
    switch storage {
    case .path(var box):
      if isKnownUniquelyReferenced(&box) {
        return box
      }
      let copy = PathBox(elements: box.elements)
      storage = .path(copy)
      return copy
    case .empty:
      let box = PathBox()
      storage = .path(box)
      return box
    case .rect(let r), .ellipse(let r):
      let box = PathBox(elements: [
        .move(to: r.origin),
        .line(to: CGPoint(x: r.origin.x + r.size.width, y: r.origin.y)),
        .line(to: CGPoint(x: r.origin.x + r.size.width, y: r.origin.y + r.size.height)),
        .line(to: CGPoint(x: r.origin.x, y: r.origin.y + r.size.height)),
        .closeSubpath,
      ])
      storage = .path(box)
      return box
    case .roundedRect(let fr):
      let r = fr.rect
      let box = PathBox(elements: [
        .move(to: r.origin),
        .line(to: CGPoint(x: r.origin.x + r.size.width, y: r.origin.y)),
        .line(to: CGPoint(x: r.origin.x + r.size.width, y: r.origin.y + r.size.height)),
        .line(to: CGPoint(x: r.origin.x, y: r.origin.y + r.size.height)),
        .closeSubpath,
      ])
      storage = .path(box)
      return box
    case .stroked(let sp):
      var inner = sp.path
      let box = PathBox(elements: inner._ensureBox().elements)
      storage = .path(box)
      return box
    case .trimmed(let tp):
      var inner = tp.path
      let box = PathBox(elements: inner._ensureBox().elements)
      storage = .path(box)
      return box
    }
  }

  public mutating func move(to end: CGPoint) {
    _ensureBox().elements.append(.move(to: end))
  }

  public mutating func addLine(to end: CGPoint) {
    _ensureBox().elements.append(.line(to: end))
  }

  public mutating func addQuadCurve(to end: CGPoint, control: CGPoint) {
    _ensureBox().elements.append(.quadCurve(to: end, control: control))
  }

  public mutating func addCurve(to end: CGPoint, control1: CGPoint, control2: CGPoint) {
    _ensureBox().elements.append(.curve(to: end, control1: control1, control2: control2))
  }

  public mutating func closeSubpath() {
    _ensureBox().elements.append(.closeSubpath)
  }

  public mutating func addRect(_ rect: CGRect) {
    move(to: rect.origin)
    addLine(to: CGPoint(x: rect.origin.x + rect.size.width, y: rect.origin.y))
    addLine(to: CGPoint(x: rect.origin.x + rect.size.width, y: rect.origin.y + rect.size.height))
    addLine(to: CGPoint(x: rect.origin.x, y: rect.origin.y + rect.size.height))
    closeSubpath()
  }

  public mutating func addEllipse(in rect: CGRect) {
    addRect(rect)
  }
}

/* --- Shape, InsettableShape, _ShapeView, _StrokedShape, and Built-In Shapes --- */

public protocol Shape: Sendable, Animatable, View {
  func path(in rect: CGRect) -> Path
  static var role: ShapeRole { get }
  var layoutDirectionBehavior: LayoutDirectionBehavior { get }
  func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize
}

extension Shape {
  public static var role: ShapeRole { return .fill }
  public var layoutDirectionBehavior: LayoutDirectionBehavior { return .mirrors(in: .rightToLeft) }

  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
    return proposal.replacingUnspecifiedDimensions()
  }

  public var body: _ShapeView<Self, ForegroundStyle> {
    return _ShapeView(shape: self, style: ForegroundStyle())
  }

  public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
    return _ViewOutputs()
  }

  public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
    return _ViewListOutputs()
  }

  public func fill<S: ShapeStyle>(_ content: S, style: FillStyle = FillStyle()) -> some View {
    return _ShapeView(shape: self, style: content, fillStyle: style)
  }

  public func stroke(_ content: some ShapeStyle, style: StrokeStyle) -> some View {
    return _ShapeView(shape: _StrokedShape(shape: self, style: style), style: content)
  }

  public func stroke(_ content: some ShapeStyle, lineWidth: CGFloat = 1) -> some View {
    return stroke(content, style: StrokeStyle(lineWidth: lineWidth))
  }

  public func stroke(style: StrokeStyle) -> some Shape {
    return _StrokedShape(shape: self, style: style)
  }

  public func stroke(lineWidth: CGFloat = 1) -> some Shape {
    return _StrokedShape(shape: self, style: StrokeStyle(lineWidth: lineWidth))
  }
}

public protocol InsettableShape: Shape {
  associatedtype InsetShape: InsettableShape
  func inset(by amount: CGFloat) -> Self.InsetShape
}

extension InsettableShape {
  public func strokeBorder<S: ShapeStyle>(_ content: S, style: StrokeStyle, antialiased: Bool = true) -> some View {
    _ = antialiased
    return _ShapeView(
      shape: _StrokedShape(shape: inset(by: style.lineWidth * 0.5), style: style),
      style: content
    )
  }

  public func strokeBorder<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1, antialiased: Bool = true) -> some View {
    return strokeBorder(content, style: StrokeStyle(lineWidth: lineWidth), antialiased: antialiased)
  }
}

@frozen
public struct _ShapeView<Content: Shape, Style: ShapeStyle>: View {
  public var shape: Content
  public var style: Style
  public var fillStyle: FillStyle

  @inlinable
  public init(shape: Content, style: Style, fillStyle: FillStyle = FillStyle()) {
    self.shape = shape
    self.style = style
    self.fillStyle = fillStyle
  }

  public typealias Body = Never
}

@frozen
public struct _StrokedShape<S: Shape>: Shape {
  public var shape: S
  public var style: StrokeStyle

  @inlinable
  public init(shape: S, style: StrokeStyle) {
    self.shape = shape
    self.style = style
  }

  public func path(in rect: CGRect) -> Path {
    return shape.path(in: rect)
  }

  public static var role: ShapeRole { return .stroke }
  public var layoutDirectionBehavior: LayoutDirectionBehavior { return shape.layoutDirectionBehavior }

  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
    return shape.sizeThatFits(proposal)
  }
}

@frozen
public struct Rectangle: Shape, InsettableShape {
  @inlinable public init() {}

  public func path(in rect: CGRect) -> Path {
    return Path(rect)
  }

  public var layoutDirectionBehavior: LayoutDirectionBehavior { return .fixed }

  @usableFromInline
  @frozen
  internal struct _Inset: InsettableShape {
    @usableFromInline internal var amount: CGFloat
    @inlinable internal init(amount: CGFloat) { self.amount = amount }
    @usableFromInline internal func path(in rect: CGRect) -> Path {
      let r = CGRect(
        origin: CGPoint(x: rect.origin.x + amount, y: rect.origin.y + amount),
        size: CGSize(width: max(0, rect.size.width - amount * 2), height: max(0, rect.size.height - amount * 2))
      )
      return Path(r)
    }
    @usableFromInline internal func inset(by amount: CGFloat) -> Rectangle._Inset {
      return Rectangle._Inset(amount: self.amount + amount)
    }
  }

  public func inset(by amount: CGFloat) -> some InsettableShape {
    return _Inset(amount: amount)
  }
}

@frozen
public struct Circle: Shape, InsettableShape {
  @inlinable public init() {}

  public func path(in rect: CGRect) -> Path {
    let d = min(rect.size.width, rect.size.height)
    let ox = rect.origin.x + (rect.size.width - d) * 0.5
    let oy = rect.origin.y + (rect.size.height - d) * 0.5
    return Path(ellipseIn: CGRect(origin: CGPoint(x: ox, y: oy), size: CGSize(width: d, height: d)))
  }

  public var layoutDirectionBehavior: LayoutDirectionBehavior { return .fixed }

  @usableFromInline
  @frozen
  internal struct _Inset: InsettableShape {
    @usableFromInline internal var amount: CGFloat
    @inlinable internal init(amount: CGFloat) { self.amount = amount }
    @usableFromInline internal func path(in rect: CGRect) -> Path {
      let r = CGRect(
        origin: CGPoint(x: rect.origin.x + amount, y: rect.origin.y + amount),
        size: CGSize(width: max(0, rect.size.width - amount * 2), height: max(0, rect.size.height - amount * 2))
      )
      return Circle().path(in: r)
    }
    @usableFromInline internal func inset(by amount: CGFloat) -> Circle._Inset {
      return Circle._Inset(amount: self.amount + amount)
    }
  }

  public func inset(by amount: CGFloat) -> some InsettableShape {
    return _Inset(amount: amount)
  }
}

@frozen
public struct Capsule: Shape, InsettableShape {
  public var style: RoundedCornerStyle

  @inlinable
  public init(style: RoundedCornerStyle = .continuous) {
    self.style = style
  }

  public func path(in rect: CGRect) -> Path {
    let rad = min(rect.size.width, rect.size.height) * 0.5
    return Path(roundedRect: rect, cornerRadius: rad, style: style)
  }

  public var layoutDirectionBehavior: LayoutDirectionBehavior { return .fixed }

  @usableFromInline
  @frozen
  internal struct _Inset: InsettableShape {
    @usableFromInline internal var base: Capsule
    @usableFromInline internal var amount: CGFloat
    @inlinable internal init(base: Capsule, amount: CGFloat) {
      self.base = base
      self.amount = amount
    }
    @usableFromInline internal func path(in rect: CGRect) -> Path {
      let r = CGRect(
        origin: CGPoint(x: rect.origin.x + amount, y: rect.origin.y + amount),
        size: CGSize(width: max(0, rect.size.width - amount * 2), height: max(0, rect.size.height - amount * 2))
      )
      return base.path(in: r)
    }
    @usableFromInline internal func inset(by amount: CGFloat) -> Capsule._Inset {
      return Capsule._Inset(base: base, amount: self.amount + amount)
    }
  }

  public func inset(by amount: CGFloat) -> some InsettableShape {
    return _Inset(base: self, amount: amount)
  }
}

@frozen
public struct RoundedRectangle: Shape, InsettableShape {
  public var cornerSize: CGSize
  public var style: RoundedCornerStyle

  @inlinable
  public init(cornerSize: CGSize, style: RoundedCornerStyle = .continuous) {
    self.cornerSize = cornerSize
    self.style = style
  }

  @inlinable
  public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) {
    self.cornerSize = CGSize(width: cornerRadius, height: cornerRadius)
    self.style = style
  }

  public func path(in rect: CGRect) -> Path {
    return Path(roundedRect: rect, cornerSize: cornerSize, style: style)
  }

  public var layoutDirectionBehavior: LayoutDirectionBehavior { return .fixed }

  public var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { cornerSize.animatableData }
    set { cornerSize.animatableData = newValue }
  }

  @usableFromInline
  @frozen
  internal struct _Inset: InsettableShape {
    @usableFromInline internal var base: RoundedRectangle
    @usableFromInline internal var amount: CGFloat
    @inlinable internal init(base: RoundedRectangle, amount: CGFloat) {
      self.base = base
      self.amount = amount
    }
    @usableFromInline internal func path(in rect: CGRect) -> Path {
      let r = CGRect(
        origin: CGPoint(x: rect.origin.x + amount, y: rect.origin.y + amount),
        size: CGSize(width: max(0, rect.size.width - amount * 2), height: max(0, rect.size.height - amount * 2))
      )
      let cw = max(0, base.cornerSize.width - amount)
      let ch = max(0, base.cornerSize.height - amount)
      return Path(roundedRect: r, cornerSize: CGSize(width: cw, height: ch), style: base.style)
    }
    @usableFromInline internal func inset(by amount: CGFloat) -> RoundedRectangle._Inset {
      return RoundedRectangle._Inset(base: base, amount: self.amount + amount)
    }
  }

  public func inset(by amount: CGFloat) -> some InsettableShape {
    return _Inset(base: self, amount: amount)
  }
}

extension Color: View {
  public typealias Body = Never
}

internal struct _SuiShapeDescriptor {
  internal var cornerRadius: CGFloat
  internal var isCircle: Bool
  internal var strokeWidth: CGFloat
}

internal protocol _SuiShapeInfo {
  var _suiShapeDescriptor: _SuiShapeDescriptor { get }
}

extension Rectangle: _SuiShapeInfo {
  internal var _suiShapeDescriptor: _SuiShapeDescriptor {
    return _SuiShapeDescriptor(cornerRadius: 0, isCircle: false, strokeWidth: 0)
  }
}

extension Rectangle._Inset: _SuiShapeInfo {
  internal var _suiShapeDescriptor: _SuiShapeDescriptor {
    return _SuiShapeDescriptor(cornerRadius: 0, isCircle: false, strokeWidth: 0)
  }
}

extension Circle: _SuiShapeInfo {
  internal var _suiShapeDescriptor: _SuiShapeDescriptor {
    return _SuiShapeDescriptor(cornerRadius: 0, isCircle: true, strokeWidth: 0)
  }
}

extension Circle._Inset: _SuiShapeInfo {
  internal var _suiShapeDescriptor: _SuiShapeDescriptor {
    return _SuiShapeDescriptor(cornerRadius: 0, isCircle: true, strokeWidth: 0)
  }
}

extension Capsule: _SuiShapeInfo {
  internal var _suiShapeDescriptor: _SuiShapeDescriptor {
    return _SuiShapeDescriptor(cornerRadius: 9999, isCircle: false, strokeWidth: 0)
  }
}

extension Capsule._Inset: _SuiShapeInfo {
  internal var _suiShapeDescriptor: _SuiShapeDescriptor {
    return _SuiShapeDescriptor(cornerRadius: 9999, isCircle: false, strokeWidth: 0)
  }
}

extension RoundedRectangle: _SuiShapeInfo {
  internal var _suiShapeDescriptor: _SuiShapeDescriptor {
    return _SuiShapeDescriptor(cornerRadius: cornerSize.width, isCircle: false, strokeWidth: 0)
  }
}

extension RoundedRectangle._Inset: _SuiShapeInfo {
  internal var _suiShapeDescriptor: _SuiShapeDescriptor {
    return _SuiShapeDescriptor(cornerRadius: max(0, base.cornerSize.width - amount), isCircle: false, strokeWidth: 0)
  }
}

extension _StrokedShape: _SuiShapeInfo {
  internal var _suiShapeDescriptor: _SuiShapeDescriptor {
    var d = (shape as? any _SuiShapeInfo)?._suiShapeDescriptor
      ?? _SuiShapeDescriptor(cornerRadius: 0, isCircle: false, strokeWidth: 0)
    d.strokeWidth = style.lineWidth
    return d
  }
}
