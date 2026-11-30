/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room SwiftUI.framework View protocol, ViewBuilder, structural views,
 * Layout protocol & containers (VStack/HStack/ZStack/LazyVStack/LazyVGrid/
 * ScrollView/GeometryReader), Text, Image, Label, and interactive controls.
 */

import Combine
import CoreGraphics
import Foundation
@_exported import KidoSwiftUIShim
@_implementationOnly import KidoSwiftUIHelpers

/* --- Core View Protocol & Result Builder --- */

public protocol View {
  static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs
  static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs
  static func _viewListCount(inputs: _ViewListCountInputs) -> Int?
  associatedtype Body: View
  @ViewBuilder var body: Self.Body { get }
}

extension View {
  public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
    return _ViewOutputs()
  }

  public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
    return _ViewListOutputs()
  }

  public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? {
    return 1
  }
}

extension View where Body == Never {
  public var body: Never {
    fatalError("Primitive View.body should never be called")
  }
}

extension Never: View {
  public typealias Body = Never
  public var body: Never { fatalError("Never.body should never be called") }
}

extension Optional: View where Wrapped: View {
  public var body: some View {
    fatalError("Optional<View> is expanded directly by the rendering engine")
  }
}

@resultBuilder
public struct ViewBuilder {
  public static func buildBlock() -> EmptyView { return EmptyView() }

  public static func buildBlock<Content: View>(_ content: Content) -> Content {
    return content
  }

  public static func buildBlock<C0: View, C1: View>(_ c0: C0, _ c1: C1) -> TupleView<(C0, C1)> {
    return TupleView((c0, c1))
  }

  public static func buildBlock<C0: View, C1: View, C2: View>(
    _ c0: C0, _ c1: C1, _ c2: C2
  ) -> TupleView<(C0, C1, C2)> {
    return TupleView((c0, c1, c2))
  }

  public static func buildBlock<C0: View, C1: View, C2: View, C3: View>(
    _ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3
  ) -> TupleView<(C0, C1, C2, C3)> {
    return TupleView((c0, c1, c2, c3))
  }

  public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View>(
    _ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4
  ) -> TupleView<(C0, C1, C2, C3, C4)> {
    return TupleView((c0, c1, c2, c3, c4))
  }

  public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View, C5: View>(
    _ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5
  ) -> TupleView<(C0, C1, C2, C3, C4, C5)> {
    return TupleView((c0, c1, c2, c3, c4, c5))
  }

  public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View, C5: View, C6: View>(
    _ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6
  ) -> TupleView<(C0, C1, C2, C3, C4, C5, C6)> {
    return TupleView((c0, c1, c2, c3, c4, c5, c6))
  }

  public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View, C5: View, C6: View, C7: View>(
    _ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7
  ) -> TupleView<(C0, C1, C2, C3, C4, C5, C6, C7)> {
    return TupleView((c0, c1, c2, c3, c4, c5, c6, c7))
  }

  public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View, C5: View, C6: View, C7: View, C8: View>(
    _ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8
  ) -> TupleView<(C0, C1, C2, C3, C4, C5, C6, C7, C8)> {
    return TupleView((c0, c1, c2, c3, c4, c5, c6, c7, c8))
  }

  public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View, C5: View, C6: View, C7: View, C8: View, C9: View>(
    _ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8, _ c9: C9
  ) -> TupleView<(C0, C1, C2, C3, C4, C5, C6, C7, C8, C9)> {
    return TupleView((c0, c1, c2, c3, c4, c5, c6, c7, c8, c9))
  }

  public static func buildOptional<Content: View>(_ content: Content?) -> Content? {
    return content
  }

  public static func buildEither<TrueContent: View, FalseContent: View>(
    first: TrueContent
  ) -> _ConditionalContent<TrueContent, FalseContent> {
    return _ConditionalContent(storage: .trueContent(first))
  }

  public static func buildEither<TrueContent: View, FalseContent: View>(
    second: FalseContent
  ) -> _ConditionalContent<TrueContent, FalseContent> {
    return _ConditionalContent(storage: .falseContent(second))
  }

  public static func buildLimitedAvailability<Content: View>(_ content: Content) -> AnyView {
    return AnyView(content)
  }

  public static func buildArray<Content: View>(_ components: [Content]) -> _SuiArrayView<Content> {
    return _SuiArrayView(items: components)
  }
}

public struct _SuiArrayView<Content: View>: View {
  internal let items: [Content]
  public typealias Body = Never
}

/* --- Structural Views: EmptyView, TupleView, _ConditionalContent, AnyView, Group, IDView --- */

@frozen
public struct EmptyView: View {
  @inlinable public init() {}
  public typealias Body = Never
}

@frozen
public struct TupleView<T>: View {
  public var value: T

  public init(_ value: T) {
    self.value = value
  }

  public typealias Body = Never
}

@frozen
public struct _ConditionalContent<TrueContent, FalseContent> {
  @frozen
  public enum Storage {
    case trueContent(TrueContent)
    case falseContent(FalseContent)
  }

  public let storage: _ConditionalContent<TrueContent, FalseContent>.Storage
}

extension _ConditionalContent: View where TrueContent: View, FalseContent: View {
  public init(storage: _ConditionalContent<TrueContent, FalseContent>.Storage) {
    self.storage = storage
  }

  public typealias Body = Never
}

@usableFromInline
internal class AnyViewStorageBase {
  internal func _buildNode(in ctx: _SuiEvalContext) -> _SuiNode {
    return .empty
  }
}

internal final class _AnyViewStorage<V: View>: AnyViewStorageBase {
  internal let view: V
  internal init(_ view: V) { self.view = view }
  internal override func _buildNode(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(view, in: ctx)
  }
}

@frozen
public struct AnyView: View {
  @usableFromInline
  internal var storage: AnyViewStorageBase

  public init<V: View>(_ view: V) {
    if let existing = view as? AnyView {
      self.storage = existing.storage
    } else {
      self.storage = _AnyViewStorage(view)
    }
  }

  public typealias Body = Never
}

@frozen
public struct Group<Content> {
  @usableFromInline
  internal var content: Content

  @inlinable
  public init(@ViewBuilder content: () -> Content) where Content: View {
    self.content = content()
  }
}

extension Group: View where Content: View {
  public typealias Body = Never
}

@frozen
public struct IDView<Content: View, ID: Hashable>: View {
  @usableFromInline
  internal var content: Content

  @usableFromInline
  internal var id: ID

  @inlinable
  public init(_ content: Content, id: ID) {
    self.content = content
    self.id = id
  }

  public typealias Body = Never
}

/* --- _VariadicView & Layout Protocol --- */

public protocol _VariadicView_Root {
  static var _viewListOptions: Int { get }
}

extension _VariadicView_Root {
  public static var _viewListOptions: Int { return 0 }
}

public protocol _VariadicView_ViewRoot: _VariadicView_Root {
  static func _makeView(
    root: _GraphValue<Self>,
    inputs: _ViewInputs,
    body: (_Graph, _ViewInputs) -> _ViewListOutputs
  ) -> _ViewOutputs
  static func _makeViewList(
    root: _GraphValue<Self>,
    inputs: _ViewListInputs,
    body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs
  ) -> _ViewListOutputs
  static func _viewListCount(
    inputs: _ViewListCountInputs,
    body: (_ViewListCountInputs) -> Int?
  ) -> Int?
  associatedtype Body: View
  @ViewBuilder func body(children: _VariadicView.Children) -> Self.Body
}

extension _VariadicView_ViewRoot {
  public static func _makeView(
    root: _GraphValue<Self>,
    inputs: _ViewInputs,
    body: (_Graph, _ViewInputs) -> _ViewListOutputs
  ) -> _ViewOutputs {
    return _ViewOutputs()
  }

  public static func _makeViewList(
    root: _GraphValue<Self>,
    inputs: _ViewListInputs,
    body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs
  ) -> _ViewListOutputs {
    return _ViewListOutputs()
  }

  public static func _viewListCount(
    inputs: _ViewListCountInputs,
    body: (_ViewListCountInputs) -> Int?
  ) -> Int? {
    return 1
  }
}

public enum _VariadicView {
  public struct Children {}

  @frozen
  public struct Tree<Root: _VariadicView_Root, Content> {
    public var root: Root
    public var content: Content

    public init(_ root: Root, @ViewBuilder content: () -> Content) {
      self.root = root
      self.content = content()
    }
  }
}

extension _VariadicView.Tree: View where Root: _VariadicView_ViewRoot, Content: View {
  public typealias Body = Never
}

/* --- Custom Layout Protocol --- */

public struct LayoutProperties: Sendable {
  public var stackOrientation: Axis?
  public init() { self.stackOrientation = nil }
}

public struct ViewSpacing: Sendable {
  public static let zero = ViewSpacing()
  internal var _spacing: CGFloat = 8
  public init() {}
  public func distance(to next: ViewSpacing, along axis: Axis) -> CGFloat {
    _ = (next, axis)
    return _spacing
  }
}

public struct LayoutSubview {
  internal let _measure: (ProposedViewSize) -> CGSize
  internal let _place: (CGPoint, UnitPoint, ProposedViewSize) -> Void

  internal init(
    measure: @escaping (ProposedViewSize) -> CGSize,
    place: @escaping (CGPoint, UnitPoint, ProposedViewSize) -> Void
  ) {
    self._measure = measure
    self._place = place
  }

  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
    return _measure(proposal)
  }

  public func place(at position: CGPoint, anchor: UnitPoint = .topLeading, proposal: ProposedViewSize) {
    _place(position, anchor, proposal)
  }
}

public struct LayoutSubviews: RandomAccessCollection {
  internal let _items: [LayoutSubview]

  internal init(_ items: [LayoutSubview]) {
    self._items = items
  }

  public var startIndex: Int { return 0 }
  public var endIndex: Int { return _items.count }
  public subscript(index: Int) -> LayoutSubview { return _items[index] }
}

public protocol Layout: Sendable, Animatable {
  static var layoutProperties: LayoutProperties { get }
  associatedtype Cache = Void
  typealias Subviews = LayoutSubviews
  func makeCache(subviews: Self.Subviews) -> Self.Cache
  func updateCache(_ cache: inout Self.Cache, subviews: Self.Subviews)
  func spacing(subviews: Self.Subviews, cache: inout Self.Cache) -> ViewSpacing
  func sizeThatFits(proposal: ProposedViewSize, subviews: Self.Subviews, cache: inout Self.Cache) -> CGSize
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Self.Subviews, cache: inout Self.Cache)
  func explicitAlignment(
    of guide: HorizontalAlignment,
    in bounds: CGRect,
    proposal: ProposedViewSize,
    subviews: Self.Subviews,
    cache: inout Self.Cache
  ) -> CGFloat?
  func explicitAlignment(
    of guide: VerticalAlignment,
    in bounds: CGRect,
    proposal: ProposedViewSize,
    subviews: Self.Subviews,
    cache: inout Self.Cache
  ) -> CGFloat?
  static func _makeLayoutView(
    root: _GraphValue<Self>,
    inputs: _ViewInputs,
    body: (_Graph, _ViewInputs) -> _ViewListOutputs
  ) -> _ViewOutputs
}

extension Layout {
  public static var layoutProperties: LayoutProperties { return LayoutProperties() }
  public func updateCache(_ cache: inout Self.Cache, subviews: Self.Subviews) {}
  public func spacing(subviews: Self.Subviews, cache: inout Self.Cache) -> ViewSpacing {
    return ViewSpacing()
  }
  public func explicitAlignment(
    of guide: HorizontalAlignment,
    in bounds: CGRect,
    proposal: ProposedViewSize,
    subviews: Self.Subviews,
    cache: inout Self.Cache
  ) -> CGFloat? { return nil }
  public func explicitAlignment(
    of guide: VerticalAlignment,
    in bounds: CGRect,
    proposal: ProposedViewSize,
    subviews: Self.Subviews,
    cache: inout Self.Cache
  ) -> CGFloat? { return nil }
  public static func _makeLayoutView(
    root: _GraphValue<Self>,
    inputs: _ViewInputs,
    body: (_Graph, _ViewInputs) -> _ViewListOutputs
  ) -> _ViewOutputs { return _ViewOutputs() }

  public func callAsFunction<V: View>(@ViewBuilder _ content: () -> V) -> some View {
    return _VariadicView.Tree(_LayoutRoot(self), content: content)
  }
}

extension Layout where Cache == Void {
  public func makeCache(subviews: Self.Subviews) -> Void { return () }
}

@frozen
public struct _LayoutRoot<L: Layout>: _VariadicView_Root, _VariadicView_ViewRoot {
  @usableFromInline
  internal var layout: L

  public init(_ layout: L) {
    self.layout = layout
  }

  public typealias Body = Never
  public func body(children: _VariadicView.Children) -> Never {
    fatalError("_LayoutRoot evaluated by layout engine")
  }
}

/* --- Stacks, Lazy Stacks, Grids, Spacer, Divider, ScrollView, GeometryReader --- */

@frozen
public struct _VStackLayout: _VariadicView_ViewRoot {
  public var alignment: HorizontalAlignment
  public var spacing: CGFloat?

  @inlinable
  public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil) {
    self.alignment = alignment
    self.spacing = spacing
  }

  public typealias Body = Never
  public func body(children: _VariadicView.Children) -> Never {
    fatalError("_VStackLayout evaluated by layout engine")
  }
}

@frozen
public struct _HStackLayout: _VariadicView_ViewRoot {
  public var alignment: VerticalAlignment
  public var spacing: CGFloat?

  @inlinable
  public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil) {
    self.alignment = alignment
    self.spacing = spacing
  }

  public typealias Body = Never
  public func body(children: _VariadicView.Children) -> Never {
    fatalError("_HStackLayout evaluated by layout engine")
  }
}

@frozen
public struct _ZStackLayout: _VariadicView_ViewRoot, Animatable {
  public var alignment: Alignment

  @inlinable
  public init(alignment: Alignment = .center) {
    self.alignment = alignment
  }

  public typealias Body = Never
  public func body(children: _VariadicView.Children) -> Never {
    fatalError("_ZStackLayout evaluated by layout engine")
  }
}

@frozen
public struct VStack<Content: View>: View {
  @usableFromInline
  internal var _tree: _VariadicView.Tree<_VStackLayout, Content>

  public init(
    alignment: HorizontalAlignment = .center,
    spacing: CGFloat? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self._tree = _VariadicView.Tree(_VStackLayout(alignment: alignment, spacing: spacing), content: content)
  }

  public typealias Body = Never
}

@frozen
public struct HStack<Content: View>: View {
  @usableFromInline
  internal var _tree: _VariadicView.Tree<_HStackLayout, Content>

  public init(
    alignment: VerticalAlignment = .center,
    spacing: CGFloat? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self._tree = _VariadicView.Tree(_HStackLayout(alignment: alignment, spacing: spacing), content: content)
  }

  public typealias Body = Never
}

@frozen
public struct ZStack<Content: View>: View {
  @usableFromInline
  internal var _tree: _VariadicView.Tree<_ZStackLayout, Content>

  @inlinable
  public init(
    alignment: Alignment = .center,
    @ViewBuilder content: () -> Content
  ) {
    self._tree = _VariadicView.Tree(_ZStackLayout(alignment: alignment), content: content)
  }

  public typealias Body = Never
}

public struct LazyVStack<Content: View>: View {
  internal var alignment: HorizontalAlignment
  internal var spacing: CGFloat?
  internal var pinnedViews: PinnedScrollableViews
  internal var content: Content

  public init(
    alignment: HorizontalAlignment = .center,
    spacing: CGFloat? = nil,
    pinnedViews: PinnedScrollableViews = .init(),
    @ViewBuilder content: () -> Content
  ) {
    self.alignment = alignment
    self.spacing = spacing
    self.pinnedViews = pinnedViews
    self.content = content()
  }

  public typealias Body = Never
}

public struct LazyHStack<Content: View>: View {
  internal var alignment: VerticalAlignment
  internal var spacing: CGFloat?
  internal var pinnedViews: PinnedScrollableViews
  internal var content: Content

  public init(
    alignment: VerticalAlignment = .center,
    spacing: CGFloat? = nil,
    pinnedViews: PinnedScrollableViews = .init(),
    @ViewBuilder content: () -> Content
  ) {
    self.alignment = alignment
    self.spacing = spacing
    self.pinnedViews = pinnedViews
    self.content = content()
  }

  public typealias Body = Never
}

public struct GridItem {
  public enum Size {
    case fixed(CGFloat)
    case flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity)
    case adaptive(minimum: CGFloat, maximum: CGFloat = .infinity)
  }

  public var size: GridItem.Size
  public var spacing: CGFloat?
  public var alignment: Alignment?

  public init(_ size: GridItem.Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) {
    self.size = size
    self.spacing = spacing
    self.alignment = alignment
  }
}

public struct LazyVGrid<Content: View>: View {
  internal var columns: [GridItem]
  internal var alignment: HorizontalAlignment
  internal var spacing: CGFloat?
  internal var pinnedViews: PinnedScrollableViews
  internal var content: Content

  public init(
    columns: [GridItem],
    alignment: HorizontalAlignment = .center,
    spacing: CGFloat? = nil,
    pinnedViews: PinnedScrollableViews = .init(),
    @ViewBuilder content: () -> Content
  ) {
    self.columns = columns
    self.alignment = alignment
    self.spacing = spacing
    self.pinnedViews = pinnedViews
    self.content = content()
  }

  public typealias Body = Never
}

public struct LazyHGrid<Content: View>: View {
  internal var rows: [GridItem]
  internal var alignment: VerticalAlignment
  internal var spacing: CGFloat?
  internal var pinnedViews: PinnedScrollableViews
  internal var content: Content

  public init(
    rows: [GridItem],
    alignment: VerticalAlignment = .center,
    spacing: CGFloat? = nil,
    pinnedViews: PinnedScrollableViews = .init(),
    @ViewBuilder content: () -> Content
  ) {
    self.rows = rows
    self.alignment = alignment
    self.spacing = spacing
    self.pinnedViews = pinnedViews
    self.content = content()
  }

  public typealias Body = Never
}

@frozen
public struct Spacer: View {
  public var minLength: CGFloat?

  @inlinable
  public init(minLength: CGFloat? = nil) {
    self.minLength = minLength
  }

  public typealias Body = Never
}

public struct Divider: View {
  public init() {}
  public typealias Body = Never
}

public struct ScrollView<Content: View>: View {
  public var content: Content
  public var axes: Axis.Set
  public var showsIndicators: Bool

  public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> Content) {
    self.axes = axes
    self.showsIndicators = showsIndicators
    self.content = content()
  }

  public typealias Body = Never
}

public struct ScrollViewProxy {
  internal let _onScroll: (AnyHashable, UnitPoint?) -> Void

  internal init(onScroll: @escaping (AnyHashable, UnitPoint?) -> Void = { _, _ in }) {
    self._onScroll = onScroll
  }

  public func scrollTo<ID: Hashable>(_ id: ID, anchor: UnitPoint? = nil) {
    _onScroll(AnyHashable(id), anchor)
  }
}

@frozen
public struct ScrollViewReader<Content: View>: View {
  public var content: (ScrollViewProxy) -> Content

  @inlinable
  public init(@ViewBuilder content: @escaping (ScrollViewProxy) -> Content) {
    self.content = content
  }

  public var body: some View {
    return content(ScrollViewProxy())
  }
}

public struct GeometryProxy {
  public let size: CGSize
  public let safeAreaInsets: EdgeInsets
  internal let _globalOrigin: CGPoint

  internal init(size: CGSize, safeAreaInsets: EdgeInsets = EdgeInsets(), globalOrigin: CGPoint = CGPoint(x: 0, y: 0)) {
    self.size = size
    self.safeAreaInsets = safeAreaInsets
    self._globalOrigin = globalOrigin
  }

  public func frame(in coordinateSpace: CoordinateSpace) -> CGRect {
    switch coordinateSpace {
    case .local:
      return CGRect(origin: CGPoint(x: 0, y: 0), size: size)
    case .global, .named:
      return CGRect(origin: _globalOrigin, size: size)
    }
  }

  public subscript<T>(anchor: Anchor<T>) -> T {
    return anchor._resolve(relativeTo: _globalOrigin)
  }
}

@frozen
public struct GeometryReader<Content: View>: View {
  public var content: (GeometryProxy) -> Content

  public init(@ViewBuilder content: @escaping (GeometryProxy) -> Content) {
    self.content = content
  }

  public typealias Body = Never
}

/* --- ForEach --- */

public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content> {
  public var data: Data
  public var content: (Data.Element) -> Content
  internal var _idProvider: (Data.Element) -> ID

  internal init(_data: Data, idProvider: @escaping (Data.Element) -> ID, content: @escaping (Data.Element) -> Content) {
    self.data = _data
    self._idProvider = idProvider
    self.content = content
  }
}

extension ForEach: View where Content: View {
  public typealias Body = Never
}

extension ForEach where Content: View {
  public init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    @ViewBuilder content: @escaping (Data.Element) -> Content
  ) {
    self.data = data
    self._idProvider = { $0[keyPath: id] }
    self.content = content
  }
}

extension ForEach where Data.Element: Identifiable, ID == Data.Element.ID, Content: View {
  public init(
    _ data: Data,
    @ViewBuilder content: @escaping (Data.Element) -> Content
  ) {
    self.data = data
    self._idProvider = { $0.id }
    self.content = content
  }
}

extension ForEach where Data == Range<Int>, ID == Int, Content: View {
  public init(_ data: Range<Int>, @ViewBuilder content: @escaping (Int) -> Content) {
    self.data = data
    self._idProvider = { $0 }
    self.content = content
  }
}

extension ForEach where Data.Element: Identifiable, ID == Data.Element.ID {
  public static func create(
    _ data: Data,
    content: @escaping (Data.Element) -> Content
  ) -> ForEach<Data, ID, Content> {
    return ForEach(_data: data, idProvider: { $0.id }, content: content)
  }
}

extension ForEach {
  public static func create(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    content: @escaping (Data.Element) -> Content
  ) -> ForEach<Data, ID, Content> {
    return ForEach(_data: data, idProvider: { $0[keyPath: id] }, content: content)
  }
}

/* --- LocalizedStringKey & _FormatSpecifiable --- */

public protocol _FormatSpecifiable: Equatable {
  associatedtype _Arg: CVarArg
  var _arg: Self._Arg { get }
  var _specifier: String { get }
}

extension Int: _FormatSpecifiable {
  public var _arg: Int64 { return Int64(self) }
  public var _specifier: String { return "%lld" }
}

extension UInt: _FormatSpecifiable {
  public var _arg: UInt64 { return UInt64(self) }
  public var _specifier: String { return "%llu" }
}

extension Double: _FormatSpecifiable {
  public var _arg: Double { return self }
  public var _specifier: String { return "%lf" }
}

extension Float: _FormatSpecifiable {
  public var _arg: Float { return self }
  public var _specifier: String { return "%f" }
}

@frozen
public struct LocalizedStringKey: Equatable, ExpressibleByStringInterpolation {
  internal var key: String
  internal var hasFormatting: Bool = false
  private var arguments: [LocalizedStringKey.FormatArgument]

  @usableFromInline
  internal struct FormatArgument: Equatable {
    internal let rendered: String
    internal init(_ rendered: String) { self.rendered = rendered }
  }

  public struct StringInterpolation: StringInterpolationProtocol {
    internal var _key: String = ""
    internal var _hasFormatting: Bool = false
    internal var _args: [FormatArgument] = []

    public init(literalCapacity: Int, interpolationCount: Int) {
      _key.reserveCapacity(literalCapacity + interpolationCount * 4)
      _args.reserveCapacity(interpolationCount)
    }

    public mutating func appendLiteral(_ literal: String) {
      if literal.contains("%") {
        _hasFormatting = true
        for ch in literal {
          if ch == "%" { _key.append("%%") }
          else { _key.append(ch) }
        }
      } else {
        _key.append(literal)
      }
    }

    public mutating func appendInterpolation(_ string: String) {
      _hasFormatting = true
      _key.append("%@")
      _args.append(FormatArgument(string))
    }

    public mutating func appendInterpolation<T: _FormatSpecifiable>(_ value: T, specifier: String) {
      _hasFormatting = true
      _key.append(specifier)
      _args.append(FormatArgument(String(describing: value)))
    }

    public mutating func appendInterpolation<T>(_ value: T) {
      _hasFormatting = true
      _key.append("%@")
      _args.append(FormatArgument(String(describing: value)))
    }
  }

  public init(_ value: String) {
    self.key = value
    self.hasFormatting = false
    self.arguments = []
  }

  public init(stringLiteral value: String) {
    self.key = value
    self.hasFormatting = false
    self.arguments = []
  }

  public init(stringInterpolation: LocalizedStringKey.StringInterpolation) {
    self.key = stringInterpolation._key
    self.hasFormatting = stringInterpolation._hasFormatting
    self.arguments = stringInterpolation._args
  }

  internal func _resolve(tableName: String? = nil, bundle: _SuiBundle? = nil) -> String {
    let ptr = kido_sui_localized_copy_utf8(bundle, key, tableName)
    let localized = String(cString: ptr)
    kido_sui_free_utf8(ptr)
    if !hasFormatting {
      return localized
    }
    var out = ""
    var argIdx = 0
    var i = localized.startIndex
    while i < localized.endIndex {
      let ch = localized[i]
      if ch == "%" {
        let next = localized.index(after: i)
        if next < localized.endIndex {
          if localized[next] == "%" {
            out.append("%")
            i = localized.index(after: next)
            continue
          }
          var j = next
          // Optional positional argument index: [1-9][0-9]*$
          var posArg: Int? = nil
          let digitStart = j
          while j < localized.endIndex && localized[j] >= "0" && localized[j] <= "9" {
            j = localized.index(after: j)
          }
          if j > digitStart && j < localized.endIndex && localized[j] == "$" {
            if let num = Int(localized[digitStart..<j]), num >= 1 {
              posArg = num - 1
            }
            j = localized.index(after: j)
          } else {
            j = next
          }
          // Optional flags: - + # 0 (exclude space to avoid swallowing literal "100% done")
          while j < localized.endIndex && "-+#0".contains(localized[j]) {
            j = localized.index(after: j)
          }
          // Optional width
          while j < localized.endIndex && localized[j] >= "0" && localized[j] <= "9" {
            j = localized.index(after: j)
          }
          // Optional precision
          if j < localized.endIndex && localized[j] == "." {
            j = localized.index(after: j)
            while j < localized.endIndex && localized[j] >= "0" && localized[j] <= "9" {
              j = localized.index(after: j)
            }
          }
          // Optional length modifiers: hh, h, ll, l, q, j, z, t, L
          if j < localized.endIndex {
            let c = localized[j]
            if c == "h" || c == "l" {
              j = localized.index(after: j)
              if j < localized.endIndex && localized[j] == c {
                j = localized.index(after: j)
              }
            } else if "qjztL".contains(c) {
              j = localized.index(after: j)
            }
          }
          // Conversion specifier
          if j < localized.endIndex && "diouxXfFeEgGaAcsp@".contains(localized[j]) {
            let resolvedIdx: Int
            if let p = posArg {
              resolvedIdx = p
            } else {
              resolvedIdx = argIdx
              argIdx += 1
            }
            if resolvedIdx >= 0 && resolvedIdx < arguments.count {
              out.append(arguments[resolvedIdx].rendered)
            }
            i = localized.index(after: j)
            continue
          }
        }
      }
      out.append(ch)
      i = localized.index(after: i)
    }
    return out
  }
}

/* --- Text (Exact @frozen 32B ABI Layout) --- */

@usableFromInline
internal class AnyTextStorage: Equatable, @unchecked Sendable {
  internal let text: String
  internal init(_ text: String) { self.text = text }
  @usableFromInline
  internal static func == (lhs: AnyTextStorage, rhs: AnyTextStorage) -> Bool {
    return lhs.text == rhs.text
  }
}

@usableFromInline
internal class AnyTextModifier: Equatable, @unchecked Sendable {
  internal let tag: Int
  internal init(_ tag: Int = 0) { self.tag = tag }
  @usableFromInline
  internal static func == (lhs: AnyTextModifier, rhs: AnyTextModifier) -> Bool {
    return lhs.tag == rhs.tag
  }
}

@frozen
public struct Text: Equatable, Sendable, View {
  @usableFromInline
  @frozen
  internal enum Storage: Equatable, @unchecked Sendable {
    case verbatim(String)
    case anyTextStorage(AnyTextStorage)
  }

  @usableFromInline
  @frozen
  internal enum Modifier: Equatable, @unchecked Sendable {
    case color(Color?)
    case font(Font?)
    case italic
    case weight(Font.Weight?)
    case kerning(CGFloat)
    case tracking(CGFloat)
    case baseline(CGFloat)
    case rounded
    case anyTextModifier(AnyTextModifier)
  }

  public enum TruncationMode: Equatable, Hashable, Sendable {
    case head
    case tail
    case middle
  }

  @usableFromInline
  internal var storage: Text.Storage

  @usableFromInline
  internal var modifiers: [Text.Modifier] = []

  @inlinable
  public init(verbatim content: String) {
    self.storage = .verbatim(content)
    self.modifiers = []
  }

  public init<S: StringProtocol>(_ content: S) {
    self.storage = .verbatim(String(content))
    self.modifiers = []
  }

  public init(
    _ key: LocalizedStringKey,
    tableName: String? = nil,
    bundle: _SuiBundle? = nil,
    comment: StaticString? = nil
  ) {
    _ = comment
    self.storage = .verbatim(key._resolve(tableName: tableName, bundle: bundle))
    self.modifiers = []
  }

  internal var _plainString: String {
    switch storage {
    case .verbatim(let s): return s
    case .anyTextStorage(let box): return box.text
    }
  }

  internal var _resolvedFont: Font? {
    var f: Font? = nil
    var w: Font.Weight? = nil
    for m in modifiers {
      switch m {
      case .font(let fn): f = fn
      case .weight(let wt): w = wt
      default: break
      }
    }
    if let wt = w {
      return (f ?? .body).weight(wt)
    }
    return f
  }

  internal var _resolvedColor: Color? {
    var c: Color? = nil
    for m in modifiers {
      if case .color(let col) = m { c = col }
    }
    return c
  }

  public func foregroundColor(_ color: Color?) -> Text {
    var copy = self
    copy.modifiers.append(.color(color))
    return copy
  }

  public func font(_ font: Font?) -> Text {
    var copy = self
    copy.modifiers.append(.font(font))
    return copy
  }

  public func fontWeight(_ weight: Font.Weight?) -> Text {
    var copy = self
    copy.modifiers.append(.weight(weight))
    return copy
  }

  public func bold() -> Text { return fontWeight(.bold) }

  public func italic() -> Text {
    var copy = self
    copy.modifiers.append(.italic)
    return copy
  }

  public func tracking(_ tracking: CGFloat) -> Text {
    var copy = self
    copy.modifiers.append(.tracking(tracking))
    return copy
  }

  public func kerning(_ kerning: CGFloat) -> Text {
    var copy = self
    copy.modifiers.append(.kerning(kerning))
    return copy
  }

  public func monospacedDigit() -> Text {
    var copy = self
    copy.modifiers.append(.anyTextModifier(AnyTextModifier(1)))
    return copy
  }

  public static func + (lhs: Text, rhs: Text) -> Text {
    var res = Text(verbatim: lhs._plainString + rhs._plainString)
    res.modifiers = lhs.modifiers + rhs.modifiers
    return res
  }

  public typealias Body = Never
}

/* --- Image (Exact @frozen 8B ABI Layout) --- */

@usableFromInline
internal class AnyImageProviderBox: @unchecked Sendable {
  internal let systemName: String?
  internal let assetName: String?
  internal let nativeImage: AnyObject?
  internal let resizable: Bool

  internal init(
    systemName: String? = nil,
    assetName: String? = nil,
    nativeImage: AnyObject? = nil,
    resizable: Bool = false
  ) {
    self.systemName = systemName
    self.assetName = assetName
    self.nativeImage = nativeImage
    self.resizable = resizable
  }
}

@frozen
public struct Image: Equatable, Sendable, View {
  @usableFromInline
  internal var provider: AnyImageProviderBox

  public enum ResizingMode: Hashable, Sendable {
    case tile
    case stretch
  }

  public enum Interpolation: Hashable, Sendable {
    case none
    case low
    case medium
    case high
  }

  public enum Scale: Hashable, Sendable {
    case small
    case medium
    case large
  }

  internal init(_box: AnyImageProviderBox) {
    self.provider = _box
  }

  public init(_ name: String, bundle: _SuiBundle? = nil) {
    _ = bundle
    self.provider = AnyImageProviderBox(assetName: name)
  }

  public init(systemName: String) {
    self.provider = AnyImageProviderBox(systemName: systemName)
  }

  public init(nsImage: NSImage) {
    self.provider = AnyImageProviderBox(nativeImage: nsImage)
  }

  public init(uiImage: UIImage) {
    self.provider = AnyImageProviderBox(nativeImage: uiImage)
  }

  public func resizable(
    capInsets: EdgeInsets = EdgeInsets(),
    resizingMode: Image.ResizingMode = .stretch
  ) -> Image {
    _ = (capInsets, resizingMode)
    return Image(_box: AnyImageProviderBox(
      systemName: provider.systemName,
      assetName: provider.assetName,
      nativeImage: provider.nativeImage,
      resizable: true
    ))
  }

  public func interpolation(_ interpolation: Image.Interpolation) -> Image {
    _ = interpolation
    return self
  }

  public static func == (lhs: Image, rhs: Image) -> Bool {
    return lhs.provider.systemName == rhs.provider.systemName &&
      lhs.provider.assetName == rhs.provider.assetName &&
      lhs.provider.resizable == rhs.provider.resizable
  }

  public typealias Body = Never
}

/* --- Label & LabelStyle --- */

public struct Label<Title: View, Icon: View>: View {
  internal var title: Title
  internal var icon: Icon

  public init(@ViewBuilder title: () -> Title, @ViewBuilder icon: () -> Icon) {
    self.title = title()
    self.icon = icon()
  }

  public var body: some View {
    HStack(alignment: .center, spacing: 6) {
      icon
      title
    }
  }
}

extension Label where Title == Text, Icon == Image {
  public init(_ titleKey: LocalizedStringKey, systemImage name: String) {
    self.title = Text(titleKey)
    self.icon = Image(systemName: name)
  }

  public init<S: StringProtocol>(_ title: S, systemImage name: String) {
    self.title = Text(title)
    self.icon = Image(systemName: name)
  }
}

public struct LabelStyleConfiguration {
  public struct Title: View {
    internal let _view: AnyView
    public typealias Body = Never
  }
  public struct Icon: View {
    internal let _view: AnyView
    public typealias Body = Never
  }
  public var title: LabelStyleConfiguration.Title
  public var icon: LabelStyleConfiguration.Icon
}

public protocol LabelStyle {
  associatedtype Body: View
  @ViewBuilder func makeBody(configuration: Self.Configuration) -> Self.Body
  typealias Configuration = LabelStyleConfiguration
}

public struct TitleAndIconLabelStyle: LabelStyle {
  public init() {}
  public func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 6) {
      configuration.icon
      configuration.title
    }
  }
}

/* --- Button & ButtonStyles --- */

public struct ButtonStyleConfiguration {
  public struct Label: View {
    internal let _content: AnyView
    internal init(_ content: AnyView) { self._content = content }
    public typealias Body = Never
  }

  public let role: ButtonRole?
  public let label: ButtonStyleConfiguration.Label
  public let isPressed: Bool

  internal init(role: ButtonRole? = nil, label: AnyView, isPressed: Bool = false) {
    self.role = role
    self.label = Label(label)
    self.isPressed = isPressed
  }
}

public protocol ButtonStyle {
  associatedtype Body: View
  @ViewBuilder func makeBody(configuration: Self.Configuration) -> Self.Body
  typealias Configuration = ButtonStyleConfiguration
}

public struct PrimitiveButtonStyleConfiguration {
  public struct Label: View {
    internal let _content: AnyView
    public typealias Body = Never
  }
  public let role: ButtonRole?
  public let label: PrimitiveButtonStyleConfiguration.Label
  internal let _trigger: () -> Void
  public func trigger() { _trigger() }
}

public protocol PrimitiveButtonStyle {
  associatedtype Body: View
  @ViewBuilder func makeBody(configuration: Self.Configuration) -> Self.Body
  typealias Configuration = PrimitiveButtonStyleConfiguration
}

public struct PlainButtonStyle: PrimitiveButtonStyle {
  public init() {}
  public func makeBody(configuration: Configuration) -> some View {
    configuration.label
  }
}

public struct BorderlessButtonStyle: PrimitiveButtonStyle {
  public init() {}
  public func makeBody(configuration: Configuration) -> some View {
    configuration.label
  }
}

public struct BorderedProminentButtonStyle: PrimitiveButtonStyle {
  public init() {}
  public func makeBody(configuration: Configuration) -> some View {
    configuration.label
  }
}

public struct Button<Label: View>: View {
  internal var role: ButtonRole?
  internal var action: () -> Void
  internal var label: Label

  public init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
    self.role = nil
    self.action = action
    self.label = label()
  }

  public init(role: ButtonRole?, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
    self.role = role
    self.action = action
    self.label = label()
  }

  public typealias Body = Never
}

extension Button where Label == Text {
  public init(_ titleKey: LocalizedStringKey, action: @escaping () -> Void) {
    self.role = nil
    self.action = action
    self.label = Text(titleKey)
  }

  public init(_ titleKey: LocalizedStringKey, role: ButtonRole?, action: @escaping () -> Void) {
    self.role = role
    self.action = action
    self.label = Text(titleKey)
  }

  public init<S: StringProtocol>(_ title: S, action: @escaping () -> Void) {
    self.role = nil
    self.action = action
    self.label = Text(title)
  }
}

/* --- Toggle, TextField, SecureField, TextEditor, ColorPicker, Picker, Slider, Stepper, ProgressView --- */

public struct ToggleStyleConfiguration {
  public struct Label: View {
    internal let _content: AnyView
    public typealias Body = Never
  }
  public let label: ToggleStyleConfiguration.Label
  public var isOn: Bool
}

public protocol ToggleStyle {
  associatedtype Body: View
  @ViewBuilder func makeBody(configuration: Self.Configuration) -> Self.Body
  typealias Configuration = ToggleStyleConfiguration
}

public struct SwitchToggleStyle: ToggleStyle {
  public init() {}
  public func makeBody(configuration: Configuration) -> some View {
    configuration.label
  }
}

public struct Toggle<Label: View>: View {
  internal var isOn: Binding<Bool>
  internal var label: Label

  public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {
    self.isOn = isOn
    self.label = label()
  }

  public typealias Body = Never
}

extension Toggle where Label == Text {
  public init(_ titleKey: LocalizedStringKey, isOn: Binding<Bool>) {
    self.isOn = isOn
    self.label = Text(titleKey)
  }

  public init<S: StringProtocol>(_ title: S, isOn: Binding<Bool>) {
    self.isOn = isOn
    self.label = Text(title)
  }
}

public struct _TextFieldStyleLabel: View {
  public typealias Body = Never
}

public protocol TextFieldStyle {
  associatedtype _Body: View
  @ViewBuilder func _body(configuration: TextField<Self._Label>) -> Self._Body
  typealias _Label = _TextFieldStyleLabel
}

public struct PlainTextFieldStyle: TextFieldStyle {
  public init() {}
  public func _body(configuration: TextField<_TextFieldStyleLabel>) -> some View {
    configuration
  }
}

public struct RoundedBorderTextFieldStyle: TextFieldStyle {
  public init() {}
  public func _body(configuration: TextField<_TextFieldStyleLabel>) -> some View {
    configuration
  }
}

public struct TextField<Label: View>: View {
  internal var label: Label
  internal var text: Binding<String>
  internal var onEditingChanged: (Bool) -> Void
  internal var onCommit: () -> Void

  public init(text: Binding<String>, @ViewBuilder label: () -> Label) {
    self.label = label()
    self.text = text
    self.onEditingChanged = { _ in }
    self.onCommit = {}
  }

  public typealias Body = Never
}

extension TextField where Label == Text {
  public init(
    _ titleKey: LocalizedStringKey,
    text: Binding<String>,
    onEditingChanged: @escaping (Bool) -> Void = { _ in },
    onCommit: @escaping () -> Void = {}
  ) {
    self.label = Text(titleKey)
    self.text = text
    self.onEditingChanged = onEditingChanged
    self.onCommit = onCommit
  }

  public init<S: StringProtocol>(
    _ title: S,
    text: Binding<String>,
    onEditingChanged: @escaping (Bool) -> Void = { _ in },
    onCommit: @escaping () -> Void = {}
  ) {
    self.label = Text(title)
    self.text = text
    self.onEditingChanged = onEditingChanged
    self.onCommit = onCommit
  }
}

public struct SecureField<Label: View>: View {
  internal var label: Label
  internal var text: Binding<String>

  public init(_ titleKey: LocalizedStringKey, text: Binding<String>) where Label == Text {
    self.label = Text(titleKey)
    self.text = text
  }

  public typealias Body = Never
}

public struct TextEditor: View {
  internal var text: Binding<String>

  public init(text: Binding<String>) {
    self.text = text
  }

  public typealias Body = Never
}

public struct ColorPicker<Label: View>: View {
  internal var label: Label
  internal var selection: Binding<Color>
  internal var supportsOpacity: Bool

  public init(selection: Binding<Color>, supportsOpacity: Bool = true, @ViewBuilder label: () -> Label) {
    self.label = label()
    self.selection = selection
    self.supportsOpacity = supportsOpacity
  }

  public typealias Body = Never
}

extension ColorPicker where Label == Text {
  public init(_ titleKey: LocalizedStringKey, selection: Binding<Color>, supportsOpacity: Bool = true) {
    self.label = Text(titleKey)
    self.selection = selection
    self.supportsOpacity = supportsOpacity
  }
}

public struct Picker<Label: View, SelectionValue: Hashable, Content: View>: View {
  internal var selection: Binding<SelectionValue>
  internal var label: Label
  internal var content: Content

  public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
    self.selection = selection
    self.content = content()
    self.label = label()
  }

  public typealias Body = Never
}

public struct Slider<Label: View, ValueLabel: View>: View {
  internal var value: Binding<Double>
  internal var bounds: ClosedRange<Double>

  public init<V: BinaryFloatingPoint>(
    value: Binding<V>,
    in bounds: ClosedRange<V> = 0...1
  ) where Label == EmptyView, ValueLabel == EmptyView {
    self.value = Binding<Double>(
      get: { Double(value.wrappedValue) },
      set: { value.wrappedValue = V($0) }
    )
    self.bounds = Double(bounds.lowerBound)...Double(bounds.upperBound)
  }

  public typealias Body = Never
}

public struct Stepper<Label: View>: View {
  internal var label: Label
  internal var onIncrement: (() -> Void)?
  internal var onDecrement: (() -> Void)?

  public init(
    onIncrement: (() -> Void)?,
    onDecrement: (() -> Void)?,
    @ViewBuilder label: () -> Label
  ) {
    self.label = label()
    self.onIncrement = onIncrement
    self.onDecrement = onDecrement
  }

  public typealias Body = Never
}

extension Stepper where Label == Text {
  public init<V: Strideable>(
    _ titleKey: LocalizedStringKey,
    value: Binding<V>,
    in bounds: ClosedRange<V>,
    step: V.Stride = 1,
    onEditingChanged: @escaping (Bool) -> Void = { _ in }
  ) {
    self.label = Text(titleKey)
    self.onIncrement = {
      let next = value.wrappedValue.advanced(by: step)
      if next <= bounds.upperBound {
        onEditingChanged(true)
        value.wrappedValue = next
        onEditingChanged(false)
      }
    }
    self.onDecrement = {
      let prev = value.wrappedValue.advanced(by: -step)
      if prev >= bounds.lowerBound {
        onEditingChanged(true)
        value.wrappedValue = prev
        onEditingChanged(false)
      }
    }
  }
}

public struct ProgressViewStyleConfiguration {
  public let fractionCompleted: Double?
}

public protocol ProgressViewStyle {
  associatedtype Body: View
  @ViewBuilder func makeBody(configuration: Self.Configuration) -> Self.Body
  typealias Configuration = ProgressViewStyleConfiguration
}

public struct LinearProgressViewStyle: ProgressViewStyle {
  public init() {}
  public func makeBody(configuration: Configuration) -> some View {
    Rectangle()
  }
}

public struct ProgressView<Label: View, CurrentValueLabel: View>: View {
  internal var fractionCompleted: Double?
  internal var label: Label
  internal var currentValueLabel: CurrentValueLabel

  public init<V: BinaryFloatingPoint>(
    value: V?,
    total: V = 1.0
  ) where Label == EmptyView, CurrentValueLabel == EmptyView {
    if let v = value, total > 0 {
      self.fractionCompleted = min(1.0, max(0.0, Double(v) / Double(total)))
    } else {
      self.fractionCompleted = nil
    }
    self.label = EmptyView()
    self.currentValueLabel = EmptyView()
  }

  public typealias Body = Never
}

extension ProgressView where CurrentValueLabel == EmptyView {
  public init() where Label == EmptyView {
    self.fractionCompleted = nil
    self.label = EmptyView()
    self.currentValueLabel = EmptyView()
  }
}

/* --- Link, Menu, List, Form, Section, Navigation, Toolbar, TextSelectability --- */

public struct Link<Label: View>: View {
  internal var destination: URL
  internal var label: Label

  public init(destination: URL, @ViewBuilder label: () -> Label) {
    self.destination = destination
    self.label = label()
  }

  public typealias Body = Never
}

public struct Menu<Label: View, Content: View>: View {
  internal var label: Label
  internal var content: Content

  public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
    self.content = content()
    self.label = label()
  }

  public typealias Body = Never
}

public struct List<SelectionValue: Hashable, Content: View>: View {
  internal var content: Content

  public init(@ViewBuilder content: () -> Content) where SelectionValue == Never {
    self.content = content()
  }

  public typealias Body = Never
}

public struct Form<Content: View>: View {
  internal var content: Content

  public init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  public typealias Body = Never
}

public struct Section<Parent, Content, Footer> {
  internal var header: Parent
  internal var content: Content
  internal var footer: Footer

  public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent, @ViewBuilder footer: () -> Footer)
    where Parent: View, Content: View, Footer: View
  {
    self.header = header()
    self.content = content()
    self.footer = footer()
  }
}

extension Section: View where Parent: View, Content: View, Footer: View {
  public typealias Body = Never
}

extension Section where Parent == Text, Content: View, Footer == EmptyView {
  public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
    self.header = Text(titleKey)
    self.content = content()
    self.footer = EmptyView()
  }
}

public struct _NavigationViewStyleConfiguration {}

public protocol NavigationViewStyle {
  associatedtype _Body: View
  @ViewBuilder func _body(configuration: _NavigationViewStyleConfiguration) -> Self._Body
  associatedtype _Body2: View = EmptyView
  @ViewBuilder func _columnBasedBody(configuration: _NavigationViewStyleConfiguration) -> Self._Body2
}

extension NavigationViewStyle where _Body2 == EmptyView {
  public func _columnBasedBody(configuration: _NavigationViewStyleConfiguration) -> EmptyView {
    return EmptyView()
  }
}

public struct StackNavigationViewStyle: NavigationViewStyle {
  public init() {}
  public func _body(configuration: _NavigationViewStyleConfiguration) -> some View {
    EmptyView()
  }
}

public struct NavigationView<Content: View>: View {
  internal var content: Content

  public init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  public typealias Body = Never
}

public struct NavigationPath: Equatable {
  internal var _elements: [AnyHashable] = []

  public var count: Int { return _elements.count }
  public var isEmpty: Bool { return _elements.isEmpty }

  public init() {}

  public init<S: Sequence>(_ elements: S) where S.Element: Hashable {
    self._elements = elements.map { AnyHashable($0) }
  }

  public mutating func append<V: Hashable>(_ value: V) {
    _elements.append(AnyHashable(value))
  }

  public mutating func removeLast(_ k: Int = 1) {
    let n = max(0, min(k, _elements.count))
    if n > 0 { _elements.removeLast(n) }
  }
}

public struct NavigationStack<Data, Root: View>: View {
  internal var root: Root

  public init(@ViewBuilder root: () -> Root) where Data == NavigationPath {
    self.root = root()
  }

  public init(path: Binding<NavigationPath>, @ViewBuilder root: () -> Root) where Data == NavigationPath {
    _ = path
    self.root = root()
  }

  public init(path: Binding<Data>, @ViewBuilder root: () -> Root)
    where Data: MutableCollection, Data: RandomAccessCollection, Data: RangeReplaceableCollection, Data.Element: Hashable
  {
    _ = path
    self.root = root()
  }

  public typealias Body = Never
}

public struct NavigationSplitView<Sidebar: View, Content: View, Detail: View>: View {
  internal var sidebar: Sidebar
  internal var content: Content
  internal var detail: Detail

  public init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) where Content == EmptyView {
    self.sidebar = sidebar()
    self.content = EmptyView()
    self.detail = detail()
  }

  public init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content, @ViewBuilder detail: () -> Detail) {
    self.sidebar = sidebar()
    self.content = content()
    self.detail = detail()
  }

  public typealias Body = Never
}

public protocol ToolbarContent {
  associatedtype Body: ToolbarContent
  var body: Self.Body { get }
  static func _makeToolbar(content: _GraphValue<Self>, inputs: _ToolbarInputs) -> _ToolbarOutputs
  static func _makeContent(content: _GraphValue<Self>, inputs: _GraphInputs, resolved: inout _ToolbarItemList)
}

extension ToolbarContent {
  public static func _makeToolbar(content: _GraphValue<Self>, inputs: _ToolbarInputs) -> _ToolbarOutputs {
    return _ToolbarOutputs()
  }
  public static func _makeContent(content: _GraphValue<Self>, inputs: _GraphInputs, resolved: inout _ToolbarItemList) {}
}

extension ToolbarContent where Body == Never {
  public var body: Never { fatalError("Primitive ToolbarContent.body should never be called") }
}

extension Never: ToolbarContent {}

public struct ToolbarItem<ID, Content: View>: ToolbarContent {
  internal var placement: ToolbarItemPlacement
  internal var content: Content
  public typealias Body = Never
}

extension ToolbarItem where ID == () {
  public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {
    self.placement = placement
    self.content = content()
  }
}

@resultBuilder
public struct ToolbarContentBuilder {
  public static func buildBlock<Content: ToolbarContent>(_ content: Content) -> some ToolbarContent {
    return content
  }
}

public protocol TextSelectability {
  static var allowsSelection: Bool { get }
}

public struct EnabledTextSelectability: TextSelectability {
  public init() {}
  public static var allowsSelection: Bool { return true }
}

extension TextSelectability where Self == EnabledTextSelectability {
  public static var enabled: EnabledTextSelectability { return EnabledTextSelectability() }
}

public struct GlassEffectContainer<Content: View>: View {
  internal var spacing: CGFloat?
  internal var content: Content

  public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
    self.spacing = spacing
    self.content = content()
  }

  public typealias Body = Never
}

/* --- MutableCollection.move(fromOffsets:toOffset:) --- */

extension MutableCollection {
  public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
    let indicesArr = Array(self.indices)
    let count = indicesArr.count
    guard count > 0 else { return }
    var moving: [Element] = []
    var remaining: [Element] = []
    var adjustedDest = destination
    for i in 0..<count {
      let el = self[indicesArr[i]]
      if source.contains(i) {
        moving.append(el)
        if i < destination {
          adjustedDest -= 1
        }
      } else {
        remaining.append(el)
      }
    }
    let clamped = Swift.min(Swift.max(0, adjustedDest), remaining.count)
    remaining.insert(contentsOf: moving, at: clamped)
    for i in 0..<Swift.min(count, remaining.count) {
      self[indicesArr[i]] = remaining[i]
    }
  }
}
