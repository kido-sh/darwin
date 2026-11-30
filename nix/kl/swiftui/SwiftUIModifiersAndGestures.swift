/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room SwiftUI.framework ViewModifier, ModifiedContent, all @frozen
 * built-in layout/effect/environment/accessibility modifiers, Gestures,
 * View extension modifiers, and App/Scene lifecycle types.
 */

import Combine
import CoreGraphics
import Foundation
import UniformTypeIdentifiers
@_exported import KidoSwiftUIShim
@_implementationOnly import KidoSwiftUIHelpers

/* --- ViewModifier & ModifiedContent --- */

public struct _ViewModifier_Content<Modifier: ViewModifier>: View {
  internal var _node: _SuiNode?
  internal init(_ node: _SuiNode? = nil) { self._node = node }
  public typealias Body = Never
}

public protocol ViewModifier {
  static func _makeView(
    modifier: _GraphValue<Self>,
    inputs: _ViewInputs,
    body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs
  ) -> _ViewOutputs
  static func _makeViewList(
    modifier: _GraphValue<Self>,
    inputs: _ViewListInputs,
    body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs
  ) -> _ViewListOutputs
  static func _viewListCount(
    inputs: _ViewListCountInputs,
    body: (_ViewListCountInputs) -> Int?
  ) -> Int?
  associatedtype Body: View
  @ViewBuilder func body(content: Self.Content) -> Self.Body
  typealias Content = _ViewModifier_Content<Self>
}

extension ViewModifier {
  public static func _makeView(
    modifier: _GraphValue<Self>,
    inputs: _ViewInputs,
    body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs
  ) -> _ViewOutputs {
    return _ViewOutputs()
  }

  public static func _makeViewList(
    modifier: _GraphValue<Self>,
    inputs: _ViewListInputs,
    body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs
  ) -> _ViewListOutputs {
    return _ViewListOutputs()
  }

  public static func _viewListCount(
    inputs: _ViewListCountInputs,
    body: (_ViewListCountInputs) -> Int?
  ) -> Int? {
    return body(inputs)
  }
}

extension ViewModifier where Body == Never {
  public func body(content: Self.Content) -> Never {
    fatalError("Primitive ViewModifier.body should never be called")
  }
}

@frozen
public struct ModifiedContent<Content, Modifier> {
  public var content: Content
  public var modifier: Modifier

  @inlinable
  public init(content: Content, modifier: Modifier) {
    self.content = content
    self.modifier = modifier
  }
}

extension ModifiedContent: View where Content: View, Modifier: ViewModifier {
  public typealias Body = Never
}

extension ModifiedContent: ViewModifier where Content: ViewModifier, Modifier: ViewModifier {
  public typealias Body = Never
}

/* --- Built-In @frozen Layout, Effect, Background, Environment, Action Modifiers --- */

@frozen
public struct _FrameLayout: ViewModifier {
  internal let width: CGFloat?
  internal let height: CGFloat?
  internal let alignment: Alignment

  public init(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) {
    self.width = width
    self.height = height
    self.alignment = alignment
  }

  public typealias Body = Never
}

@frozen
public struct _FlexFrameLayout: ViewModifier {
  internal let minWidth: CGFloat?
  internal let idealWidth: CGFloat?
  internal let maxWidth: CGFloat?
  internal let minHeight: CGFloat?
  internal let idealHeight: CGFloat?
  internal let maxHeight: CGFloat?
  internal let alignment: Alignment

  public init(
    minWidth: CGFloat? = nil,
    idealWidth: CGFloat? = nil,
    maxWidth: CGFloat? = nil,
    minHeight: CGFloat? = nil,
    idealHeight: CGFloat? = nil,
    maxHeight: CGFloat? = nil,
    alignment: Alignment = .center
  ) {
    self.minWidth = minWidth
    self.idealWidth = idealWidth
    self.maxWidth = maxWidth
    self.minHeight = minHeight
    self.idealHeight = idealHeight
    self.maxHeight = maxHeight
    self.alignment = alignment
  }

  public typealias Body = Never
}

@frozen
public struct _PaddingLayout: ViewModifier {
  public var edges: Edge.Set
  public var insets: EdgeInsets?

  @inlinable
  public init(edges: Edge.Set = .all, insets: EdgeInsets?) {
    self.edges = edges
    self.insets = insets
  }

  public typealias Body = Never
}

@frozen
public struct _FixedSizeLayout: ViewModifier {
  @usableFromInline internal var horizontal: Bool
  @usableFromInline internal var vertical: Bool

  @inlinable
  public init(horizontal: Bool = true, vertical: Bool = true) {
    self.horizontal = horizontal
    self.vertical = vertical
  }

  public typealias Body = Never
}

@frozen
public struct _AspectRatioLayout: ViewModifier {
  public var aspectRatio: CGFloat?
  public var contentMode: ContentMode

  @inlinable
  public init(aspectRatio: CGFloat? = nil, contentMode: ContentMode) {
    self.aspectRatio = aspectRatio
    self.contentMode = contentMode
  }

  public typealias Body = Never
}

@frozen
public struct _SafeAreaRegionsIgnoringLayout: ViewModifier {
  public var regions: SafeAreaRegions
  public var edges: Edge.Set

  @inlinable
  public init(regions: SafeAreaRegions, edges: Edge.Set) {
    self.regions = regions
    self.edges = edges
  }

  public typealias Body = Never
}

@frozen
public struct _OpacityEffect: ViewModifier, Equatable, Animatable {
  public var opacity: Double

  @inlinable
  public init(opacity: Double) {
    self.opacity = opacity
  }

  public var animatableData: Double {
    get { opacity }
    set { opacity = newValue }
  }

  public typealias Body = Never
}

@frozen
public struct _OffsetEffect: ViewModifier, Equatable, Animatable {
  public var offset: CGSize

  @inlinable
  public init(offset: CGSize) {
    self.offset = offset
  }

  public var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { offset.animatableData }
    set { offset.animatableData = newValue }
  }

  public func effectValue(size: CGSize) -> ProjectionTransform {
    _ = size
    return ProjectionTransform(CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: offset.width, ty: offset.height))
  }

  public typealias Body = Never
}

@frozen
public struct _ScaleEffect: ViewModifier, Equatable, Animatable {
  public var scale: CGSize
  public var anchor: UnitPoint

  @inlinable
  public init(scale: CGSize, anchor: UnitPoint = .center) {
    self.scale = scale
    self.anchor = anchor
  }

  public var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
    get { AnimatablePair(scale.animatableData, AnimatablePair(anchor.x, anchor.y)) }
    set {
      scale.animatableData = newValue.first
      anchor.x = newValue.second.first
      anchor.y = newValue.second.second
    }
  }

  public func effectValue(size: CGSize) -> ProjectionTransform {
    _ = size
    return ProjectionTransform(CGAffineTransform(a: scale.width, b: 0, c: 0, d: scale.height, tx: 0, ty: 0))
  }

  public typealias Body = Never
}

@frozen
public struct _RotationEffect: ViewModifier, Equatable, Animatable {
  public var angle: Angle
  public var anchor: UnitPoint

  @inlinable
  public init(angle: Angle, anchor: UnitPoint = .center) {
    self.angle = angle
    self.anchor = anchor
  }

  public var animatableData: AnimatablePair<Double, AnimatablePair<CGFloat, CGFloat>> {
    get { AnimatablePair(angle.radians, AnimatablePair(anchor.x, anchor.y)) }
    set {
      angle.radians = newValue.first
      anchor.x = newValue.second.first
      anchor.y = newValue.second.second
    }
  }

  public func effectValue(size: CGSize) -> ProjectionTransform {
    _ = size
    return ProjectionTransform()
  }

  public typealias Body = Never
}

@frozen
public struct _ShadowEffect: ViewModifier, Equatable {
  public var color: Color
  public var radius: CGFloat
  public var offset: CGSize

  @inlinable
  public init(color: Color, radius: CGFloat, offset: CGSize) {
    self.color = color
    self.radius = radius
    self.offset = offset
  }

  public typealias Body = Never
}

@frozen
public struct _ClipEffect<ClipShape: Shape>: ViewModifier, Animatable {
  public var shape: ClipShape
  public var style: FillStyle

  @inlinable
  public init(shape: ClipShape, style: FillStyle = FillStyle()) {
    self.shape = shape
    self.style = style
  }

  public var animatableData: ClipShape.AnimatableData {
    get { shape.animatableData }
    set { shape.animatableData = newValue }
  }

  public typealias Body = Never
}

@frozen
public struct _HiddenModifier: ViewModifier {
  @inlinable public init() {}
  public typealias Body = Never
}

@frozen
public struct _AllowsHitTestingModifier: ViewModifier, Equatable {
  public var allowsHitTesting: Bool

  @inlinable
  public init(allowsHitTesting: Bool) {
    self.allowsHitTesting = allowsHitTesting
  }

  public typealias Body = Never
}

@frozen
public struct _GeometryGroupEffect: ViewModifier, Equatable {
  @inlinable public init() {}
  public typealias Body = Never
}

@frozen
public struct _BackgroundModifier<Background: View>: ViewModifier {
  public var background: Background
  public var alignment: Alignment

  @inlinable
  public init(background: Background, alignment: Alignment = .center) {
    self.background = background
    self.alignment = alignment
  }

  public typealias Body = Never
}

@frozen
public struct _OverlayModifier<Overlay: View>: ViewModifier {
  public var overlay: Overlay
  public var alignment: Alignment

  @inlinable
  public init(overlay: Overlay, alignment: Alignment = .center) {
    self.overlay = overlay
    self.alignment = alignment
  }

  public typealias Body = Never
}

@frozen
public struct _BackgroundStyleModifier<Style: ShapeStyle>: ViewModifier {
  public var style: Style
  public var ignoresSafeAreaEdges: Edge.Set

  @inlinable
  public init(style: Style, ignoresSafeAreaEdges: Edge.Set) {
    self.style = style
    self.ignoresSafeAreaEdges = ignoresSafeAreaEdges
  }

  public typealias Body = Never
}

@frozen
public struct _ForegroundStyleModifier<Style: ShapeStyle>: ViewModifier {
  public var style: Style

  @inlinable
  public init(style: Style) {
    self.style = style
  }

  public typealias Body = Never
}

@frozen
public struct _BackgroundShapeModifier<Style: ShapeStyle, Bounds: Shape>: ViewModifier {
  public var style: Style
  public var shape: Bounds
  public var fillStyle: FillStyle

  @inlinable
  public init(style: Style, shape: Bounds, fillStyle: FillStyle) {
    self.style = style
    self.shape = shape
    self.fillStyle = fillStyle
  }

  public typealias Body = Never
}

@frozen
public struct _InsettableBackgroundShapeModifier<Style: ShapeStyle, Bounds: InsettableShape>: ViewModifier {
  public var style: Style
  public var shape: Bounds
  public var fillStyle: FillStyle

  @inlinable
  public init(style: Style, shape: Bounds, fillStyle: FillStyle) {
    self.style = style
    self.shape = shape
    self.fillStyle = fillStyle
  }

  public typealias Body = Never
}

@frozen
public struct _InsetViewModifier<Content: View>: ViewModifier {
  @usableFromInline internal var content: Content
  @usableFromInline internal var properties: (regions: SafeAreaRegions, spacing: CGFloat?, edge: Edge, alignmentKey: AlignmentKey)

  @inlinable
  public init(content: Content, edge: Edge, regions: SafeAreaRegions, spacing: CGFloat?, alignmentKey: AlignmentKey) {
    self.content = content
    self.properties = (regions, spacing, edge, alignmentKey)
  }

  public typealias Body = Never
}

@frozen
public struct _EnvironmentKeyWritingModifier<Value>: ViewModifier {
  public var keyPath: WritableKeyPath<EnvironmentValues, Value>
  public var value: Value

  @inlinable
  public init(keyPath: WritableKeyPath<EnvironmentValues, Value>, value: Value) {
    self.keyPath = keyPath
    self.value = value
  }

  public typealias Body = Never
}

@frozen
public struct _EnvironmentKeyTransformModifier<Value>: ViewModifier {
  public var keyPath: WritableKeyPath<EnvironmentValues, Value>
  public var transform: (inout Value) -> Void

  @inlinable
  public init(keyPath: WritableKeyPath<EnvironmentValues, Value>, transform: @escaping (inout Value) -> Void) {
    self.keyPath = keyPath
    self.transform = transform
  }

  public typealias Body = Never
}

@frozen
public struct _TransactionModifier: ViewModifier {
  public var transform: (inout Transaction) -> Void

  @inlinable
  public init(transform: @escaping (inout Transaction) -> Void) {
    self.transform = transform
  }

  public typealias Body = Never
}

@frozen
public struct _AnimationModifier<Value: Equatable>: ViewModifier {
  public var animation: Animation?
  public var value: Value

  @inlinable
  public init(animation: Animation?, value: Value) {
    self.animation = animation
    self.value = value
  }

  public typealias Body = Never
}

@frozen
public struct _AppearanceActionModifier: ViewModifier {
  public var appear: (() -> Void)?
  public var disappear: (() -> Void)?

  @inlinable
  public init(appear: (() -> Void)? = nil, disappear: (() -> Void)? = nil) {
    self.appear = appear
    self.disappear = disappear
  }

  public typealias Body = Never
}

@frozen
public struct _ValueActionModifier<Value: Equatable>: ViewModifier {
  public var value: Value
  public var action: (Value) -> Void

  @inlinable
  public init(value: Value, action: @escaping (Value) -> Void) {
    self.value = value
    self.action = action
  }

  public typealias Body = Never
}

@frozen
public struct _HoverRegionModifier: ViewModifier {
  public let callback: (Bool) -> Void

  @inlinable
  public init(_ callback: @escaping (Bool) -> Void) {
    self.callback = callback
  }

  public typealias Body = Never
}

@frozen
public struct _ContentShapeModifier<ContentShape: Shape>: ViewModifier {
  public var shape: ContentShape
  public var eoFill: Bool

  @inlinable
  public init(shape: ContentShape, eoFill: Bool = false) {
    self.shape = shape
    self.eoFill = eoFill
  }

  public typealias Body = Never
}

@frozen
public struct _ContentShapeKindModifier<ContentShape: Shape>: ViewModifier {
  public var shape: ContentShape
  public var eoFill: Bool
  public var kind: ContentShapeKinds

  @inlinable
  public init(shape: ContentShape, eoFill: Bool = false, kind: ContentShapeKinds) {
    self.shape = shape
    self.eoFill = eoFill
    self.kind = kind
  }

  public typealias Body = Never
}

@frozen
public struct _PreferenceWritingModifier<Key: PreferenceKey>: ViewModifier {
  public var value: Key.Value

  @inlinable
  public init(key: Key.Type = Key.self, value: Key.Value) {
    self.value = value
  }

  public typealias Body = Never
}

@frozen
public struct _AnchorWritingModifier<AnchorValue, Key: PreferenceKey>: ViewModifier {
  public var anchor: Anchor<AnchorValue>.Source
  public var transform: (Anchor<AnchorValue>) -> Key.Value

  @inlinable
  public init(anchor: Anchor<AnchorValue>.Source, transform: @escaping (Anchor<AnchorValue>) -> Key.Value) {
    self.anchor = anchor
    self.transform = transform
  }

  public typealias Body = Never
}

@frozen
public struct _TraitWritingModifier<Trait: _ViewTraitKey>: ViewModifier {
  public let value: Trait.Value

  @inlinable
  public init(value: Trait.Value) {
    self.value = value
  }

  public typealias Body = Never
}

@frozen
public struct _DelayedPreferenceView<Key: PreferenceKey, Content: View>: View {
  public var transform: (_PreferenceValue<Key>) -> Content

  @inlinable
  public init(transform: @escaping (_PreferenceValue<Key>) -> Content) {
    self.transform = transform
  }

  public typealias Body = Never
}

@frozen
public struct _PreferenceReadingView<Key: PreferenceKey, Content: View>: View {
  public var value: _PreferenceValue<Key>
  public var transform: (Key.Value) -> Content

  @inlinable
  public init(value: _PreferenceValue<Key>, transform: @escaping (Key.Value) -> Content) {
    self.value = value
    self.transform = transform
  }

  public typealias Body = Never
}

@frozen
public struct SubscriptionView<PublisherType: Publisher, Content: View>: View where PublisherType.Failure == Never {
  public var content: Content
  public var publisher: PublisherType
  public var action: (PublisherType.Output) -> Void

  @inlinable
  public init(content: Content, publisher: PublisherType, action: @escaping (PublisherType.Output) -> Void) {
    self.content = content
    self.publisher = publisher
    self.action = action
  }

  public typealias Body = Never
}

/* --- AccessibilityAttachmentModifier --- */

public struct AccessibilityAttachmentModifier: ViewModifier {
  internal var label: String?
  internal var value: String?
  internal var hint: String?
  internal var isHidden: Bool?
  internal var addedTraits: AccessibilityTraits = []
  internal var action: (() -> Void)?
  internal var adjustableAction: ((AccessibilityAdjustmentDirection) -> Void)?

  public init() {}

  public typealias Body = Never
}

extension ModifiedContent where Modifier == AccessibilityAttachmentModifier {
  public func accessibilityLabel(_ label: Text) -> ModifiedContent<Content, AccessibilityAttachmentModifier> {
    var m = modifier; m.label = label._plainString
    return ModifiedContent(content: content, modifier: m)
  }

  public func accessibilityLabel(_ labelKey: LocalizedStringKey) -> ModifiedContent<Content, AccessibilityAttachmentModifier> {
    var m = modifier; m.label = labelKey._resolve()
    return ModifiedContent(content: content, modifier: m)
  }

  public func accessibilityLabel<S: StringProtocol>(_ label: S) -> ModifiedContent<Content, AccessibilityAttachmentModifier> {
    var m = modifier; m.label = String(label)
    return ModifiedContent(content: content, modifier: m)
  }

  public func accessibilityValue(_ valueDescription: Text) -> ModifiedContent<Content, AccessibilityAttachmentModifier> {
    var m = modifier; m.value = valueDescription._plainString
    return ModifiedContent(content: content, modifier: m)
  }

  public func accessibilityValue<S: StringProtocol>(_ valueDescription: S) -> ModifiedContent<Content, AccessibilityAttachmentModifier> {
    var m = modifier; m.value = String(valueDescription)
    return ModifiedContent(content: content, modifier: m)
  }

  public func accessibilityHint(_ hintKey: LocalizedStringKey) -> ModifiedContent<Content, AccessibilityAttachmentModifier> {
    var m = modifier; m.hint = hintKey._resolve()
    return ModifiedContent(content: content, modifier: m)
  }

  public func accessibilityAddTraits(_ traits: AccessibilityTraits) -> ModifiedContent<Content, AccessibilityAttachmentModifier> {
    var m = modifier; m.addedTraits.formUnion(traits)
    return ModifiedContent(content: content, modifier: m)
  }

  public func accessibilityAction(
    _ actionKind: AccessibilityActionKind = .default,
    _ handler: @escaping () -> Void
  ) -> ModifiedContent<Content, AccessibilityAttachmentModifier> {
    _ = actionKind
    var m = modifier; m.action = handler
    return ModifiedContent(content: content, modifier: m)
  }

  public func accessibilityAdjustableAction(
    _ handler: @escaping (AccessibilityAdjustmentDirection) -> Void
  ) -> ModifiedContent<Content, AccessibilityAttachmentModifier> {
    var m = modifier; m.adjustableAction = handler
    return ModifiedContent(content: content, modifier: m)
  }
}

/* --- Internal Dynamic-Wrapper Modifiers for Opaque-Return View Methods --- */

internal struct _SuiTagModifier: ViewModifier {
  internal let kind: Int
  internal let tapCount: Int
  internal let onTap: (() -> Void)?
  internal let onSubmit: (() -> Void)?
  internal let tooltip: String?
  internal let navTitle: String?
  internal let presented: Binding<Bool>?
  internal let modalContent: (() -> AnyView)?
  internal let onDismiss: (() -> Void)?
  internal let taskPriority: TaskPriority?
  internal let taskAction: (@Sendable () async -> Void)?
  internal let glassCornerRadius: CGFloat?
  internal let glassIsCircle: Bool
  internal let buttonStyleApply: ((ButtonRole?, AnyView, Bool) -> AnyView)?

  internal init(
    kind: Int = 0,
    tapCount: Int = 1,
    onTap: (() -> Void)? = nil,
    onSubmit: (() -> Void)? = nil,
    tooltip: String? = nil,
    navTitle: String? = nil,
    presented: Binding<Bool>? = nil,
    modalContent: (() -> AnyView)? = nil,
    onDismiss: (() -> Void)? = nil,
    taskPriority: TaskPriority? = nil,
    taskAction: (@Sendable () async -> Void)? = nil,
    glassCornerRadius: CGFloat? = nil,
    glassIsCircle: Bool = false,
    buttonStyleApply: ((ButtonRole?, AnyView, Bool) -> AnyView)? = nil
  ) {
    self.kind = kind
    self.tapCount = tapCount
    self.onTap = onTap
    self.onSubmit = onSubmit
    self.tooltip = tooltip
    self.navTitle = navTitle
    self.presented = presented
    self.modalContent = modalContent
    self.onDismiss = onDismiss
    self.taskPriority = taskPriority
    self.taskAction = taskAction
    self.glassCornerRadius = glassCornerRadius
    self.glassIsCircle = glassIsCircle
    self.buttonStyleApply = buttonStyleApply
  }

  internal typealias Body = Never
}

/* --- Gestures --- */

public protocol Gesture<Value> {
  associatedtype Value
  static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Self.Value>
  associatedtype Body: Gesture
  var body: Self.Body { get }
}

extension Gesture {
  public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Self.Value> {
    return _GestureOutputs()
  }

  public func onEnded(_ action: @escaping (Self.Value) -> Void) -> _EndedGesture<Self> {
    return _EndedGesture(gesture: self, action: action)
  }

  public func updating<State>(
    _ state: GestureState<State>,
    body: @escaping (Self.Value, inout State, inout Transaction) -> Void
  ) -> GestureStateGesture<Self, State> {
    return GestureStateGesture(base: self, state: state, body: body)
  }

  public func sequenced<Other: Gesture>(before other: Other) -> SequenceGesture<Self, Other> {
    return SequenceGesture(self, other)
  }

  public func exclusively<Other: Gesture>(before other: Other) -> ExclusiveGesture<Self, Other> {
    return ExclusiveGesture(self, other)
  }
}

extension Gesture where Value: Equatable {
  public func onChanged(_ action: @escaping (Self.Value) -> Void) -> _ChangedGesture<Self> {
    return _ChangedGesture(gesture: self, action: action)
  }
}

extension Gesture where Body == Never {
  public var body: Never { fatalError("Primitive Gesture.body should never be called") }
}

extension Never: Gesture {
  public typealias Value = Never
}

public struct TapGesture: Gesture {
  public var count: Int
  public init(count: Int = 1) { self.count = count }
  public typealias Value = Void
  public typealias Body = Never
}

public struct LongPressGesture: Gesture {
  public var minimumDuration: Double
  public var maximumDistance: CGFloat

  public init(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10) {
    self.minimumDuration = minimumDuration
    self.maximumDistance = maximumDistance
  }

  public typealias Value = Bool
  public typealias Body = Never
}

public struct DragGesture: Gesture {
  public struct Value: Equatable {
    public var time: Date
    public var location: CGPoint
    public var startLocation: CGPoint
    public var translation: CGSize {
      return CGSize(width: location.x - startLocation.x, height: location.y - startLocation.y)
    }
    public var predictedEndLocation: CGPoint
    public var predictedEndTranslation: CGSize {
      return CGSize(width: predictedEndLocation.x - startLocation.x, height: predictedEndLocation.y - startLocation.y)
    }

    public init(
      time: Date = Date(),
      location: CGPoint = CGPoint(x: 0, y: 0),
      startLocation: CGPoint = CGPoint(x: 0, y: 0),
      predictedEndLocation: CGPoint = CGPoint(x: 0, y: 0)
    ) {
      self.time = time
      self.location = location
      self.startLocation = startLocation
      self.predictedEndLocation = predictedEndLocation
    }

    public static func == (lhs: DragGesture.Value, rhs: DragGesture.Value) -> Bool {
      return lhs.location.x == rhs.location.x && lhs.location.y == rhs.location.y &&
        lhs.startLocation.x == rhs.startLocation.x && lhs.startLocation.y == rhs.startLocation.y
    }
  }

  public var minimumDistance: CGFloat
  public var coordinateSpace: CoordinateSpace

  public init(minimumDistance: CGFloat = 10, coordinateSpace: CoordinateSpace = .local) {
    self.minimumDistance = minimumDistance
    self.coordinateSpace = coordinateSpace
  }

  public typealias Body = Never
  public var body: Never { fatalError("DragGesture.body") }
}

public struct _ChangedGesture<G: Gesture>: Gesture {
  internal var gesture: G
  internal var action: (G.Value) -> Void
  public typealias Value = G.Value
  public typealias Body = Never
  public var body: Never { fatalError("_ChangedGesture.body") }
}

public struct _EndedGesture<G: Gesture>: Gesture {
  internal var gesture: G
  internal var action: (G.Value) -> Void
  public typealias Value = G.Value
  public typealias Body = Never
  public var body: Never { fatalError("_EndedGesture.body") }
}

@frozen
public struct SequenceGesture<First: Gesture, Second: Gesture>: Gesture {
  @frozen
  public enum Value {
    case first(First.Value)
    case second(First.Value, Second.Value?)
  }

  public var first: First
  public var second: Second

  @inlinable
  public init(_ first: First, _ second: Second) {
    self.first = first
    self.second = second
  }

  public typealias Body = Never
  public var body: Never { fatalError("SequenceGesture.body") }
}

extension SequenceGesture.Value: Equatable where First.Value: Equatable, Second.Value: Equatable {}

@frozen
public struct ExclusiveGesture<First: Gesture, Second: Gesture>: Gesture {
  @frozen
  public enum Value {
    case first(First.Value)
    case second(Second.Value)
  }

  public var first: First
  public var second: Second

  @inlinable
  public init(_ first: First, _ second: Second) {
    self.first = first
    self.second = second
  }

  public typealias Body = Never
  public var body: Never { fatalError("ExclusiveGesture.body") }
}

@frozen
public struct GestureStateGesture<Base: Gesture, State>: Gesture {
  public var base: Base
  public var state: GestureState<State>
  public var body: (Base.Value, inout State, inout Transaction) -> Void

  @inlinable
  public init(
    base: Base,
    state: GestureState<State>,
    body: @escaping (Base.Value, inout State, inout Transaction) -> Void
  ) {
    self.base = base
    self.state = state
    self.body = body
  }

  public typealias Value = Base.Value
  public typealias Body = Never
}

/* --- View Extension Modifiers (Exact ABI Return Types) --- */

extension View {
  @inlinable
  public func modifier<T>(_ modifier: T) -> ModifiedContent<Self, T> {
    return ModifiedContent(content: self, modifier: modifier)
  }

  /* -- 22 @inlinable exact-underlying-type modifiers -- */

  @inlinable
  public func frame(
    width: CGFloat? = nil,
    height: CGFloat? = nil,
    alignment: Alignment = .center
  ) -> some View {
    return modifier(_FrameLayout(width: width, height: height, alignment: alignment))
  }

  @inlinable
  public func frame(
    minWidth: CGFloat? = nil,
    idealWidth: CGFloat? = nil,
    maxWidth: CGFloat? = nil,
    minHeight: CGFloat? = nil,
    idealHeight: CGFloat? = nil,
    maxHeight: CGFloat? = nil,
    alignment: Alignment = .center
  ) -> some View {
    return modifier(_FlexFrameLayout(
      minWidth: minWidth, idealWidth: idealWidth, maxWidth: maxWidth,
      minHeight: minHeight, idealHeight: idealHeight, maxHeight: maxHeight,
      alignment: alignment
    ))
  }

  @inlinable
  public func padding(_ insets: EdgeInsets) -> some View {
    return modifier(_PaddingLayout(insets: insets))
  }

  @inlinable
  public func padding(_ edges: Edge.Set = .all, _ length: CGFloat? = nil) -> some View {
    let insets = length.map { EdgeInsets(_all: $0) }
    return modifier(_PaddingLayout(edges: edges, insets: insets))
  }

  @inlinable
  public func padding(_ length: CGFloat) -> some View {
    return padding(.all, length)
  }

  @inlinable
  public func fixedSize(horizontal: Bool, vertical: Bool) -> some View {
    return modifier(_FixedSizeLayout(horizontal: horizontal, vertical: vertical))
  }

  @inlinable
  public func fixedSize() -> some View {
    return fixedSize(horizontal: true, vertical: true)
  }

  @inlinable
  public func background<S: ShapeStyle>(
    _ style: S,
    ignoresSafeAreaEdges edges: Edge.Set = .all
  ) -> some View {
    return modifier(_BackgroundStyleModifier(style: style, ignoresSafeAreaEdges: edges))
  }

  @inlinable
  @_disfavoredOverload
  public func background<Background: View>(
    _ background: Background,
    alignment: Alignment = .center
  ) -> some View {
    return modifier(_BackgroundModifier(background: background, alignment: alignment))
  }

  @inlinable
  public func background<V: View>(
    alignment: Alignment = .center,
    @ViewBuilder content: () -> V
  ) -> some View {
    return modifier(_BackgroundModifier(background: content(), alignment: alignment))
  }

  @inlinable
  public func background<S: ShapeStyle, T: InsettableShape>(
    _ style: S,
    in shape: T,
    fillStyle: FillStyle = FillStyle()
  ) -> some View {
    return modifier(_InsettableBackgroundShapeModifier(style: style, shape: shape, fillStyle: fillStyle))
  }

  @inlinable
  public func overlay<V: View>(
    alignment: Alignment = .center,
    @ViewBuilder content: () -> V
  ) -> some View {
    return modifier(_OverlayModifier(overlay: content(), alignment: alignment))
  }

  @inlinable
  @_disfavoredOverload
  public func overlay<Overlay: View>(
    _ overlay: Overlay,
    alignment: Alignment = .center
  ) -> some View {
    return modifier(_OverlayModifier(overlay: overlay, alignment: alignment))
  }

  @inlinable
  public func foregroundStyle<S: ShapeStyle>(_ style: S) -> some View {
    return modifier(_ForegroundStyleModifier(style: style))
  }

  @inlinable
  public func foregroundColor(_ color: Color?) -> some View {
    return environment(\.foregroundColor, color)
  }

  @inlinable
  public func font(_ font: Font?) -> some View {
    return environment(\.font, font)
  }

  @inlinable
  public func lineLimit(_ number: Int?) -> some View {
    return environment(\.lineLimit, number)
  }

  @inlinable
  public func disabled(_ disabled: Bool) -> some View {
    return modifier(_EnvironmentKeyTransformModifier(
      keyPath: \.isEnabled,
      transform: { $0 = $0 && !disabled }
    ))
  }

  @inlinable
  public func environment<V>(
    _ keyPath: WritableKeyPath<EnvironmentValues, V>,
    _ value: V
  ) -> some View {
    return modifier(_EnvironmentKeyWritingModifier(keyPath: keyPath, value: value))
  }

  @inlinable
  public func environmentObject<T: ObservableObject>(_ object: T) -> some View {
    return environment(T.environmentStore, object)
  }

  @inlinable
  public func tint<S: ShapeStyle>(_ tint: S?) -> some View {
    return environment(\.tint, tint.map(AnyShapeStyle.init))
  }

  @inlinable
  public func clipShape<S: Shape>(_ shape: S, style: FillStyle = FillStyle()) -> some View {
    return modifier(_ClipEffect(shape: shape, style: style))
  }

  @inlinable
  public func clipped(antialiased: Bool = false) -> some View {
    return clipShape(Rectangle(), style: FillStyle(antialiased: antialiased))
  }

  @inlinable
  public func cornerRadius(_ radius: CGFloat, antialiased: Bool = true) -> some View {
    return clipShape(RoundedRectangle(cornerRadius: radius), style: FillStyle(antialiased: antialiased))
  }

  @inlinable
  public func opacity(_ opacity: Double) -> some View {
    return modifier(_OpacityEffect(opacity: opacity))
  }

  @inlinable
  public func hidden() -> some View {
    return modifier(_HiddenModifier())
  }

  @inlinable
  public func offset(_ offset: CGSize) -> some View {
    return modifier(_OffsetEffect(offset: offset))
  }

  @inlinable
  public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some View {
    return offset(CGSize(width: x, height: y))
  }

  @inlinable
  public func scaleEffect(_ scale: CGSize, anchor: UnitPoint = .center) -> some View {
    return modifier(_ScaleEffect(scale: scale, anchor: anchor))
  }

  @inlinable
  public func scaleEffect(_ s: CGFloat, anchor: UnitPoint = .center) -> some View {
    return scaleEffect(CGSize(width: s, height: s), anchor: anchor)
  }

  @inlinable
  public func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> some View {
    return modifier(_RotationEffect(angle: angle, anchor: anchor))
  }

  @inlinable
  public func shadow(color: Color = Color(white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some View {
    return modifier(_ShadowEffect(color: color, radius: radius, offset: CGSize(width: x, height: y)))
  }

  @inlinable
  public func allowsHitTesting(_ enabled: Bool) -> some View {
    return modifier(_AllowsHitTestingModifier(allowsHitTesting: enabled))
  }

  @inlinable
  public func contentShape<S: Shape>(_ shape: S, eoFill: Bool = false) -> some View {
    return modifier(_ContentShapeModifier(shape: shape, eoFill: eoFill))
  }

  @inlinable
  public func contentShape<S: Shape>(_ kind: ContentShapeKinds, _ shape: S, eoFill: Bool = false) -> some View {
    return modifier(_ContentShapeKindModifier(shape: shape, eoFill: eoFill, kind: kind))
  }

  @inlinable
  public func id<ID: Hashable>(_ id: ID) -> some View {
    return IDView(self, id: id)
  }

  @inlinable
  public func transition(_ t: AnyTransition) -> some View {
    return modifier(_TraitWritingModifier<TransitionTraitKey>(value: t))
  }

  @inlinable
  public func zIndex(_ value: Double) -> some View {
    return modifier(_TraitWritingModifier<ZIndexTraitKey>(value: value))
  }

  @inlinable
  public func layoutPriority(_ value: Double) -> some View {
    return modifier(_TraitWritingModifier<LayoutPriorityTraitKey>(value: value))
  }

  @inlinable
  public func onAppear(perform action: (() -> Void)? = nil) -> some View {
    return modifier(_AppearanceActionModifier(appear: action, disappear: nil))
  }

  @inlinable
  public func onDisappear(perform action: (() -> Void)? = nil) -> some View {
    return modifier(_AppearanceActionModifier(appear: nil, disappear: action))
  }

  @inlinable
  public func onChange<V: Equatable>(of value: V, perform action: @escaping (_ newValue: V) -> Void) -> some View {
    return modifier(_ValueActionModifier(value: value, action: action))
  }

  @inlinable
  public func animation<V: Equatable>(_ animation: Animation?, value: V) -> some View {
    return modifier(_AnimationModifier(animation: animation, value: value))
  }

  @inlinable
  public func onReceive<P: Publisher>(
    _ publisher: P,
    perform action: @escaping (P.Output) -> Void
  ) -> some View where P.Failure == Never {
    return SubscriptionView(content: self, publisher: publisher, action: action)
  }

  @inlinable
  public func onHover(perform action: @escaping (Bool) -> Void) -> some View {
    return modifier(_HoverRegionModifier(action))
  }

  @inlinable
  public func preferredColorScheme(_ colorScheme: ColorScheme?) -> some View {
    return modifier(_PreferenceWritingModifier<PreferredColorSchemeKey>(value: colorScheme))
  }

  @inlinable
  public func ignoresSafeArea(_ regions: SafeAreaRegions = .all, edges: Edge.Set = .all) -> some View {
    return modifier(_SafeAreaRegionsIgnoringLayout(regions: regions, edges: edges))
  }

  @inlinable
  public func aspectRatio(_ aspectRatio: CGFloat? = nil, contentMode: ContentMode) -> some View {
    return modifier(_AspectRatioLayout(aspectRatio: aspectRatio, contentMode: contentMode))
  }

  /* -- Accessibility Concrete-Return Modifiers -- */

  public func accessibilityLabel(_ labelKey: LocalizedStringKey) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
    var m = AccessibilityAttachmentModifier(); m.label = labelKey._resolve()
    return ModifiedContent(content: self, modifier: m)
  }

  public func accessibilityLabel(_ label: Text) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
    var m = AccessibilityAttachmentModifier(); m.label = label._plainString
    return ModifiedContent(content: self, modifier: m)
  }

  public func accessibilityLabel<S: StringProtocol>(_ label: S) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
    var m = AccessibilityAttachmentModifier(); m.label = String(label)
    return ModifiedContent(content: self, modifier: m)
  }

  public func accessibilityValue(_ valueDescription: Text) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
    var m = AccessibilityAttachmentModifier(); m.value = valueDescription._plainString
    return ModifiedContent(content: self, modifier: m)
  }

  public func accessibilityValue<S: StringProtocol>(_ valueDescription: S) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
    var m = AccessibilityAttachmentModifier(); m.value = String(valueDescription)
    return ModifiedContent(content: self, modifier: m)
  }

  public func accessibilityHidden(_ hidden: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
    var m = AccessibilityAttachmentModifier(); m.isHidden = hidden
    return ModifiedContent(content: self, modifier: m)
  }

  public func accessibilityAddTraits(_ traits: AccessibilityTraits) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
    var m = AccessibilityAttachmentModifier(); m.addedTraits = traits
    return ModifiedContent(content: self, modifier: m)
  }

  /* -- Opaque-Return (QOMQ) View Modifiers -- */

  public func buttonStyle<S: ButtonStyle>(_ style: S) -> some View {
    return modifier(_SuiTagModifier(kind: 1, buttonStyleApply: { role, label, isPressed in
      AnyView(style.makeBody(configuration: ButtonStyleConfiguration(role: role, label: label, isPressed: isPressed)))
    }))
  }

  public func buttonStyle<S: PrimitiveButtonStyle>(_ style: S) -> some View {
    _ = style
    return modifier(_SuiTagModifier(kind: 2, buttonStyleApply: nil))
  }

  public func toggleStyle<S: ToggleStyle>(_ style: S) -> some View {
    _ = style
    return modifier(_SuiTagModifier(kind: 3))
  }

  public func textFieldStyle<S: TextFieldStyle>(_ style: S) -> some View {
    _ = style
    return modifier(_SuiTagModifier(kind: 4))
  }

  public func labelStyle<S: LabelStyle>(_ style: S) -> some View {
    _ = style
    return modifier(_SuiTagModifier(kind: 5))
  }

  public func progressViewStyle<S: ProgressViewStyle>(_ style: S) -> some View {
    _ = style
    return modifier(_SuiTagModifier(kind: 6))
  }

  public func navigationViewStyle<S: NavigationViewStyle>(_ style: S) -> some View {
    _ = style
    return modifier(_SuiTagModifier(kind: 7))
  }

  public func labelsHidden() -> some View {
    return environment(\.labelsHidden, true)
  }

  public func textSelection<S: TextSelectability>(_ selectability: S) -> some View {
    _ = selectability
    return modifier(_SuiTagModifier(kind: 8))
  }

  public func monospacedDigit() -> some View {
    return modifier(_SuiTagModifier(kind: 9))
  }

  public func navigationTitle(_ title: Text) -> some View {
    return modifier(_SuiTagModifier(kind: 10, navTitle: title._plainString))
  }

  public func navigationBarTitleDisplayMode(_ displayMode: NavigationBarItem.TitleDisplayMode) -> some View {
    _ = displayMode
    return modifier(_SuiTagModifier(kind: 11))
  }

  public func keyboardType(_ type: UIKeyboardType) -> some View {
    _ = type
    return modifier(_SuiTagModifier(kind: 12))
  }

  public func keyboardShortcut(_ shortcut: KeyboardShortcut) -> some View {
    _ = shortcut
    return modifier(_SuiTagModifier(kind: 13))
  }

  public func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View {
    return keyboardShortcut(KeyboardShortcut(key, modifiers: modifiers))
  }

  public func disableAutocorrection(_ disable: Bool?) -> some View {
    _ = disable
    return modifier(_SuiTagModifier(kind: 14))
  }

  public func textInputAutocapitalization(_ autocapitalization: TextInputAutocapitalization?) -> some View {
    _ = autocapitalization
    return modifier(_SuiTagModifier(kind: 15))
  }

  public func scrollIndicators(_ visibility: ScrollIndicatorVisibility, axes: Axis.Set = [.vertical, .horizontal]) -> some View {
    _ = (visibility, axes)
    return modifier(_SuiTagModifier(kind: 16))
  }

  public func accessibilityElement(children behavior: AccessibilityChildBehavior = .ignore) -> some View {
    _ = behavior
    return modifier(_SuiTagModifier(kind: 17))
  }

  public func help(_ textKey: LocalizedStringKey) -> some View {
    return modifier(_SuiTagModifier(kind: 18, tooltip: textKey._resolve()))
  }

  public func help(_ text: Text) -> some View {
    return modifier(_SuiTagModifier(kind: 18, tooltip: text._plainString))
  }

  public func help<S: StringProtocol>(_ text: S) -> some View {
    return modifier(_SuiTagModifier(kind: 18, tooltip: String(text)))
  }

  public func onTapGesture(count: Int = 1, perform action: @escaping () -> Void) -> some View {
    return modifier(_SuiTagModifier(kind: 19, tapCount: count, onTap: action))
  }

  public func gesture<T: Gesture>(_ gesture: T, including mask: GestureMask = .all) -> some View {
    _ = (gesture, mask)
    return modifier(_SuiTagModifier(kind: 20))
  }

  public func highPriorityGesture<T: Gesture>(_ gesture: T, including mask: GestureMask = .all) -> some View {
    _ = (gesture, mask)
    return modifier(_SuiTagModifier(kind: 21))
  }

  public func simultaneousGesture<T: Gesture>(_ gesture: T, including mask: GestureMask = .all) -> some View {
    _ = (gesture, mask)
    return modifier(_SuiTagModifier(kind: 22))
  }

  public func contextMenu<MenuItems: View>(@ViewBuilder menuItems: () -> MenuItems) -> some View {
    _ = menuItems()
    return modifier(_SuiTagModifier(kind: 23))
  }

  public func focused(_ condition: FocusState<Bool>.Binding) -> some View {
    _ = condition
    return modifier(_SuiTagModifier(kind: 24))
  }

  public func onSubmit(of triggers: SubmitTriggers = .text, _ action: @escaping () -> Void) -> some View {
    _ = triggers
    return modifier(_SuiTagModifier(kind: 25, onSubmit: action))
  }

  public func onDrag(_ data: @escaping () -> NSItemProvider) -> some View {
    _ = data
    return modifier(_SuiTagModifier(kind: 26))
  }

  public func onDrop(of supportedContentTypes: [UTType], delegate: DropDelegate) -> some View {
    _ = (supportedContentTypes, delegate)
    return modifier(_SuiTagModifier(kind: 27))
  }

  public func toolbar<Content: ToolbarContent>(@ToolbarContentBuilder content: () -> Content) -> some View {
    _ = content()
    return modifier(_SuiTagModifier(kind: 28))
  }

  public func sheet<Content: View>(
    isPresented: Binding<Bool>,
    onDismiss: (() -> Void)? = nil,
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    return modifier(_SuiTagModifier(
      kind: 29,
      presented: isPresented,
      modalContent: { AnyView(content()) },
      onDismiss: onDismiss
    ))
  }

  public func popover<Content: View>(
    isPresented: Binding<Bool>,
    attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
    arrowEdge: Edge = .top,
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    _ = (attachmentAnchor, arrowEdge)
    return modifier(_SuiTagModifier(
      kind: 30,
      presented: isPresented,
      modalContent: { AnyView(content()) }
    ))
  }

  public func popover<Item: Identifiable, Content: View>(
    item: Binding<Item?>,
    attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
    arrowEdge: Edge = .top,
    @ViewBuilder content: @escaping (Item) -> Content
  ) -> some View {
    _ = (attachmentAnchor, arrowEdge)
    let isPres = Binding<Bool>(
      get: { item.wrappedValue != nil },
      set: { if !$0 { item.wrappedValue = nil } }
    )
    return modifier(_SuiTagModifier(
      kind: 31,
      presented: isPres,
      modalContent: { item.wrappedValue.map { AnyView(content($0)) } ?? AnyView(EmptyView()) }
    ))
  }

  public func popover<Content: View>(
    isPresented: Binding<Bool>,
    attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    return popover(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: .top, content: content)
  }

  public func popover<Item: Identifiable, Content: View>(
    item: Binding<Item?>,
    attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
    @ViewBuilder content: @escaping (Item) -> Content
  ) -> some View {
    return popover(item: item, attachmentAnchor: attachmentAnchor, arrowEdge: .top, content: content)
  }

  public func popoverCore<Content: View>(
    isPresented: Binding<Bool>,
    attachmentAnchor: PopoverAttachmentAnchor,
    arrowEdges: Edge.Set?,
    isDetachable: Bool,
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    _ = (attachmentAnchor, arrowEdges, isDetachable)
    return modifier(_SuiTagModifier(
      kind: 32,
      presented: isPresented,
      modalContent: { AnyView(content()) }
    ))
  }

  public func popoverCore<Item: Identifiable, Content: View>(
    item: Binding<Item?>,
    attachmentAnchor: PopoverAttachmentAnchor,
    arrowEdges: Edge.Set?,
    @ViewBuilder content: @escaping (Item) -> Content
  ) -> some View {
    _ = (attachmentAnchor, arrowEdges)
    let isPres = Binding<Bool>(
      get: { item.wrappedValue != nil },
      set: { if !$0 { item.wrappedValue = nil } }
    )
    return modifier(_SuiTagModifier(
      kind: 33,
      presented: isPres,
      modalContent: { item.wrappedValue.map { AnyView(content($0)) } ?? AnyView(EmptyView()) }
    ))
  }

  public func alert<A: View, M: View>(
    _ titleKey: LocalizedStringKey,
    isPresented: Binding<Bool>,
    @ViewBuilder actions: () -> A,
    @ViewBuilder message: () -> M
  ) -> some View {
    _ = (titleKey, isPresented, actions(), message())
    return modifier(_SuiTagModifier(kind: 34))
  }

  public func confirmationDialog<A: View>(
    _ titleKey: LocalizedStringKey,
    isPresented: Binding<Bool>,
    @ViewBuilder actions: () -> A
  ) -> some View {
    _ = (titleKey, isPresented, actions())
    return modifier(_SuiTagModifier(kind: 35))
  }

  public func task(priority: TaskPriority = .userInitiated, _ action: @escaping @Sendable () async -> Void) -> some View {
    return modifier(_SuiTagModifier(kind: 43, taskPriority: priority, taskAction: action))
  }

  public func onContinuousHover(
    coordinateSpace: CoordinateSpace = .local,
    perform action: @escaping (HoverPhase) -> Void
  ) -> some View {
    _ = (coordinateSpace, action)
    return modifier(_SuiTagModifier(kind: 36))
  }

  public func scrollBounceBehavior(
    _ behavior: ScrollBounceBehavior,
    axes: Axis.Set = [.vertical]
  ) -> some View {
    _ = (behavior, axes)
    return modifier(_SuiTagModifier(kind: 37))
  }

  public func scrollEdgeEffectHidden(_ hidden: Bool = true, for edges: Edge.Set = .all) -> some View {
    _ = (hidden, edges)
    return modifier(_SuiTagModifier(kind: 38))
  }

  public func presentationSizing<S: PresentationSizing>(_ sizing: S) -> some View {
    _ = sizing
    return modifier(_SuiTagModifier(kind: 39))
  }

  public func presentationCompactAdaptation(_ adaptation: PresentationAdaptation) -> some View {
    _ = adaptation
    return modifier(_SuiTagModifier(kind: 40))
  }

  public func glassEffect<S: Shape>(_ glass: Glass = .regular, in shape: S) -> some View {
    _ = glass
    let desc = (shape as? any _SuiShapeInfo)?._suiShapeDescriptor
      ?? _SuiShapeDescriptor(cornerRadius: 16, isCircle: false, strokeWidth: 0)
    return modifier(_SuiTagModifier(
      kind: 41,
      glassCornerRadius: desc.cornerRadius,
      glassIsCircle: desc.isCircle
    ))
  }

  public func glassEffectTransition(_ transition: GlassEffectTransition) -> some View {
    _ = transition
    return modifier(_SuiTagModifier(kind: 42))
  }
}

/* --- App, Scene, SceneBuilder, WindowGroup, Settings, Commands, MenuBarExtra --- */

public protocol Scene {
  associatedtype Body: Scene
  @SceneBuilder var body: Self.Body { get }
  static func _makeScene(scene: _GraphValue<Self>, inputs: _SceneInputs) -> _SceneOutputs
}

extension Scene {
  public static func _makeScene(scene: _GraphValue<Self>, inputs: _SceneInputs) -> _SceneOutputs {
    return _SceneOutputs()
  }
}

extension Scene where Body == Never {
  public var body: Never { fatalError("Primitive Scene.body should never be called") }
}

extension Never: Scene {}

@resultBuilder
public struct SceneBuilder {
  public static func buildBlock<Content: Scene>(_ content: Content) -> Content {
    return content
  }

  public static func buildBlock<C0: Scene, C1: Scene>(_ c0: C0, _ c1: C1) -> _SuiTupleScene<C0, C1> {
    return _SuiTupleScene(first: c0, second: c1)
  }
}

public struct _SuiTupleScene<S0: Scene, S1: Scene>: Scene {
  internal let first: S0
  internal let second: S1
  public typealias Body = Never
}

public protocol Commands {
  associatedtype Body: Commands
  var body: Self.Body { get }
  static func _makeCommands(content: _GraphValue<Self>, inputs: _CommandsInputs) -> _CommandsOutputs
  func _resolve(into resolved: inout _ResolvedCommands)
}

extension Commands {
  public static func _makeCommands(content: _GraphValue<Self>, inputs: _CommandsInputs) -> _CommandsOutputs {
    return _CommandsOutputs()
  }
  public func _resolve(into resolved: inout _ResolvedCommands) {}
}

extension Commands where Body == Never {
  public var body: Never { fatalError("Primitive Commands.body should never be called") }
}

extension Never: Commands {}

public struct EmptyCommands: Commands {
  public init() {}
  public typealias Body = Never
}

public struct CommandGroupPlacement {
  public static let appInfo = CommandGroupPlacement()
  public static let newItem = CommandGroupPlacement()
  public static let pasteboard = CommandGroupPlacement()
  public static let undoRedo = CommandGroupPlacement()
  public static let help = CommandGroupPlacement()
  public init() {}
}

public struct CommandGroup<Content: View>: Commands {
  internal let content: Content
  public init(replacing placement: CommandGroupPlacement, @ViewBuilder addition: () -> Content) {
    _ = placement
    self.content = addition()
  }
  public init(after placement: CommandGroupPlacement, @ViewBuilder addition: () -> Content) {
    _ = placement
    self.content = addition()
  }
  public init(before placement: CommandGroupPlacement, @ViewBuilder addition: () -> Content) {
    _ = placement
    self.content = addition()
  }
  public typealias Body = Never
}

public struct CommandMenu<Content: View>: Commands {
  internal let title: String
  internal let content: Content
  public init(_ nameKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
    self.title = nameKey._resolve()
    self.content = content()
  }
  public typealias Body = Never
}

public struct WindowGroup<Content: View>: Scene {
  internal let title: String
  internal let content: () -> Content

  public init(@ViewBuilder content: @escaping () -> Content) {
    self.title = ""
    self.content = content
  }

  public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: @escaping () -> Content) {
    self.title = titleKey._resolve()
    self.content = content
  }

  public init<S: StringProtocol>(_ title: S, @ViewBuilder content: @escaping () -> Content) {
    self.title = String(title)
    self.content = content
  }

  public typealias Body = Never
}

public struct Settings<Content: View>: Scene {
  internal let content: () -> Content

  public init(@ViewBuilder content: @escaping () -> Content) {
    self.content = content
  }

  public typealias Body = Never
}

public struct MenuBarExtra<Label: View, Content: View>: Scene {
  internal let label: () -> Label
  internal let content: () -> Content

  public init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder label: @escaping () -> Label) {
    self.content = content
    self.label = label
  }

  public typealias Body = Never
}

extension Scene {
  public func commands<Content: Commands>(@ViewBuilder content: () -> Content) -> some Scene {
    _ = content()
    return self
  }

  public func defaultSize(width: CGFloat, height: CGFloat) -> some Scene {
    _ = (width, height)
    return self
  }
}

public protocol App {
  associatedtype Body: Scene
  @SceneBuilder var body: Self.Body { get }
  init()
}

extension App {
  public static func main() {
    let app = Self()
    _suiLaunchScene(app.body)
  }
}
