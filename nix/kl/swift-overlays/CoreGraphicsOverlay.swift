/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */

@_exported import CoreGraphics

@frozen
public struct CGFloat: Sendable {
  public typealias NativeType = Double
  public var native: NativeType

  @inlinable
  public init() {
    self.native = 0.0
  }

  @inlinable
  public init(_ value: Double) {
    self.native = value
  }

  @inlinable
  public init(_ value: Float) {
    self.native = Double(value)
  }

  @inlinable
  public init(_ value: Int) {
    self.native = Double(value)
  }

  @inlinable
  public init(_ value: UInt) {
    self.native = Double(value)
  }

  @inlinable
  public init(_ value: CGFloat) {
    self.native = value.native
  }

  @inlinable
  public static var infinity: CGFloat {
    return CGFloat(Double.infinity)
  }

  @inlinable
  public static var greatestFiniteMagnitude: CGFloat {
    return CGFloat(Double.greatestFiniteMagnitude)
  }

  @inlinable
  public var isFinite: Bool {
    return native.isFinite
  }

  @inlinable
  public var isNaN: Bool {
    return native.isNaN
  }

  @inlinable
  public static prefix func - (x: CGFloat) -> CGFloat {
    return CGFloat(-x.native)
  }

  @inlinable
  public static func * (lhs: CGFloat, rhs: CGFloat) -> CGFloat {
    return CGFloat(lhs.native * rhs.native)
  }

  @inlinable
  public static func / (lhs: CGFloat, rhs: CGFloat) -> CGFloat {
    return CGFloat(lhs.native / rhs.native)
  }

  @inlinable
  public static func *= (lhs: inout CGFloat, rhs: CGFloat) {
    lhs.native *= rhs.native
  }

  @inlinable
  public static func /= (lhs: inout CGFloat, rhs: CGFloat) {
    lhs.native /= rhs.native
  }
}

extension CGFloat: AdditiveArithmetic {
  @inlinable
  public static var zero: CGFloat {
    return CGFloat(0.0)
  }

  @inlinable
  public static func + (lhs: CGFloat, rhs: CGFloat) -> CGFloat {
    return CGFloat(lhs.native + rhs.native)
  }

  @inlinable
  public static func - (lhs: CGFloat, rhs: CGFloat) -> CGFloat {
    return CGFloat(lhs.native - rhs.native)
  }

  @inlinable
  public static func += (lhs: inout CGFloat, rhs: CGFloat) {
    lhs.native += rhs.native
  }

  @inlinable
  public static func -= (lhs: inout CGFloat, rhs: CGFloat) {
    lhs.native -= rhs.native
  }
}

extension Double {
  @inlinable
  public init(_ value: CGFloat) {
    self = value.native
  }
}

extension CGPoint: Equatable {
  @inlinable
  public static func == (lhs: CGPoint, rhs: CGPoint) -> Bool {
    return lhs.x == rhs.x && lhs.y == rhs.y
  }
}

extension CGSize: Equatable {
  @inlinable
  public static func == (lhs: CGSize, rhs: CGSize) -> Bool {
    return lhs.width == rhs.width && lhs.height == rhs.height
  }
}

extension CGRect: Equatable {
  @inlinable
  public static func == (lhs: CGRect, rhs: CGRect) -> Bool {
    return lhs.origin == rhs.origin && lhs.size == rhs.size
  }
}

extension CGFloat: Equatable {
  @inlinable
  public static func == (lhs: CGFloat, rhs: CGFloat) -> Bool {
    return lhs.native.isEqual(to: rhs.native)
  }
}

extension CGFloat: Comparable {
  @inlinable
  public static func < (lhs: CGFloat, rhs: CGFloat) -> Bool {
    return lhs.native.isLess(than: rhs.native)
  }
}

extension CGFloat: Hashable {
  @inlinable
  public func hash(into hasher: inout Hasher) {
    hasher.combine(native)
  }
}

extension CGFloat: ExpressibleByIntegerLiteral {
  @inlinable
  public init(integerLiteral value: Int) {
    self.native = Double(value)
  }
}

extension CGFloat: ExpressibleByFloatLiteral {
  @inlinable
  public init(floatLiteral value: Double) {
    self.native = value
  }
}

extension CGFloat: CustomStringConvertible {
  public var description: String {
    return native.description
  }
}

extension CGAffineTransform {
  public static var identity: CGAffineTransform {
    return CGAffineTransform(a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: 0.0, ty: 0.0)
  }

  internal var _isIdentity: Bool {
    return a == 1.0 && b == 0.0 && c == 0.0 && d == 1.0 && tx == 0.0 && ty == 0.0
  }
}

extension CGMutablePath {
  public func move(to point: CGPoint, transform m: CGAffineTransform = .identity) {
    if m._isIdentity {
      CGPathMoveToPoint(self, nil, point.x, point.y)
    } else {
      var t = m
      CGPathMoveToPoint(self, &t, point.x, point.y)
    }
  }

  public func addLine(to point: CGPoint, transform m: CGAffineTransform = .identity) {
    if m._isIdentity {
      CGPathAddLineToPoint(self, nil, point.x, point.y)
    } else {
      var t = m
      CGPathAddLineToPoint(self, &t, point.x, point.y)
    }
  }

  public func addCurve(
    to end: CGPoint,
    control1: CGPoint,
    control2: CGPoint,
    transform m: CGAffineTransform = .identity
  ) {
    if m._isIdentity {
      CGPathAddCurveToPoint(self, nil, control1.x, control1.y, control2.x, control2.y, end.x, end.y)
    } else {
      var t = m
      CGPathAddCurveToPoint(self, &t, control1.x, control1.y, control2.x, control2.y, end.x, end.y)
    }
  }

  public func addQuadCurve(
    to end: CGPoint,
    control: CGPoint,
    transform m: CGAffineTransform = .identity
  ) {
    if m._isIdentity {
      CGPathAddQuadCurveToPoint(self, nil, control.x, control.y, end.x, end.y)
    } else {
      var t = m
      CGPathAddQuadCurveToPoint(self, &t, control.x, control.y, end.x, end.y)
    }
  }

  public func addRect(_ rect: CGRect, transform m: CGAffineTransform = .identity) {
    if m._isIdentity {
      CGPathAddRect(self, nil, rect)
    } else {
      var t = m
      CGPathAddRect(self, &t, rect)
    }
  }

  public func addEllipse(in rect: CGRect, transform m: CGAffineTransform = .identity) {
    if m._isIdentity {
      CGPathAddEllipseInRect(self, nil, rect)
    } else {
      var t = m
      CGPathAddEllipseInRect(self, &t, rect)
    }
  }

  public func addPath(_ path: CGPath, transform m: CGAffineTransform = .identity) {
    if m._isIdentity {
      CGPathAddPath(self, nil, path)
    } else {
      var t = m
      CGPathAddPath(self, &t, path)
    }
  }
}
