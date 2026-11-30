/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room SwiftUI.framework core types, thread-safe lock, reactive host
 * session, geometry/alignment primitives, animations, and transactions.
 */

import Combine
import CoreGraphics
import Foundation
import ObjectiveC
import UniformTypeIdentifiers
import os
#if KIDO_SWIFTUI_HOST_TEST
import KidoSymbols
#else
import Symbols
#endif
@_exported import KidoSwiftUIShim
@_implementationOnly import KidoSwiftUIHelpers

/* --- Internal Thread-Safe Non-Recursive Mutex --- */

internal final class _SuiLock: @unchecked Sendable {
  private let _raw: UnsafeMutableRawPointer

  internal init() {
    self._raw = kido_sui_mutex_create()
  }

  deinit {
    kido_sui_mutex_destroy(_raw)
  }

  @inline(__always)
  internal func lock() {
    kido_sui_mutex_lock(_raw)
  }

  @inline(__always)
  internal func unlock() {
    kido_sui_mutex_unlock(_raw)
  }

  @discardableResult
  @inline(__always)
  internal func withLock<R>(_ body: () throws -> R) rethrows -> R {
    lock()
    defer { unlock() }
    return try body()
  }
}

/* --- Reactive Host Invalidation Protocol & Thread-Local Session --- */

internal protocol _SuiInvalidationHost: AnyObject {
  func _suiScheduleInvalidation()
  func _suiStateSlot<V>(key: String, existing: AnyLocation<V>?, initial: () -> V) -> AnyLocation<V>
  func _suiStateObject<T: ObservableObject>(key: String, create: () -> T) -> T
  func _suiTrackObservable<T: ObservableObject>(_ object: T)
}

internal protocol _SuiFieldInjector {
  static func _suiBindAt(_ ptr: UnsafeMutableRawPointer, ctx: _SuiEvalContext, key: String)
}

internal final class _SuiWeakHostBox {
  internal weak var host: (any _SuiInvalidationHost)?
  internal init(_ host: any _SuiInvalidationHost) {
    self.host = host
  }
}

internal struct _SuiPrefEntry {
  internal var value: Any
  internal var reduce: (inout Any, Any) -> Void
}

internal final class _SuiEvalContext {
  internal weak var host: (any _SuiInvalidationHost)?
  internal var env: EnvironmentValues
  internal var pathStack: [String] = []
  internal var nextChildIdx: [Int] = [0]
  internal var propCounters: [Int] = [0]
  internal var seenStableTags: [[String: Int]] = [[:]]
  internal var preferences: [ObjectIdentifier: _SuiPrefEntry] = [:]

  internal init(host: (any _SuiInvalidationHost)?, env: EnvironmentValues) {
    self.host = host
    self.env = env
  }

  internal func _writePreference<Key: PreferenceKey>(_ key: Key.Type, value: Key.Value) {
    let keyID = ObjectIdentifier(Key.self)
    if var entry = preferences[keyID], var cur = entry.value as? Key.Value {
      Key.reduce(value: &cur, nextValue: { value })
      entry.value = cur
      preferences[keyID] = entry
    } else {
      var cur = Key.defaultValue
      Key.reduce(value: &cur, nextValue: { value })
      preferences[keyID] = _SuiPrefEntry(value: cur) { dst, src in
        if var d = dst as? Key.Value, let s = src as? Key.Value {
          Key.reduce(value: &d, nextValue: { s })
          dst = d
        }
      }
    }
  }

  internal func _readPreference<Key: PreferenceKey>(_ key: Key.Type) -> Key.Value {
    let keyID = ObjectIdentifier(Key.self)
    return (preferences[keyID]?.value as? Key.Value) ?? Key.defaultValue
  }

  internal static func _mergePreferences(
    _ src: [ObjectIdentifier: _SuiPrefEntry],
    into dst: inout [ObjectIdentifier: _SuiPrefEntry]
  ) {
    for (k, entry) in src {
      if var cur = dst[k] {
        cur.reduce(&cur.value, entry.value)
        dst[k] = cur
      } else {
        dst[k] = entry
      }
    }
  }

  internal func _evalScoped<T>(_ body: () -> T) -> (result: T, produced: [ObjectIdentifier: _SuiPrefEntry]) {
    let saved = preferences
    preferences = [:]
    let res = body()
    let produced = preferences
    preferences = saved
    return (res, produced)
  }

  internal func push(_ tag: String) {
    let idx = nextChildIdx[nextChildIdx.count - 1]
    nextChildIdx[nextChildIdx.count - 1] = idx &+ 1
    pathStack.append("\(tag)#\(idx)")
    nextChildIdx.append(0)
    propCounters.append(0)
    seenStableTags.append([:])
  }

  internal func pushStable(_ tag: String) {
    let top = seenStableTags.count - 1
    let dup = seenStableTags[top][tag, default: 0]
    seenStableTags[top][tag] = dup &+ 1
    if dup == 0 {
      pathStack.append(tag)
    } else {
      pathStack.append("\(tag)~dup\(dup)")
    }
    nextChildIdx.append(0)
    propCounters.append(0)
    seenStableTags.append([:])
  }

  internal func pop() {
    if pathStack.count > 0 { pathStack.removeLast() }
    if nextChildIdx.count > 1 { nextChildIdx.removeLast() }
    if propCounters.count > 1 { propCounters.removeLast() }
    if seenStableTags.count > 1 { seenStableTags.removeLast() }
  }

  internal func nextPropKey(_ prefix: String) -> String {
    let top = propCounters.count - 1
    let n = propCounters[top]
    propCounters[top] = n &+ 1
    return pathStack.joined(separator: "/") + ".\(prefix)\(n)"
  }
}

internal enum _SuiContextStack {
  private static let _lock = _SuiLock()
  private static var _perThread: [UInt64: [_SuiEvalContext]] = [:]

  internal static var current: _SuiEvalContext? {
    let tid = kido_sui_thread_id()
    return _lock.withLock { _perThread[tid]?.last }
  }

  internal static func withContext<R>(_ ctx: _SuiEvalContext, _ body: () -> R) -> R {
    let tid = kido_sui_thread_id()
    _lock.withLock {
      _perThread[tid, default: []].append(ctx)
    }
    defer {
      let popped: _SuiEvalContext? = _lock.withLock {
        guard var arr = _perThread[tid], !arr.isEmpty else { return nil }
        let last = arr.removeLast()
        if arr.isEmpty {
          _perThread.removeValue(forKey: tid)
        } else {
          _perThread[tid] = arr
        }
        return last
      }
      _ = popped
    }
    return body()
  }
}

@inline(__always)
internal func _suiFinite(_ v: CGFloat, fallback: CGFloat = 0) -> CGFloat {
  return v.isFinite ? v : fallback
}

@inline(__always)
internal func _suiFiniteD(_ v: Double, fallback: Double = 0) -> Double {
  return v.isFinite ? v : fallback
}

@inline(__always)
internal func _suiClampInt32(_ v: Int) -> Int32 {
  if v > Int(Int32.max) { return Int32.max }
  if v < Int(Int32.min) { return Int32.min }
  return Int32(v)
}

/* --- Internal Graph & Bridging Types (ABI compatibility placeholders) --- */

public struct _Graph {
  public init() {}
}

public struct _GraphValue<Value> {
  internal var _id: UInt64
  public init() { self._id = kido_sui_next_id() }
}

public struct _GraphInputs {
  public init() {}
}

public struct _ViewInputs {
  public init() {}
}

public struct _ViewOutputs {
  public init() {}
}

public struct _ViewListInputs {
  public init() {}
}

public struct _ViewListOutputs {
  public init() {}
}

public struct _ViewListCountInputs {
  public init() {}
}

public struct _ProposedSize {
  public var width: CGFloat?
  public var height: CGFloat?
  public init(width: CGFloat? = nil, height: CGFloat? = nil) {
    self.width = width
    self.height = height
  }
}

public struct _LayoutTraits {
  public init() {}
}

public enum _IdentifiedViewTree {
  case empty
}

public struct _PlatformViewRepresentableLayoutOptions: OptionSet, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }
}

public struct _DynamicPropertyBuffer {
  public init() {}
}

public struct _GestureInputs {
  public init() {}
}

public struct _GestureOutputs<Value> {
  public init() {}
}

public struct _ShapeStyle_Shape {
  public init() {}
}

public struct _ShapeStyle_ShapeType {
  public init() {}
}

public struct _ToolbarInputs {
  public init() {}
}

public struct _ToolbarOutputs {
  public init() {}
}

public struct _ToolbarItemList {
  public init() {}
}

public struct _RendererConfiguration {
  public init() {}
}

public struct _IdentifiedViewProxy {
  public init() {}
}

public struct PresentationSizingRoot {
  public init() {}
}

public struct PresentationSizingContext {
  public init() {}
}

public struct _SceneInputs {
  public init() {}
}

public struct _SceneOutputs {
  public init() {}
}

public struct _CommandsInputs {
  public init() {}
}

public struct _CommandsOutputs {
  public init() {}
}

public struct _ResolvedCommands {
  public init() {}
}

/* --- Platform-Portable Foundation Aliases (Identical __C.* ABI Mangling) --- */

#if KIDO_SWIFTUI_HOST_TEST
public typealias _SuiBundle = Bundle
public typealias _SuiUserDefaults = UserDefaults
#else
public typealias _SuiBundle = NSBundle
public typealias _SuiUserDefaults = NSUserDefaults
#endif

/* --- Log --- */

public enum Log {
#if KIDO_SWIFTUI_HOST_TEST
  public static let runtimeIssuesLog: OSLog = OSLog(
    subsystem: "com.apple.runtime-issues",
    category: "SwiftUI"
  )
#else
  public static let runtimeIssuesLog: OSLog = OS_os_log.create(
    subsystem: "com.apple.runtime-issues",
    category: "SwiftUI"
  )
#endif
}

/* --- Geometry, Alignment, and Basic Value Types --- */

public protocol AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> CGFloat
  static func _combineExplicit(childValue: CGFloat, _ n: Int, into parentValue: inout CGFloat?)
}

extension AlignmentID {
  public static func _combineExplicit(childValue: CGFloat, _ n: Int, into parentValue: inout CGFloat?) {
    if n == 0 || parentValue == nil {
      parentValue = childValue
    }
  }
}

public struct ViewDimensions {
  public let width: CGFloat
  public let height: CGFloat
  public init(width: CGFloat = 0, height: CGFloat = 0) {
    self.width = width
    self.height = height
  }
  public subscript(guide: HorizontalAlignment) -> CGFloat {
    switch guide.key._rawBits {
    case AlignmentKey._leadingBits: return 0
    case AlignmentKey._trailingBits: return width
    default: return width * 0.5
    }
  }
  public subscript(guide: VerticalAlignment) -> CGFloat {
    switch guide.key._rawBits {
    case AlignmentKey._topBits: return 0
    case AlignmentKey._bottomBits: return height
    case AlignmentKey._firstBaseBits: return height * 0.8
    case AlignmentKey._lastBaseBits: return height * 0.8
    default: return height * 0.5
    }
  }
}

@frozen
public struct AlignmentKey: Hashable, Comparable, Sendable {
  private let bits: UInt

  internal static let _leadingBits: UInt = 1
  internal static let _hCenterBits: UInt = 2
  internal static let _trailingBits: UInt = 3
  internal static let _topBits: UInt = 4
  internal static let _vCenterBits: UInt = 5
  internal static let _bottomBits: UInt = 6
  internal static let _firstBaseBits: UInt = 7
  internal static let _lastBaseBits: UInt = 8

  internal init(_bits: UInt) {
    self.bits = _bits
  }

  internal var _rawBits: UInt { bits }

  public static func < (lhs: AlignmentKey, rhs: AlignmentKey) -> Bool {
    return lhs.bits < rhs.bits
  }
}

@frozen
public struct HorizontalAlignment: Equatable, Sendable {
  public let key: AlignmentKey

  public init(_ id: any AlignmentID.Type) {
    self.key = AlignmentKey(_bits: UInt(bitPattern: ObjectIdentifier(id)))
  }

  internal init(_bits: UInt) {
    self.key = AlignmentKey(_bits: _bits)
  }

  public static let leading = HorizontalAlignment(_bits: AlignmentKey._leadingBits)
  public static let center = HorizontalAlignment(_bits: AlignmentKey._hCenterBits)
  public static let trailing = HorizontalAlignment(_bits: AlignmentKey._trailingBits)
}

@frozen
public struct VerticalAlignment: Equatable, Sendable {
  public let key: AlignmentKey

  public init(_ id: any AlignmentID.Type) {
    self.key = AlignmentKey(_bits: UInt(bitPattern: ObjectIdentifier(id)))
  }

  internal init(_bits: UInt) {
    self.key = AlignmentKey(_bits: _bits)
  }

  public static let top = VerticalAlignment(_bits: AlignmentKey._topBits)
  public static let center = VerticalAlignment(_bits: AlignmentKey._vCenterBits)
  public static let bottom = VerticalAlignment(_bits: AlignmentKey._bottomBits)
  public static let firstTextBaseline = VerticalAlignment(_bits: AlignmentKey._firstBaseBits)
  public static let lastTextBaseline = VerticalAlignment(_bits: AlignmentKey._lastBaseBits)
}

@frozen
public struct Alignment: Equatable, Sendable {
  public var horizontal: HorizontalAlignment
  public var vertical: VerticalAlignment

  @inlinable
  public init(horizontal: HorizontalAlignment, vertical: VerticalAlignment) {
    self.horizontal = horizontal
    self.vertical = vertical
  }

  public static let center = Alignment(horizontal: .center, vertical: .center)
  public static let leading = Alignment(horizontal: .leading, vertical: .center)
  public static let trailing = Alignment(horizontal: .trailing, vertical: .center)
  public static let top = Alignment(horizontal: .center, vertical: .top)
  public static let bottom = Alignment(horizontal: .center, vertical: .bottom)
  public static let topLeading = Alignment(horizontal: .leading, vertical: .top)
  public static let topTrailing = Alignment(horizontal: .trailing, vertical: .top)
  public static let bottomLeading = Alignment(horizontal: .leading, vertical: .bottom)
  public static let bottomTrailing = Alignment(horizontal: .trailing, vertical: .bottom)
  public static let centerFirstTextBaseline = Alignment(horizontal: .center, vertical: .firstTextBaseline)
  public static let centerLastTextBaseline = Alignment(horizontal: .center, vertical: .lastTextBaseline)
  public static let leadingFirstTextBaseline = Alignment(horizontal: .leading, vertical: .firstTextBaseline)
  public static let leadingLastTextBaseline = Alignment(horizontal: .leading, vertical: .lastTextBaseline)
  public static let trailingFirstTextBaseline = Alignment(horizontal: .trailing, vertical: .firstTextBaseline)
  public static let trailingLastTextBaseline = Alignment(horizontal: .trailing, vertical: .lastTextBaseline)
}

@frozen
public struct UnitPoint: Hashable, Sendable {
  public var x: CGFloat
  public var y: CGFloat

  @inlinable
  public init() {
    self.x = 0
    self.y = 0
  }

  @inlinable
  public init(x: CGFloat, y: CGFloat) {
    self.x = x
    self.y = y
  }

  public static let zero = UnitPoint(x: 0, y: 0)
  public static let center = UnitPoint(x: 0.5, y: 0.5)
  public static let leading = UnitPoint(x: 0, y: 0.5)
  public static let trailing = UnitPoint(x: 1, y: 0.5)
  public static let top = UnitPoint(x: 0.5, y: 0)
  public static let bottom = UnitPoint(x: 0.5, y: 1)
  public static let topLeading = UnitPoint(x: 0, y: 0)
  public static let topTrailing = UnitPoint(x: 1, y: 0)
  public static let bottomLeading = UnitPoint(x: 0, y: 1)
  public static let bottomTrailing = UnitPoint(x: 1, y: 1)
}

@frozen
public enum Edge: Int8, CaseIterable, Hashable, Sendable {
  case top = 0
  case leading = 1
  case bottom = 2
  case trailing = 3

  @frozen
  public struct Set: OptionSet, Sendable {
    public let rawValue: Int8

    public init(rawValue: Int8) {
      self.rawValue = rawValue
    }

    public init(_ e: Edge) {
      self.rawValue = 1 &<< e.rawValue
    }

    public static let top = Edge.Set(rawValue: 1 << 0)
    public static let leading = Edge.Set(rawValue: 1 << 1)
    public static let bottom = Edge.Set(rawValue: 1 << 2)
    public static let trailing = Edge.Set(rawValue: 1 << 3)
    public static let all: Edge.Set = [.top, .leading, .bottom, .trailing]
    public static let horizontal: Edge.Set = [.leading, .trailing]
    public static let vertical: Edge.Set = [.top, .bottom]
  }
}

@frozen
public enum Axis: Int8, CaseIterable, Hashable, Sendable {
  case horizontal = 0
  case vertical = 1

  @frozen
  public struct Set: OptionSet, Sendable {
    public let rawValue: Int8

    public init(rawValue: Int8) {
      self.rawValue = rawValue
    }

    public static let horizontal = Axis.Set(rawValue: 1 << 0)
    public static let vertical = Axis.Set(rawValue: 1 << 1)
  }
}

@frozen
public enum VerticalEdge: Int8, CaseIterable, Hashable, Codable, Sendable {
  case top = 0
  case bottom = 1

  @frozen
  public struct Set: OptionSet, Sendable {
    public let rawValue: Int8

    public init(rawValue: Int8) {
      self.rawValue = rawValue
    }

    public init(_ e: VerticalEdge) {
      self.rawValue = 1 &<< e.rawValue
    }

    public static let top = VerticalEdge.Set(rawValue: 1 << 0)
    public static let bottom = VerticalEdge.Set(rawValue: 1 << 1)
    public static let all: VerticalEdge.Set = [.top, .bottom]
  }
}

@frozen
public struct EdgeInsets: Equatable, Sendable {
  public var top: CGFloat
  public var leading: CGFloat
  public var bottom: CGFloat
  public var trailing: CGFloat

  @inlinable
  public init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) {
    self.top = top
    self.leading = leading
    self.bottom = bottom
    self.trailing = trailing
  }

  @inlinable
  public init() {
    self.top = 0
    self.leading = 0
    self.bottom = 0
    self.trailing = 0
  }

  public init(_all: CGFloat) {
    self.top = _all
    self.leading = _all
    self.bottom = _all
    self.trailing = _all
  }
}

@frozen
public enum TextAlignment: Hashable, CaseIterable, Sendable {
  case leading
  case center
  case trailing
}

@frozen
public enum ContentMode: Hashable, CaseIterable, Sendable {
  case fit
  case fill
}

@frozen
public struct FillStyle: Equatable, Sendable {
  public var isEOFilled: Bool
  public var isAntialiased: Bool

  @inlinable
  public init(eoFill: Bool = false, antialiased: Bool = true) {
    self.isEOFilled = eoFill
    self.isAntialiased = antialiased
  }
}

@frozen
public struct Angle: Hashable, Comparable, Sendable {
  public var radians: Double

  @inlinable
  public var degrees: Double {
    get { radians * (180.0 / .pi) }
    set { radians = newValue * (.pi / 180.0) }
  }

  @inlinable
  public init() {
    self.radians = 0
  }

  @inlinable
  public init(radians: Double) {
    self.radians = radians
  }

  @inlinable
  public init(degrees: Double) {
    self.radians = degrees * (.pi / 180.0)
  }

  public static let zero = Angle(radians: 0)

  @inlinable
  public static func radians(_ radians: Double) -> Angle {
    return Angle(radians: radians)
  }

  @inlinable
  public static func degrees(_ degrees: Double) -> Angle {
    return Angle(degrees: degrees)
  }

  public static func < (lhs: Angle, rhs: Angle) -> Bool {
    return lhs.radians < rhs.radians
  }
}

@frozen
public struct ProposedViewSize: Equatable, Sendable {
  public var width: CGFloat?
  public var height: CGFloat?

  public static let zero = ProposedViewSize(width: 0, height: 0)
  public static let infinity = ProposedViewSize(width: .infinity, height: .infinity)
  public static let unspecified = ProposedViewSize(width: nil, height: nil)

  @inlinable
  public init(width: CGFloat?, height: CGFloat?) {
    self.width = width
    self.height = height
  }

  @inlinable
  public init(_ size: CGSize) {
    self.width = size.width
    self.height = size.height
  }

  @inlinable
  public func replacingUnspecifiedDimensions(by size: CGSize = CGSize(width: 10, height: 10)) -> CGSize {
    return CGSize(width: width ?? size.width, height: height ?? size.height)
  }
}

@frozen
public struct SafeAreaRegions: OptionSet, Sendable {
  public let rawValue: UInt

  @inlinable
  public init(rawValue: UInt) {
    self.rawValue = rawValue
  }

  public static let container = SafeAreaRegions(rawValue: 1 << 0)
  public static let keyboard = SafeAreaRegions(rawValue: 1 << 1)
  public static let all = SafeAreaRegions(rawValue: UInt.max)
}

@frozen
public struct GestureMask: OptionSet, Sendable {
  public let rawValue: UInt32

  public init(rawValue: UInt32) {
    self.rawValue = rawValue
  }

  public static let none: GestureMask = []
  public static let gesture = GestureMask(rawValue: 1 << 0)
  public static let subviews = GestureMask(rawValue: 1 << 1)
  public static let all: GestureMask = [.gesture, .subviews]
}

@frozen
public enum HoverPhase: Equatable, Sendable {
  case active(CGPoint)
  case ended
}

/* --- Resilient Enums & Value Structs --- */

public enum CoordinateSpace: Equatable, Hashable {
  case global
  case local
  case named(AnyHashable)

  public var isGlobal: Bool {
    if case .global = self { return true }
    return false
  }

  public var isLocal: Bool {
    if case .local = self { return true }
    return false
  }
}

public enum ColorScheme: CaseIterable, Equatable, Hashable, Sendable {
  case light
  case dark
}

public enum ControlSize: CaseIterable, Equatable, Hashable, Sendable {
  case mini
  case small
  case regular
  case large
  case extraLarge
}

public enum DynamicTypeSize: CaseIterable, Equatable, Hashable, Comparable, Sendable {
  case xSmall
  case small
  case medium
  case large
  case xLarge
  case xxLarge
  case xxxLarge
  case accessibility1
  case accessibility2
  case accessibility3
  case accessibility4
  case accessibility5

  private var _order: Int {
    switch self {
    case .xSmall: return 0
    case .small: return 1
    case .medium: return 2
    case .large: return 3
    case .xLarge: return 4
    case .xxLarge: return 5
    case .xxxLarge: return 6
    case .accessibility1: return 7
    case .accessibility2: return 8
    case .accessibility3: return 9
    case .accessibility4: return 10
    case .accessibility5: return 11
    }
  }

  public var isAccessibilitySize: Bool { _order >= 7 }

  public static func < (lhs: DynamicTypeSize, rhs: DynamicTypeSize) -> Bool {
    return lhs._order < rhs._order
  }
}

public enum LayoutDirection: CaseIterable, Equatable, Hashable, Sendable {
  case leftToRight
  case rightToLeft
}

public enum LayoutDirectionBehavior: Equatable, Hashable, Sendable {
  case fixed
  case mirrors(in: LayoutDirection)
}

public enum ScenePhase: Equatable, Hashable, Comparable, Sendable {
  case background
  case inactive
  case active

  private var _order: Int {
    switch self {
    case .background: return 0
    case .inactive: return 1
    case .active: return 2
    }
  }

  public static func < (lhs: ScenePhase, rhs: ScenePhase) -> Bool {
    return lhs._order < rhs._order
  }
}

public enum UserInterfaceSizeClass: Equatable, Hashable, Sendable {
  case compact
  case regular
}

@frozen
public enum Visibility: CaseIterable, Equatable, Hashable, Sendable {
  case automatic
  case visible
  case hidden
}

public struct ScrollIndicatorVisibility: Equatable, Hashable, Sendable {
  internal let _raw: UInt8
  internal init(_ raw: UInt8) { self._raw = raw }
  public static let automatic = ScrollIndicatorVisibility(0)
  public static let visible = ScrollIndicatorVisibility(1)
  public static let hidden = ScrollIndicatorVisibility(2)
  public static let never = ScrollIndicatorVisibility(3)
}

public struct ScrollBounceBehavior: Equatable, Hashable, Sendable {
  internal let _raw: UInt8
  internal init(_ raw: UInt8) { self._raw = raw }
  public static let automatic = ScrollBounceBehavior(0)
  public static let always = ScrollBounceBehavior(1)
  public static let basedOnSize = ScrollBounceBehavior(2)
}

public enum RoundedCornerStyle: Equatable, Hashable, Sendable {
  case circular
  case continuous
}

public enum ShapeRole: Equatable, Hashable, Sendable {
  case fill
  case stroke
  case separator
}

public struct ButtonRole: Equatable, Hashable, Sendable {
  internal let _raw: UInt8
  internal init(_ raw: UInt8) { self._raw = raw }
  public static let destructive = ButtonRole(1)
  public static let cancel = ButtonRole(2)
}

public struct ButtonBorderShape: Equatable, Hashable, Sendable {
  internal let _raw: UInt8
  internal let _radius: CGFloat
  internal init(_ raw: UInt8, radius: CGFloat = 0) {
    self._raw = raw
    self._radius = radius
  }
  public static let automatic = ButtonBorderShape(0)
  public static let capsule = ButtonBorderShape(1)
  public static let roundedRectangle = ButtonBorderShape(2, radius: 8)
  public static func roundedRectangle(radius: CGFloat) -> ButtonBorderShape {
    return ButtonBorderShape(2, radius: radius)
  }
}

public struct ContentShapeKinds: OptionSet, Sendable {
  public var rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }
  public static let interaction = ContentShapeKinds(rawValue: 1 << 0)
  public static let dragPreview = ContentShapeKinds(rawValue: 1 << 1)
  public static let contextMenuPreview = ContentShapeKinds(rawValue: 1 << 2)
  public static let hoverEffect = ContentShapeKinds(rawValue: 1 << 3)
  public static let focusEffect = ContentShapeKinds(rawValue: 1 << 4)
  public static let accessibility = ContentShapeKinds(rawValue: 1 << 6)
}

public struct SubmitTriggers: OptionSet, Sendable {
  public typealias RawValue = Int
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }
  public static let text = SubmitTriggers(rawValue: 1 << 0)
  public static let search = SubmitTriggers(rawValue: 1 << 2)
}

public struct TextInputAutocapitalization: Equatable, Hashable, Sendable {
  internal let _raw: UInt8
  internal init(_ raw: UInt8) { self._raw = raw }
  public static let never = TextInputAutocapitalization(0)
  public static let words = TextInputAutocapitalization(1)
  public static let sentences = TextInputAutocapitalization(2)
  public static let characters = TextInputAutocapitalization(3)
}

public struct PinnedScrollableViews: OptionSet, Sendable {
  public let rawValue: UInt32
  public init(rawValue: UInt32) { self.rawValue = rawValue }
  public static let sectionHeaders = PinnedScrollableViews(rawValue: 1 << 0)
  public static let sectionFooters = PinnedScrollableViews(rawValue: 1 << 1)
}

public struct NavigationBarItem {
  public enum TitleDisplayMode: Equatable, Hashable, Sendable {
    case automatic
    case inline
    case large
  }
}

public struct ToolbarItemPlacement: Sendable {
  internal let _raw: UInt8
  internal init(_ raw: UInt8) { self._raw = raw }
  public static let automatic = ToolbarItemPlacement(0)
  public static let principal = ToolbarItemPlacement(1)
  public static let navigation = ToolbarItemPlacement(2)
  public static let primaryAction = ToolbarItemPlacement(3)
  public static let confirmationAction = ToolbarItemPlacement(4)
  public static let cancellationAction = ToolbarItemPlacement(5)
  public static let destructiveAction = ToolbarItemPlacement(6)
  public static let status = ToolbarItemPlacement(7)
  public static let keyboard = ToolbarItemPlacement(8)
}

@frozen
public struct EventModifiers: OptionSet, Hashable, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }
  public static let capsLock = EventModifiers(rawValue: 1 << 0)
  public static let shift = EventModifiers(rawValue: 1 << 1)
  public static let control = EventModifiers(rawValue: 1 << 2)
  public static let option = EventModifiers(rawValue: 1 << 3)
  public static let command = EventModifiers(rawValue: 1 << 4)
  public static let numericPad = EventModifiers(rawValue: 1 << 5)
  public static let function = EventModifiers(rawValue: 1 << 6)
  public static let all: EventModifiers = [.capsLock, .shift, .control, .option, .command, .numericPad]
}

public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
  public var character: Character

  public init(_ character: Character) {
    self.character = character
  }

  public init(extendedGraphemeClusterLiteral value: Character) {
    self.character = value
  }

  public static let upArrow = KeyEquivalent("\u{F700}")
  public static let downArrow = KeyEquivalent("\u{F701}")
  public static let leftArrow = KeyEquivalent("\u{F702}")
  public static let rightArrow = KeyEquivalent("\u{F703}")
  public static let escape = KeyEquivalent("\u{1B}")
  public static let delete = KeyEquivalent("\u{7F}")
  public static let deleteForward = KeyEquivalent("\u{F728}")
  public static let home = KeyEquivalent("\u{F729}")
  public static let end = KeyEquivalent("\u{F72B}")
  public static let pageUp = KeyEquivalent("\u{F72C}")
  public static let pageDown = KeyEquivalent("\u{F72D}")
  public static let clear = KeyEquivalent("\u{F739}")
  public static let tab = KeyEquivalent("\t")
  public static let space = KeyEquivalent(" ")
  public static let `return` = KeyEquivalent("\r")
}

public struct KeyboardShortcut: Equatable, Hashable, Sendable {
  public struct Localization: Equatable, Hashable, Sendable {
    internal let _raw: UInt8
    internal init(_ raw: UInt8) { self._raw = raw }
    public static let automatic = Localization(0)
    public static let withoutMirroring = Localization(1)
    public static let custom = Localization(2)
  }

  public var key: KeyEquivalent
  public var modifiers: EventModifiers
  public var localization: Localization

  public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command) {
    self.key = key
    self.modifiers = modifiers
    self.localization = .automatic
  }

  public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command, localization: Localization) {
    self.key = key
    self.modifiers = modifiers
    self.localization = localization
  }

  public static let defaultAction = KeyboardShortcut(.return, modifiers: [])
  public static let cancelAction = KeyboardShortcut(.escape, modifiers: [])
}

/* --- Drag & Drop --- */

public enum DropOperation: Equatable, Hashable, Sendable {
  case cancel
  case forbidden
  case copy
  case move
}

public struct DropProposal: Equatable, Sendable {
  public let operation: DropOperation
  public init(operation: DropOperation) {
    self.operation = operation
  }
}

public struct DropInfo {
  public let location: CGPoint
  internal let _providers: [NSItemProvider]

  public init(location: CGPoint = CGPoint(x: 0, y: 0), providers: [NSItemProvider] = []) {
    self.location = location
    self._providers = providers
  }

  public func hasItemsConforming(to contentTypes: [UTType]) -> Bool {
    for p in _providers {
      for t in contentTypes {
        if kido_sui_item_provider_conforms(p, t.identifier) {
          return true
        }
      }
    }
    return false
  }

  public func itemProviders(for contentTypes: [UTType]) -> [NSItemProvider] {
    var result: [NSItemProvider] = []
    for p in _providers {
      for t in contentTypes {
        if kido_sui_item_provider_conforms(p, t.identifier) {
          result.append(p)
          break
        }
      }
    }
    return result
  }
}

public protocol DropDelegate {
  func validateDrop(info: DropInfo) -> Bool
  func performDrop(info: DropInfo) -> Bool
  func dropEntered(info: DropInfo)
  func dropUpdated(info: DropInfo) -> DropProposal?
  func dropExited(info: DropInfo)
}

extension DropDelegate {
  public func validateDrop(info: DropInfo) -> Bool { return true }
  public func dropEntered(info: DropInfo) {}
  public func dropUpdated(info: DropInfo) -> DropProposal? { return nil }
  public func dropExited(info: DropInfo) {}
}

/* --- Accessibility --- */

public struct AccessibilityChildBehavior: Equatable, Hashable, Sendable {
  internal let _raw: UInt8
  internal init(_ raw: UInt8) { self._raw = raw }
  public static let ignore = AccessibilityChildBehavior(0)
  public static let contain = AccessibilityChildBehavior(1)
  public static let combine = AccessibilityChildBehavior(2)
}

public struct AccessibilityTraits: SetAlgebra, Sendable {
  internal var _bits: UInt64

  public init() {
    self._bits = 0
  }

  internal init(_bits: UInt64) {
    self._bits = _bits
  }

  public static let isButton = AccessibilityTraits(_bits: 1 << 0)
  public static let isHeader = AccessibilityTraits(_bits: 1 << 1)
  public static let isSelected = AccessibilityTraits(_bits: 1 << 2)
  public static let isLink = AccessibilityTraits(_bits: 1 << 3)
  public static let isSearchField = AccessibilityTraits(_bits: 1 << 4)
  public static let isImage = AccessibilityTraits(_bits: 1 << 5)
  public static let playsSound = AccessibilityTraits(_bits: 1 << 6)
  public static let isKeyboardKey = AccessibilityTraits(_bits: 1 << 7)
  public static let isStaticText = AccessibilityTraits(_bits: 1 << 8)
  public static let isSummaryElement = AccessibilityTraits(_bits: 1 << 9)
  public static let updatesFrequently = AccessibilityTraits(_bits: 1 << 10)
  public static let startsMediaSession = AccessibilityTraits(_bits: 1 << 11)
  public static let allowsDirectInteraction = AccessibilityTraits(_bits: 1 << 12)
  public static let causesPageTurn = AccessibilityTraits(_bits: 1 << 13)
  public static let isModal = AccessibilityTraits(_bits: 1 << 14)
  public static let isToggle = AccessibilityTraits(_bits: 1 << 15)

  public func contains(_ member: AccessibilityTraits) -> Bool {
    return (_bits & member._bits) == member._bits
  }

  public func union(_ other: AccessibilityTraits) -> AccessibilityTraits {
    return AccessibilityTraits(_bits: _bits | other._bits)
  }

  public func intersection(_ other: AccessibilityTraits) -> AccessibilityTraits {
    return AccessibilityTraits(_bits: _bits & other._bits)
  }

  public func symmetricDifference(_ other: AccessibilityTraits) -> AccessibilityTraits {
    return AccessibilityTraits(_bits: _bits ^ other._bits)
  }

  @discardableResult
  public mutating func insert(_ newMember: AccessibilityTraits) -> (inserted: Bool, memberAfterInsert: AccessibilityTraits) {
    let was = contains(newMember)
    _bits |= newMember._bits
    return (!was, newMember)
  }

  @discardableResult
  public mutating func remove(_ member: AccessibilityTraits) -> AccessibilityTraits? {
    let inter = _bits & member._bits
    if inter == 0 { return nil }
    _bits &= ~member._bits
    return AccessibilityTraits(_bits: inter)
  }

  @discardableResult
  public mutating func update(with newMember: AccessibilityTraits) -> AccessibilityTraits? {
    let old = contains(newMember) ? newMember : nil
    _bits |= newMember._bits
    return old
  }

  public mutating func formUnion(_ other: AccessibilityTraits) { _bits |= other._bits }
  public mutating func formIntersection(_ other: AccessibilityTraits) { _bits &= other._bits }
  public mutating func formSymmetricDifference(_ other: AccessibilityTraits) { _bits ^= other._bits }
}

public struct AccessibilityActionKind: Equatable, Sendable {
  internal let _raw: UInt8
  internal init(_ raw: UInt8) { self._raw = raw }
  public static let `default` = AccessibilityActionKind(0)
  public static let escape = AccessibilityActionKind(1)
  public static let magicTap = AccessibilityActionKind(2)
}

public enum AccessibilityAdjustmentDirection: Equatable, Hashable, Sendable {
  case increment
  case decrement
}

/* --- Modern Presentation, Transition & Glass Compat Types --- */

public struct ContentTransition: Equatable, Sendable {
  internal let _raw: UInt8
  internal init(_ raw: UInt8) { self._raw = raw }
  public static let identity = ContentTransition(0)
  public static let opacity = ContentTransition(1)
  public static let interpolate = ContentTransition(2)
  public static func numericText(countsDown: Bool = false) -> ContentTransition {
    return ContentTransition(countsDown ? 4 : 3)
  }
}

#if KIDO_SWIFTUI_HOST_TEST
extension ContentTransition {
  public static func symbolEffect<T: KidoSymbols.ContentTransitionSymbolEffect & KidoSymbols.SymbolEffect>(
    _ effect: T,
    options: KidoSymbols.SymbolEffectOptions = .default
  ) -> ContentTransition {
    _ = (effect, options)
    return ContentTransition(5)
  }
}
#else
extension ContentTransition {
  public static func symbolEffect<T: Symbols.ContentTransitionSymbolEffect & Symbols.SymbolEffect>(
    _ effect: T,
    options: Symbols.SymbolEffectOptions = .default
  ) -> ContentTransition {
    _ = (effect, options)
    return ContentTransition(5)
  }
}
#endif

public struct Glass: Equatable, Sendable {
  internal var _kind: UInt8
  internal var _interactive: Bool
  internal init(_ kind: UInt8, interactive: Bool = false) {
    self._kind = kind
    self._interactive = interactive
  }
  public static let regular = Glass(0)
  public static let clear = Glass(1)
  public static let identity = Glass(2)
  public func interactive(_ isEnabled: Bool = true) -> Glass {
    return Glass(_kind, interactive: isEnabled)
  }
}

public struct GlassEffectTransition: Equatable, Sendable {
  internal let _raw: UInt8
  internal init(_ raw: UInt8) { self._raw = raw }
  public static let identity = GlassEffectTransition(0)
  public static let matchedGeometry = GlassEffectTransition(1)
  public static let materialize = GlassEffectTransition(2)
}

public protocol PresentationSizing {
  func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize
}

public struct FittedPresentationSizing: PresentationSizing, Sendable {
  public init() {}
  public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
    return .unspecified
  }
}

extension PresentationSizing where Self == FittedPresentationSizing {
  public static var fitted: FittedPresentationSizing {
    return FittedPresentationSizing()
  }
}

public struct PresentationAdaptation: Equatable, Sendable {
  internal let _raw: UInt8
  internal init(_ raw: UInt8) { self._raw = raw }
  public static let automatic = PresentationAdaptation(0)
  public static let none = PresentationAdaptation(1)
  public static let popover = PresentationAdaptation(2)
  public static let sheet = PresentationAdaptation(3)
  public static let fullScreenCover = PresentationAdaptation(4)
}

public struct UIHostingControllerSizingOptions: OptionSet, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }
  public static let intrinsicContentSize = UIHostingControllerSizingOptions(rawValue: 1 << 0)
  public static let preferredContentSize = UIHostingControllerSizingOptions(rawValue: 1 << 1)
}

/* --- VectorArithmetic & Animatable --- */

public protocol VectorArithmetic: AdditiveArithmetic {
  mutating func scale(by rhs: Double)
  var magnitudeSquared: Double { get }
}

@frozen
public struct EmptyAnimatableData: VectorArithmetic, Sendable {
  @inlinable public init() {}
  @inlinable public static var zero: EmptyAnimatableData { EmptyAnimatableData() }
  @inlinable public static func += (lhs: inout EmptyAnimatableData, rhs: EmptyAnimatableData) {}
  @inlinable public static func -= (lhs: inout EmptyAnimatableData, rhs: EmptyAnimatableData) {}
  @inlinable public static func + (lhs: EmptyAnimatableData, rhs: EmptyAnimatableData) -> EmptyAnimatableData {
    return EmptyAnimatableData()
  }
  @inlinable public static func - (lhs: EmptyAnimatableData, rhs: EmptyAnimatableData) -> EmptyAnimatableData {
    return EmptyAnimatableData()
  }
  @inlinable public mutating func scale(by rhs: Double) {}
  @inlinable public var magnitudeSquared: Double { return 0 }
}

extension Double: VectorArithmetic {
  public mutating func scale(by rhs: Double) { self *= rhs }
  public var magnitudeSquared: Double { return self * self }
}

extension Float: VectorArithmetic {
  public mutating func scale(by rhs: Double) { self *= Float(rhs) }
  public var magnitudeSquared: Double { let d = Double(self); return d * d }
}

extension CGFloat: VectorArithmetic {
  public mutating func scale(by rhs: Double) { self *= CGFloat(rhs) }
  public var magnitudeSquared: Double { let d = Double(self); return d * d }
}

@frozen
public struct AnimatablePair<First: VectorArithmetic, Second: VectorArithmetic>: VectorArithmetic, Equatable {
  public var first: First
  public var second: Second

  @inlinable
  public init(_ first: First, _ second: Second) {
    self.first = first
    self.second = second
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    return lhs.first == rhs.first && lhs.second == rhs.second
  }

  public static var zero: AnimatablePair<First, Second> {
    return AnimatablePair(.zero, .zero)
  }

  public static func + (lhs: Self, rhs: Self) -> Self {
    return AnimatablePair(lhs.first + rhs.first, lhs.second + rhs.second)
  }

  public static func += (lhs: inout Self, rhs: Self) {
    lhs.first += rhs.first
    lhs.second += rhs.second
  }

  public static func - (lhs: Self, rhs: Self) -> Self {
    return AnimatablePair(lhs.first - rhs.first, lhs.second - rhs.second)
  }

  public static func -= (lhs: inout Self, rhs: Self) {
    lhs.first -= rhs.first
    lhs.second -= rhs.second
  }

  public mutating func scale(by rhs: Double) {
    first.scale(by: rhs)
    second.scale(by: rhs)
  }

  public var magnitudeSquared: Double {
    return first.magnitudeSquared + second.magnitudeSquared
  }
}

public protocol Animatable {
  associatedtype AnimatableData: VectorArithmetic = EmptyAnimatableData
  var animatableData: AnimatableData { get set }
  static func _makeAnimatable(value: inout _GraphValue<Self>, inputs: _GraphInputs)
}

extension Animatable where AnimatableData == EmptyAnimatableData {
  public var animatableData: EmptyAnimatableData {
    get { EmptyAnimatableData() }
    set {}
  }

  public static func _makeAnimatable(value: inout _GraphValue<Self>, inputs: _GraphInputs) {}
}

extension Animatable {
  public static func _makeAnimatable(value: inout _GraphValue<Self>, inputs: _GraphInputs) {}
}

extension CGSize: Animatable {
  public typealias AnimatableData = AnimatablePair<CGFloat, CGFloat>
  public var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { AnimatablePair(width, height) }
    set { width = newValue.first; height = newValue.second }
  }
}

extension CGPoint: Animatable {
  public typealias AnimatableData = AnimatablePair<CGFloat, CGFloat>
  public var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { AnimatablePair(x, y) }
    set { x = newValue.first; y = newValue.second }
  }
}

/* --- ProjectionTransform & GeometryEffect --- */

@frozen
public struct ProjectionTransform: Equatable, Sendable {
  public var m11: CGFloat = 1
  public var m12: CGFloat = 0
  public var m13: CGFloat = 0
  public var m21: CGFloat = 0
  public var m22: CGFloat = 1
  public var m23: CGFloat = 0
  public var m31: CGFloat = 0
  public var m32: CGFloat = 0
  public var m33: CGFloat = 1

  @inlinable public init() {}

  @inlinable
  public init(_ m: CGAffineTransform) {
    self.m11 = m.a
    self.m12 = m.b
    self.m21 = m.c
    self.m22 = m.d
    self.m31 = m.tx
    self.m32 = m.ty
  }
}

/* --- PropertyList, Transaction, Animation & AnyTransition --- */

@usableFromInline
internal final class _PropertyListElement: @unchecked Sendable {
  internal var animation: Animation?
  internal var disablesAnimations: Bool = false
  internal var isContinuous: Bool = false

  internal init(animation: Animation? = nil, disablesAnimations: Bool = false) {
    self.animation = animation
    self.disablesAnimations = disablesAnimations
  }

  internal func copy() -> _PropertyListElement {
    let e = _PropertyListElement(animation: animation, disablesAnimations: disablesAnimations)
    e.isContinuous = isContinuous
    return e
  }
}

@usableFromInline
@frozen
internal struct PropertyList: @unchecked Sendable {
  @usableFromInline
  internal var elements: _PropertyListElement?

  @usableFromInline
  internal init(elements: _PropertyListElement? = nil) {
    self.elements = elements
  }
}

@frozen
public struct Transaction {
  @usableFromInline
  internal var plist: PropertyList

  @inlinable
  public init() {
    self.plist = PropertyList(elements: nil)
  }

  public init(animation: Animation?) {
    self.plist = PropertyList(elements: _PropertyListElement(animation: animation))
  }

  public var animation: Animation? {
    get { plist.elements?.animation }
    set {
      if let e = plist.elements {
        let c = e.copy()
        c.animation = newValue
        plist.elements = c
      } else {
        plist.elements = _PropertyListElement(animation: newValue)
      }
    }
  }

  public var disablesAnimations: Bool {
    get { plist.elements?.disablesAnimations ?? false }
    set {
      if let e = plist.elements {
        let c = e.copy()
        c.disablesAnimations = newValue
        plist.elements = c
      } else {
        plist.elements = _PropertyListElement(animation: nil, disablesAnimations: newValue)
      }
    }
  }

  public var isContinuous: Bool {
    get { plist.elements?.isContinuous ?? false }
    set {
      let c = plist.elements?.copy() ?? _PropertyListElement()
      c.isContinuous = newValue
      plist.elements = c
    }
  }
}

@usableFromInline
internal class AnimationBoxBase: @unchecked Sendable {
  internal let kind: Int
  internal let duration: Double
  internal let p1: Double
  internal let p2: Double
  internal let p3: Double

  internal init(kind: Int, duration: Double = 0.35, p1: Double = 0, p2: Double = 0, p3: Double = 0) {
    self.kind = kind
    self.duration = duration
    self.p1 = p1
    self.p2 = p2
    self.p3 = p3
  }
}

@frozen
public struct Animation: Equatable, Sendable {
  @usableFromInline
  internal var box: AnimationBoxBase

  internal init(_box: AnimationBoxBase) {
    self.box = _box
  }

  public static let `default` = Animation(_box: AnimationBoxBase(kind: 0, duration: 0.35))

  public static var linear: Animation { linear(duration: 0.35) }
  public static func linear(duration: Double) -> Animation {
    return Animation(_box: AnimationBoxBase(kind: 1, duration: duration))
  }

  public static var easeIn: Animation { easeIn(duration: 0.35) }
  public static func easeIn(duration: Double) -> Animation {
    return Animation(_box: AnimationBoxBase(kind: 2, duration: duration))
  }

  public static var easeOut: Animation { easeOut(duration: 0.35) }
  public static func easeOut(duration: Double) -> Animation {
    return Animation(_box: AnimationBoxBase(kind: 3, duration: duration))
  }

  public static var easeInOut: Animation { easeInOut(duration: 0.35) }
  public static func easeInOut(duration: Double) -> Animation {
    return Animation(_box: AnimationBoxBase(kind: 4, duration: duration))
  }

  public static func spring(
    response: Double = 0.55,
    dampingFraction: Double = 0.825,
    blendDuration: Double = 0
  ) -> Animation {
    return Animation(_box: AnimationBoxBase(kind: 5, duration: response, p1: dampingFraction, p2: blendDuration))
  }

  public static func interpolatingSpring(
    mass: Double = 1.0,
    stiffness: Double,
    damping: Double,
    initialVelocity: Double = 0.0
  ) -> Animation {
    return Animation(_box: AnimationBoxBase(kind: 6, duration: mass, p1: stiffness, p2: damping, p3: initialVelocity))
  }

  public func speed(_ speed: Double) -> Animation {
    let d = speed > 0 ? box.duration / speed : box.duration
    return Animation(_box: AnimationBoxBase(kind: box.kind, duration: d, p1: box.p1, p2: box.p2, p3: box.p3))
  }

  public func delay(_ delay: Double) -> Animation {
    return Animation(_box: AnimationBoxBase(kind: box.kind, duration: box.duration + max(0, delay), p1: box.p1, p2: box.p2, p3: box.p3))
  }

  public static func == (lhs: Animation, rhs: Animation) -> Bool {
    return lhs.box.kind == rhs.box.kind &&
      lhs.box.duration == rhs.box.duration &&
      lhs.box.p1 == rhs.box.p1 &&
      lhs.box.p2 == rhs.box.p2 &&
      lhs.box.p3 == rhs.box.p3
  }
}

public func withAnimation<Result>(
  _ animation: Animation? = .default,
  _ body: () throws -> Result
) rethrows -> Result {
  _ = animation
  return try body()
}

public func withTransaction<Result>(
  _ transaction: Transaction,
  _ body: () throws -> Result
) rethrows -> Result {
  _ = transaction
  return try body()
}

@usableFromInline
internal class AnyTransitionBox {
  internal let kind: Int
  internal init(kind: Int) { self.kind = kind }
}

@frozen
public struct AnyTransition {
  @usableFromInline
  internal let box: AnyTransitionBox

  internal init(_box: AnyTransitionBox) {
    self.box = _box
  }

  public static let identity = AnyTransition(_box: AnyTransitionBox(kind: 0))
  public static let opacity = AnyTransition(_box: AnyTransitionBox(kind: 1))
  public static let slide = AnyTransition(_box: AnyTransitionBox(kind: 2))

  public static var scale: AnyTransition { scale(scale: 0, anchor: .center) }

  public static func scale(scale: CGFloat, anchor: UnitPoint = .center) -> AnyTransition {
    _ = (scale, anchor)
    return AnyTransition(_box: AnyTransitionBox(kind: 3))
  }

  public static func move(edge: Edge) -> AnyTransition {
    return AnyTransition(_box: AnyTransitionBox(kind: 10 + Int(edge.rawValue)))
  }

  public static func offset(x: CGFloat = 0, y: CGFloat = 0) -> AnyTransition {
    _ = (x, y)
    return AnyTransition(_box: AnyTransitionBox(kind: 4))
  }

  public static func offset(_ offset: CGSize) -> AnyTransition {
    return Self.offset(x: offset.width, y: offset.height)
  }

  public static func asymmetric(insertion: AnyTransition, removal: AnyTransition) -> AnyTransition {
    _ = (insertion, removal)
    return AnyTransition(_box: AnyTransitionBox(kind: 5))
  }

  public func combined(with other: AnyTransition) -> AnyTransition {
    _ = other
    return AnyTransition(_box: AnyTransitionBox(kind: 6))
  }
}
