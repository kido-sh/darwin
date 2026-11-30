/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room SwiftUI.framework View evaluation engine, recursive geometry
 * layout solver, NSViewRepresentable / UIViewRepresentable protocols,
 * NSHostingView, NSHostingController, and UIHostingController.
 */

import Combine
import CoreGraphics
import Foundation
@_exported import KidoSwiftUIShim
@_implementationOnly import KidoSwiftUIHelpers

/* --- NSViewRepresentable & NSViewControllerRepresentable --- */

public struct NSViewRepresentableContext<Representable: NSViewRepresentable> {
  public let coordinator: Representable.Coordinator
  public var transaction: Transaction
  public var environment: EnvironmentValues

  internal init(coordinator: Representable.Coordinator, transaction: Transaction, environment: EnvironmentValues) {
    self.coordinator = coordinator
    self.transaction = transaction
    self.environment = environment
  }
}

public protocol NSViewRepresentable: View where Self.Body == Never {
  associatedtype NSViewType: NSView
  func makeNSView(context: Self.Context) -> Self.NSViewType
  func updateNSView(_ nsView: Self.NSViewType, context: Self.Context)
  static func dismantleNSView(_ nsView: Self.NSViewType, coordinator: Self.Coordinator)
  associatedtype Coordinator = Void
  func makeCoordinator() -> Self.Coordinator
  func _identifiedViewTree(in nsView: Self.NSViewType) -> _IdentifiedViewTree
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: Self.NSViewType, context: Self.Context) -> CGSize?
  func _overrideSizeThatFits(_ size: inout CGSize, in proposedSize: _ProposedSize, nsView: Self.NSViewType)
  func _overrideLayoutTraits(_ layoutTraits: inout _LayoutTraits, for nsView: Self.NSViewType)
  static func _modifyBridgedViewInputs(_ inputs: inout _ViewInputs)
  static var _invalidatesSizeOnConstraintChanges: Bool { get }
  static func _layoutOptions(_ provider: Self.NSViewType) -> Self.LayoutOptions
  typealias Context = NSViewRepresentableContext<Self>
  typealias LayoutOptions = _PlatformViewRepresentableLayoutOptions
}

extension NSViewRepresentable {
  public static func dismantleNSView(_ nsView: Self.NSViewType, coordinator: Self.Coordinator) {}
  public func _identifiedViewTree(in nsView: Self.NSViewType) -> _IdentifiedViewTree { return .empty }
  public func sizeThatFits(_ proposal: ProposedViewSize, nsView: Self.NSViewType, context: Self.Context) -> CGSize? { return nil }
  public func _overrideSizeThatFits(_ size: inout CGSize, in proposedSize: _ProposedSize, nsView: Self.NSViewType) {}
  public func _overrideLayoutTraits(_ layoutTraits: inout _LayoutTraits, for nsView: Self.NSViewType) {}
  public static func _modifyBridgedViewInputs(_ inputs: inout _ViewInputs) {}
  public static var _invalidatesSizeOnConstraintChanges: Bool { return true }
  public static func _layoutOptions(_ provider: Self.NSViewType) -> Self.LayoutOptions { return [] }
  public var body: Never { fatalError("NSViewRepresentable.body should never be called") }

  public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
    return _ViewOutputs()
  }

  public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
    return _ViewListOutputs()
  }
}

extension NSViewRepresentable where Coordinator == Void {
  public func makeCoordinator() -> Void { return () }
}

public struct NSViewControllerRepresentableContext<Representable: NSViewControllerRepresentable> {
  public let coordinator: Representable.Coordinator
  public var transaction: Transaction
  public var environment: EnvironmentValues

  internal init(coordinator: Representable.Coordinator, transaction: Transaction, environment: EnvironmentValues) {
    self.coordinator = coordinator
    self.transaction = transaction
    self.environment = environment
  }
}

public protocol NSViewControllerRepresentable: View where Self.Body == Never {
  associatedtype NSViewControllerType: NSViewController
  func makeNSViewController(context: Self.Context) -> Self.NSViewControllerType
  func updateNSViewController(_ nsViewController: Self.NSViewControllerType, context: Self.Context)
  static func dismantleNSViewController(_ nsViewController: Self.NSViewControllerType, coordinator: Self.Coordinator)
  associatedtype Coordinator = Void
  func makeCoordinator() -> Self.Coordinator
  func _identifiedViewTree(in nsViewController: Self.NSViewControllerType) -> _IdentifiedViewTree
  func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: Self.NSViewControllerType, context: Self.Context) -> CGSize?
  static var _invalidatesSizeOnConstraintChanges: Bool { get }
  static func _layoutOptions(_ provider: Self.NSViewControllerType) -> Self.LayoutOptions
  typealias Context = NSViewControllerRepresentableContext<Self>
  typealias LayoutOptions = _PlatformViewRepresentableLayoutOptions
}

extension NSViewControllerRepresentable {
  public static func dismantleNSViewController(_ nsViewController: Self.NSViewControllerType, coordinator: Self.Coordinator) {}
  public func _identifiedViewTree(in nsViewController: Self.NSViewControllerType) -> _IdentifiedViewTree { return .empty }
  public func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: Self.NSViewControllerType, context: Self.Context) -> CGSize? { return nil }
  public static var _invalidatesSizeOnConstraintChanges: Bool { return true }
  public static func _layoutOptions(_ provider: Self.NSViewControllerType) -> Self.LayoutOptions { return [] }
  public var body: Never { fatalError("NSViewControllerRepresentable.body should never be called") }

  public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
    return _ViewOutputs()
  }

  public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
    return _ViewListOutputs()
  }
}

extension NSViewControllerRepresentable where Coordinator == Void {
  public func makeCoordinator() -> Void { return () }
}

/* --- UIViewRepresentable & UIViewControllerRepresentable --- */

public struct UIViewRepresentableContext<Representable: UIViewRepresentable> {
  public let coordinator: Representable.Coordinator
  public var transaction: Transaction
  public var environment: EnvironmentValues

  internal init(coordinator: Representable.Coordinator, transaction: Transaction, environment: EnvironmentValues) {
    self.coordinator = coordinator
    self.transaction = transaction
    self.environment = environment
  }
}

public protocol UIViewRepresentable: View where Self.Body == Never {
  associatedtype UIViewType: UIView
  func makeUIView(context: Self.Context) -> Self.UIViewType
  func updateUIView(_ uiView: Self.UIViewType, context: Self.Context)
  static func dismantleUIView(_ uiView: Self.UIViewType, coordinator: Self.Coordinator)
  associatedtype Coordinator = Void
  func makeCoordinator() -> Self.Coordinator
  func _identifiedViewTree(in uiView: Self.UIViewType) -> _IdentifiedViewTree
  func sizeThatFits(_ proposal: ProposedViewSize, uiView: Self.UIViewType, context: Self.Context) -> CGSize?
  func _overrideSizeThatFits(_ size: inout CGSize, in proposedSize: _ProposedSize, uiView: Self.UIViewType)
  func _overrideLayoutTraits(_ layoutTraits: inout _LayoutTraits, for uiView: Self.UIViewType)
  static func _modifyBridgedViewInputs(_ inputs: inout _ViewInputs)
  static func _layoutOptions(_ provider: Self.UIViewType) -> Self.LayoutOptions
  typealias Context = UIViewRepresentableContext<Self>
  typealias LayoutOptions = _PlatformViewRepresentableLayoutOptions
}

extension UIViewRepresentable {
  public static func dismantleUIView(_ uiView: Self.UIViewType, coordinator: Self.Coordinator) {}
  public func _identifiedViewTree(in uiView: Self.UIViewType) -> _IdentifiedViewTree { return .empty }
  public func sizeThatFits(_ proposal: ProposedViewSize, uiView: Self.UIViewType, context: Self.Context) -> CGSize? { return nil }
  public func _overrideSizeThatFits(_ size: inout CGSize, in proposedSize: _ProposedSize, uiView: Self.UIViewType) {}
  public func _overrideLayoutTraits(_ layoutTraits: inout _LayoutTraits, for uiView: Self.UIViewType) {}
  public static func _modifyBridgedViewInputs(_ inputs: inout _ViewInputs) {}
  public static func _layoutOptions(_ provider: Self.UIViewType) -> Self.LayoutOptions { return [] }
  public var body: Never { fatalError("UIViewRepresentable.body should never be called") }

  public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
    return _ViewOutputs()
  }

  public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
    return _ViewListOutputs()
  }
}

extension UIViewRepresentable where Coordinator == Void {
  public func makeCoordinator() -> Void { return () }
}

public struct UIViewControllerRepresentableContext<Representable: UIViewControllerRepresentable> {
  public let coordinator: Representable.Coordinator
  public var transaction: Transaction
  public var environment: EnvironmentValues

  internal init(coordinator: Representable.Coordinator, transaction: Transaction, environment: EnvironmentValues) {
    self.coordinator = coordinator
    self.transaction = transaction
    self.environment = environment
  }
}

public protocol UIViewControllerRepresentable: View where Self.Body == Never {
  associatedtype UIViewControllerType: UIViewController
  func makeUIViewController(context: Self.Context) -> Self.UIViewControllerType
  func updateUIViewController(_ uiViewController: Self.UIViewControllerType, context: Self.Context)
  static func dismantleUIViewController(_ uiViewController: Self.UIViewControllerType, coordinator: Self.Coordinator)
  associatedtype Coordinator = Void
  func makeCoordinator() -> Self.Coordinator
  func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: Self.UIViewControllerType, context: Self.Context) -> CGSize?
  func _identifiedViewTree(in uiViewController: Self.UIViewControllerType) -> _IdentifiedViewTree
  static func _layoutOptions(_ provider: Self.UIViewControllerType) -> Self.LayoutOptions
  typealias Context = UIViewControllerRepresentableContext<Self>
  typealias LayoutOptions = _PlatformViewRepresentableLayoutOptions
}

extension UIViewControllerRepresentable {
  public static func dismantleUIViewController(_ uiViewController: Self.UIViewControllerType, coordinator: Self.Coordinator) {}
  public func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: Self.UIViewControllerType, context: Self.Context) -> CGSize? { return nil }
  public func _identifiedViewTree(in uiViewController: Self.UIViewControllerType) -> _IdentifiedViewTree { return .empty }
  public static func _layoutOptions(_ provider: Self.UIViewControllerType) -> Self.LayoutOptions { return [] }
  public var body: Never { fatalError("UIViewControllerRepresentable.body should never be called") }

  public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
    return _ViewOutputs()
  }

  public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
    return _ViewListOutputs()
  }
}

extension UIViewControllerRepresentable where Coordinator == Void {
  public func makeCoordinator() -> Void { return () }
}

/* --- Internal Render & Layout IR Tree --- */

internal final class _SuiRepOps {
  internal let key: String
  internal let isUIKit: Bool
  internal let makeView: () -> (view: AnyObject, coordinator: Any)
  internal let updateView: (AnyObject, Any) -> Void
  internal let sizeThatFits: (ProposedViewSize, AnyObject, Any) -> CGSize?
  internal let dismantleView: (AnyObject, Any) -> Void

  internal init(
    key: String,
    isUIKit: Bool,
    makeView: @escaping () -> (view: AnyObject, coordinator: Any),
    updateView: @escaping (AnyObject, Any) -> Void,
    sizeThatFits: @escaping (ProposedViewSize, AnyObject, Any) -> CGSize?,
    dismantleView: @escaping (AnyObject, Any) -> Void
  ) {
    self.key = key
    self.isUIKit = isUIKit
    self.makeView = makeView
    self.updateView = updateView
    self.sizeThatFits = sizeThatFits
    self.dismantleView = dismantleView
  }
}

internal struct _SuiStyleProps {
  internal var opacity: Double = 1.0
  internal var hidden: Bool = false
  internal var clip: Bool = false
  internal var cornerRadius: CGFloat = 0.0
  internal var isCircle: Bool = false
  internal var allowsHitTesting: Bool = true
  internal var backgroundColor: Color? = nil
  internal var borderColor: Color? = nil
  internal var borderWidth: CGFloat = 0.0
}

internal indirect enum _SuiNode {
  case empty
  case group([_SuiNode])
  case text(String, Font, Color, Int?, TextAlignment)
  case color(Color)
  case shape(color: Color, cornerRadius: CGFloat, isCircle: Bool, strokeWidth: CGFloat)
  case image(Image, Color, CGFloat)
  case spacer(CGFloat?)
  case divider
  case button(title: String, fg: Color, action: () -> Void, child: _SuiNode?)
  case toggle(title: String, isOn: Binding<Bool>)
  case textField(placeholder: String, text: Binding<String>)
  case progress(Double?)
  case vstack(HorizontalAlignment, CGFloat, [_SuiNode])
  case hstack(VerticalAlignment, CGFloat, [_SuiNode])
  case zstack(Alignment, [_SuiNode])
  case vgrid([GridItem], HorizontalAlignment, CGFloat, [_SuiNode])
  case scroll(Axis.Set, _SuiNode)
  case geometry((GeometryProxy) -> _SuiNode)
  case customLayout(
    measure: (ProposedViewSize, LayoutSubviews) -> CGSize,
    place: (CGRect, ProposedViewSize, LayoutSubviews) -> Void,
    children: [_SuiNode]
  )
  case fixedFrame(width: CGFloat?, height: CGFloat?, alignment: Alignment, child: _SuiNode)
  case flexFrame(
    minW: CGFloat?, idealW: CGFloat?, maxW: CGFloat?,
    minH: CGFloat?, idealH: CGFloat?, maxH: CGFloat?,
    alignment: Alignment,
    child: _SuiNode
  )
  case padding(EdgeInsets, _SuiNode)
  case styled(_SuiStyleProps, _SuiNode)
  case overlay(base: _SuiNode, overlay: _SuiNode, alignment: Alignment, isBackground: Bool)
  case safeAreaInset(edge: Edge, spacing: CGFloat, inset: _SuiNode, base: _SuiNode)
  case representable(_SuiRepOps)
  case anchorCapture(onRect: (CGRect) -> Void, child: _SuiNode)
  case lifecycle(key: String, onAppear: (() -> Void)?, onDisappear: (() -> Void)?, child: _SuiNode)
  case task(key: String, priority: TaskPriority, action: @Sendable () async -> Void, child: _SuiNode)
}

internal let kSuiMaxDepth: Int = 128

internal protocol _SuiViewEvaluator {
  func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode
}

internal protocol _SuiModifierEvaluator {
  func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode
}

/* --- Internal View Evaluator Conformances --- */

extension EmptyView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode { return .empty }
}

extension AnyView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode { return storage._buildNode(in: ctx) }
}

extension Group: _SuiViewEvaluator where Content: View {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(content, in: ctx)
  }
}

extension IDView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    ctx.pushStable("id.\(type(of: id)):\(String(describing: id))")
    defer { ctx.pop() }
    return _suiEvaluateView(content, in: ctx)
  }
}

extension Optional: _SuiViewEvaluator where Wrapped: View {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    guard let w = self else { return .empty }
    return _suiEvaluateView(w, in: ctx)
  }
}

extension _ConditionalContent: _SuiViewEvaluator where TrueContent: View, FalseContent: View {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    switch storage {
    case .trueContent(let t):
      ctx.push("condT")
      defer { ctx.pop() }
      return _suiEvaluateView(t, in: ctx)
    case .falseContent(let f):
      ctx.push("condF")
      defer { ctx.pop() }
      return _suiEvaluateView(f, in: ctx)
    }
  }
}

extension _SuiArrayView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    var combined: [ObjectIdentifier: _SuiPrefEntry] = [:]
    var nodes: [_SuiNode] = []
    for (idx, v) in items.enumerated() {
      ctx.push("arr_\(idx)")
      let (node, produced) = ctx._evalScoped { _suiEvaluateView(v, in: ctx) }
      _SuiEvalContext._mergePreferences(produced, into: &combined)
      nodes.append(node)
      ctx.pop()
    }
    _SuiEvalContext._mergePreferences(combined, into: &ctx.preferences)
    return .group(nodes)
  }
}

extension TupleView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let mirror = Mirror(reflecting: value)
    if mirror.displayStyle != .tuple {
      if let v = value as? any View {
        return _suiEvalExistential(v, in: ctx)
      }
      return .empty
    }
    var combined: [ObjectIdentifier: _SuiPrefEntry] = [:]
    var nodes: [_SuiNode] = []
    for (idx, child) in mirror.children.enumerated() {
      ctx.push("tup_\(idx)")
      if let v = child.value as? any View {
        let (node, produced) = ctx._evalScoped { _suiEvalExistential(v, in: ctx) }
        _SuiEvalContext._mergePreferences(produced, into: &combined)
        nodes.append(node)
      }
      ctx.pop()
    }
    _SuiEvalContext._mergePreferences(combined, into: &ctx.preferences)
    return .group(nodes)
  }
}

extension ForEach: _SuiViewEvaluator where Content: View {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    var combined: [ObjectIdentifier: _SuiPrefEntry] = [:]
    var nodes: [_SuiNode] = []
    for el in data {
      let idVal = _idProvider(el)
      ctx.pushStable("fe.\(type(of: idVal)):\(String(describing: idVal))")
      let (node, produced) = ctx._evalScoped { _suiEvaluateView(content(el), in: ctx) }
      _SuiEvalContext._mergePreferences(produced, into: &combined)
      nodes.append(node)
      ctx.pop()
    }
    _SuiEvalContext._mergePreferences(combined, into: &ctx.preferences)
    return .group(nodes)
  }
}

extension Text: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let font = _resolvedFont ?? ctx.env.font ?? .body
    let color = _resolvedColor ?? ctx.env.foregroundColor ?? .primary
    return .text(_plainString, font, color, ctx.env.lineLimit, ctx.env.multilineTextAlignment)
  }
}

extension Color: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return .color(self)
  }
}

extension Image: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let tint = ctx.env.foregroundColor ?? .primary
    let basePt = ctx.env.font?.provider.size ?? 15
    let mul: CGFloat
    switch ctx.env.imageScale {
    case .small: mul = 0.85
    case .large: mul = 1.25
    default: mul = 1.0
    }
    let pt = max(10, min(48, _suiFinite(basePt * mul, fallback: 16)))
    return .image(self, tint, pt)
  }
}

extension Spacer: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return .spacer(minLength)
  }
}

extension Divider: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return .divider
  }
}

extension _ShapeView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let col = style._suiColor(in: ctx.env) ?? (ctx.env.foregroundColor ?? .primary)
    if let info = shape as? any _SuiShapeInfo {
      let d = info._suiShapeDescriptor
      return .shape(color: col, cornerRadius: d.cornerRadius, isCircle: d.isCircle, strokeWidth: d.strokeWidth)
    }
    return .shape(color: col, cornerRadius: 0, isCircle: false, strokeWidth: 0)
  }
}

extension ButtonStyleConfiguration.Label: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(_content, in: ctx)
  }
}

extension PrimitiveButtonStyleConfiguration.Label: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(_content, in: ctx)
  }
}

extension LabelStyleConfiguration.Title: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(_view, in: ctx)
  }
}

extension LabelStyleConfiguration.Icon: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(_view, in: ctx)
  }
}

extension Button: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let fg = ctx.env.foregroundColor ?? ctx.env.tint?._color(in: ctx.env) ?? ctx.env.tintColor ?? .primary
    if let styleFn = ctx.env._buttonStyleApply {
      let styledView = styleFn(role, AnyView(label), false)
      let childNode = _suiEvaluateView(styledView, in: ctx)
      let title = _suiExtractText(from: childNode) ?? ""
      return .button(title: title, fg: fg, action: action, child: childNode)
    }
    if let t = label as? Text {
      return .button(title: t._plainString, fg: fg, action: action, child: nil)
    }
    let childNode = _suiEvaluateView(label, in: ctx)
    let title = _suiExtractText(from: childNode) ?? ""
    return .button(title: title, fg: fg, action: action, child: childNode)
  }
}

extension Toggle: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let childNode = _suiEvaluateView(label, in: ctx)
    let title = _suiExtractText(from: childNode) ?? ""
    return .toggle(title: title, isOn: isOn)
  }
}

extension TextField: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let childNode = _suiEvaluateView(label, in: ctx)
    let ph = _suiExtractText(from: childNode) ?? ""
    return .textField(placeholder: ph, text: text)
  }
}

extension SecureField: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let childNode = _suiEvaluateView(label, in: ctx)
    let ph = _suiExtractText(from: childNode) ?? ""
    return .textField(placeholder: ph, text: text)
  }
}

extension TextEditor: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return .textField(placeholder: "", text: text)
  }
}

extension ProgressView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return .progress(fractionCompleted)
  }
}

extension ColorPicker: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return .hstack(.center, 8, [_suiEvaluateView(label, in: ctx), .shape(color: selection.wrappedValue, cornerRadius: 4, isCircle: false, strokeWidth: 0)])
  }
}

extension Link: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let child = _suiEvaluateView(label, in: ctx)
    return .button(title: _suiExtractText(from: child) ?? destination.absoluteString, fg: .accentColor, action: {}, child: child)
  }
}

extension Menu: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(label, in: ctx)
  }
}

extension List: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let children = _suiFlatten(_suiEvaluateView(content, in: ctx))
    return .scroll(.vertical, .vstack(.leading, 4, children))
  }
}

extension Form: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let children = _suiFlatten(_suiEvaluateView(content, in: ctx))
    return .scroll(.vertical, .vstack(.leading, 8, children))
  }
}

extension Section: _SuiViewEvaluator where Parent: View, Content: View, Footer: View {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    var combined: [ObjectIdentifier: _SuiPrefEntry] = [:]
    var items: [_SuiNode] = []
    let (h, hp) = ctx._evalScoped { _suiEvaluateView(header, in: ctx) }
    _SuiEvalContext._mergePreferences(hp, into: &combined)
    if case .empty = h {} else { items.append(h) }
    let (c, cp) = ctx._evalScoped { _suiEvaluateView(content, in: ctx) }
    _SuiEvalContext._mergePreferences(cp, into: &combined)
    items.append(contentsOf: _suiFlatten(c))
    let (f, fp) = ctx._evalScoped { _suiEvaluateView(footer, in: ctx) }
    _SuiEvalContext._mergePreferences(fp, into: &combined)
    if case .empty = f {} else { items.append(f) }
    _SuiEvalContext._mergePreferences(combined, into: &ctx.preferences)
    return .vstack(.leading, 4, items)
  }
}

extension NavigationView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(content, in: ctx)
  }
}

extension NavigationStack: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(root, in: ctx)
  }
}

extension NavigationSplitView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    var combined: [ObjectIdentifier: _SuiPrefEntry] = [:]
    let (s, sp) = ctx._evalScoped { _suiEvaluateView(sidebar, in: ctx) }
    _SuiEvalContext._mergePreferences(sp, into: &combined)
    let (c, cp) = ctx._evalScoped { _suiEvaluateView(content, in: ctx) }
    _SuiEvalContext._mergePreferences(cp, into: &combined)
    let (d, dp) = ctx._evalScoped { _suiEvaluateView(detail, in: ctx) }
    _SuiEvalContext._mergePreferences(dp, into: &combined)
    _SuiEvalContext._mergePreferences(combined, into: &ctx.preferences)
    var cols = [s]
    if case .empty = c {} else { cols.append(c) }
    cols.append(d)
    return .hstack(.top, 0, cols)
  }
}

extension VStack: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let children = _suiFlatten(_suiEvaluateView(_tree.content, in: ctx))
    return .vstack(_tree.root.alignment, _tree.root.spacing ?? 8, children)
  }
}

extension HStack: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let children = _suiFlatten(_suiEvaluateView(_tree.content, in: ctx))
    return .hstack(_tree.root.alignment, _tree.root.spacing ?? 8, children)
  }
}

extension ZStack: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let children = _suiFlatten(_suiEvaluateView(_tree.content, in: ctx))
    return .zstack(_tree.root.alignment, children)
  }
}

extension LazyVStack: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let children = _suiFlatten(_suiEvaluateView(content, in: ctx))
    return .vstack(alignment, spacing ?? 8, children)
  }
}

extension LazyHStack: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let children = _suiFlatten(_suiEvaluateView(content, in: ctx))
    return .hstack(alignment, spacing ?? 8, children)
  }
}

extension LazyVGrid: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let children = _suiFlatten(_suiEvaluateView(content, in: ctx))
    return .vgrid(columns, alignment, spacing ?? 8, children)
  }
}

extension LazyHGrid: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let children = _suiFlatten(_suiEvaluateView(content, in: ctx))
    return .hstack(alignment, spacing ?? 8, children)
  }
}

extension ScrollView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return .scroll(axes, _suiEvaluateView(content, in: ctx))
  }
}

extension GeometryReader: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let envCopy = ctx.env
    let hostRef = ctx.host
    let pathSnap = ctx.pathStack
    let bodyFn = content
    return .geometry { [weak hostWeak = hostRef] proxy in
      let subCtx = _SuiEvalContext(host: hostWeak, env: envCopy)
      subCtx.pathStack = pathSnap
      return _SuiContextStack.withContext(subCtx) {
        _suiEvaluateView(bodyFn(proxy), in: subCtx)
      }
    }
  }
}

extension GlassEffectContainer: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(content, in: ctx)
  }
}

extension ScrollViewReader: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(content(ScrollViewProxy()), in: ctx)
  }
}

extension _VariadicView.Tree: _SuiViewEvaluator where Root: _VariadicView_ViewRoot, Content: View {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let children = _suiFlatten(_suiEvaluateView(content, in: ctx))
    if let vl = root as? _VStackLayout {
      return .vstack(vl.alignment, vl.spacing ?? 8, children)
    }
    if let hl = root as? _HStackLayout {
      return .hstack(hl.alignment, hl.spacing ?? 8, children)
    }
    if let zl = root as? _ZStackLayout {
      return .zstack(zl.alignment, children)
    }
    if let lr = root as? any _SuiLayoutRootBridge {
      return lr._makeCustomLayoutNode(children: children)
    }
    return .group(children)
  }
}

internal protocol _SuiLayoutRootBridge {
  func _makeCustomLayoutNode(children: [_SuiNode]) -> _SuiNode
}

extension _LayoutRoot: _SuiLayoutRootBridge {
  internal func _makeCustomLayoutNode(children: [_SuiNode]) -> _SuiNode {
    let l = layout
    return .customLayout(
      measure: { proposal, subviews in
        var cache = l.makeCache(subviews: subviews)
        return l.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
      },
      place: { bounds, proposal, subviews in
        var cache = l.makeCache(subviews: subviews)
        l.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
      },
      children: children
    )
  }
}

internal final class _SuiSubActionBox<Output> {
  internal var action: (Output) -> Void
  internal init(_ action: @escaping (Output) -> Void) {
    self.action = action
  }
}

extension SubscriptionView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    if let core = ctx.host as? _SuiHostCore {
      let key = ctx.nextPropKey("sub")
      core._registerSubscription(
        key: key,
        action: action,
        make: { [publisher] box in
          publisher.sink { val in
            box.action(val)
          }
        }
      )
    }
    return _suiEvaluateView(content, in: ctx)
  }
}

extension ModifiedContent: _SuiViewEvaluator where Content: View, Modifier: ViewModifier {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    if let evalMod = modifier as? any _SuiModifierEvaluator {
      return evalMod._suiApply(to: { c in _suiEvaluateView(content, in: c) }, in: ctx)
    }
    if Modifier.Body.self != Never.self {
      ctx.push("mod.\(String(describing: Modifier.self))")
      defer { ctx.pop() }
      var mutableMod = modifier
      let mSize = MemoryLayout<Modifier>.size
      if mSize > 0 {
        withUnsafeMutableBytes(of: &mutableMod) { buf in
          if let base = buf.baseAddress {
            _suiInjectStructFields(
              basePtr: base,
              byteCount: buf.count,
              value: modifier,
              type: Modifier.self,
              in: ctx,
              depth: 0
            )
          }
        }
      }
      let baseNode = _suiEvaluateView(content, in: ctx)
      return _suiEvaluateView(mutableMod.body(content: _ViewModifier_Content(baseNode)), in: ctx)
    }
    return _suiEvaluateView(content, in: ctx)
  }
}

extension _ViewModifier_Content: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _node ?? .empty
  }
}

/* --- Modifier Evaluator Conformances --- */

extension _FrameLayout: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    return .fixedFrame(width: width, height: height, alignment: alignment, child: contentEval(ctx))
  }
}

extension _FlexFrameLayout: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    return .flexFrame(
      minW: minWidth, idealW: idealWidth, maxW: maxWidth,
      minH: minHeight, idealH: idealHeight, maxH: maxHeight,
      alignment: alignment,
      child: contentEval(ctx)
    )
  }
}

extension _PaddingLayout: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    let base = insets ?? EdgeInsets(_all: 16)
    let resolved = EdgeInsets(
      top: edges.contains(.top) ? base.top : 0,
      leading: edges.contains(.leading) ? base.leading : 0,
      bottom: edges.contains(.bottom) ? base.bottom : 0,
      trailing: edges.contains(.trailing) ? base.trailing : 0
    )
    return .padding(resolved, contentEval(ctx))
  }
}

extension _OpacityEffect: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    var st = _SuiStyleProps(); st.opacity = opacity
    return .styled(st, contentEval(ctx))
  }
}

extension _HiddenModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    var st = _SuiStyleProps(); st.hidden = true
    return .styled(st, contentEval(ctx))
  }
}

extension _AllowsHitTestingModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    var st = _SuiStyleProps(); st.allowsHitTesting = allowsHitTesting
    return .styled(st, contentEval(ctx))
  }
}

extension _ClipEffect: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    var st = _SuiStyleProps(); st.clip = true
    if let info = shape as? any _SuiShapeInfo {
      let d = info._suiShapeDescriptor
      st.cornerRadius = d.cornerRadius
      st.isCircle = d.isCircle
    }
    return .styled(st, contentEval(ctx))
  }
}

extension _BackgroundStyleModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    var st = _SuiStyleProps()
    st.backgroundColor = style._suiColor(in: ctx.env)
    return .styled(st, contentEval(ctx))
  }
}

extension _BackgroundShapeModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    var st = _SuiStyleProps()
    st.backgroundColor = style._suiColor(in: ctx.env)
    if style is Material {
      let isDark = (ctx.env.colorScheme == .dark)
      st.borderColor = isDark
        ? Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.15)
        : Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.09)
      st.borderWidth = 1.0
    }
    if let info = shape as? any _SuiShapeInfo {
      let d = info._suiShapeDescriptor
      st.cornerRadius = d.cornerRadius
      st.isCircle = d.isCircle
    }
    return .styled(st, contentEval(ctx))
  }
}

extension _InsettableBackgroundShapeModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    var st = _SuiStyleProps()
    st.backgroundColor = style._suiColor(in: ctx.env)
    if style is Material {
      let isDark = (ctx.env.colorScheme == .dark)
      st.borderColor = isDark
        ? Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.15)
        : Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.09)
      st.borderWidth = 1.0
    }
    if let info = shape as? any _SuiShapeInfo {
      let d = info._suiShapeDescriptor
      st.cornerRadius = d.cornerRadius
      st.isCircle = d.isCircle
    }
    return .styled(st, contentEval(ctx))
  }
}

internal func _suiNodeIsEmpty(_ node: _SuiNode, depth: Int = 0) -> Bool {
  guard depth < kSuiMaxDepth else { return true }
  switch node {
  case .empty:
    return true
  case .group(let children):
    return children.allSatisfy { _suiNodeIsEmpty($0, depth: depth + 1) }
  default:
    return false
  }
}

extension _InsetViewModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    var combined: [ObjectIdentifier: _SuiPrefEntry] = [:]
    let (base, bp) = ctx._evalScoped { contentEval(ctx) }
    _SuiEvalContext._mergePreferences(bp, into: &combined)
    let (inset, ip) = ctx._evalScoped { _suiEvaluateView(content, in: ctx) }
    _SuiEvalContext._mergePreferences(ip, into: &combined)
    _SuiEvalContext._mergePreferences(combined, into: &ctx.preferences)
    if _suiNodeIsEmpty(inset) {
      return base
    }
    let sp = max(0, _suiFinite(properties.spacing ?? 0, fallback: 0))
    return .safeAreaInset(edge: properties.edge, spacing: sp, inset: inset, base: base)
  }
}

internal func _suiApplyAccessibilityLabel(_ label: String, to node: _SuiNode, depth: Int = 0) -> _SuiNode {
  guard depth < 8 else { return node }
  switch node {
  case .button(let title, let fg, let action, let child):
    return .button(title: title.isEmpty ? label : title, fg: fg, action: action, child: child)
  case .styled(let st, let child):
    return .styled(st, _suiApplyAccessibilityLabel(label, to: child, depth: depth + 1))
  case .fixedFrame(let w, let h, let al, let child):
    return .fixedFrame(width: w, height: h, alignment: al, child: _suiApplyAccessibilityLabel(label, to: child, depth: depth + 1))
  case .flexFrame(let mnW, let idW, let mxW, let mnH, let idH, let mxH, let al, let child):
    return .flexFrame(minW: mnW, idealW: idW, maxW: mxW, minH: mnH, idealH: idH, maxH: mxH, alignment: al, child: _suiApplyAccessibilityLabel(label, to: child, depth: depth + 1))
  case .padding(let ins, let child):
    return .padding(ins, _suiApplyAccessibilityLabel(label, to: child, depth: depth + 1))
  default:
    return node
  }
}

extension AccessibilityAttachmentModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    let child = contentEval(ctx)
    if let lbl = label, !lbl.isEmpty {
      return _suiApplyAccessibilityLabel(lbl, to: child)
    }
    return child
  }
}

extension _ForegroundStyleModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    let saved = ctx.env
    if let c = style._suiColor(in: ctx.env) {
      ctx.env.foregroundColor = c
    }
    defer { ctx.env = saved }
    return contentEval(ctx)
  }
}

extension _BackgroundModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    /* Evaluate base in an isolated scope so background sees only base's preferences. */
    let (base, basePrefs) = ctx._evalScoped { contentEval(ctx) }
    let saved = ctx.preferences
    ctx.preferences = basePrefs
    let bg = _suiEvaluateView(background, in: ctx)
    let merged = ctx.preferences
    ctx.preferences = saved
    _SuiEvalContext._mergePreferences(merged, into: &ctx.preferences)
    return .overlay(base: base, overlay: bg, alignment: alignment, isBackground: true)
  }
}

extension _OverlayModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    let (base, basePrefs) = ctx._evalScoped { contentEval(ctx) }
    let saved = ctx.preferences
    ctx.preferences = basePrefs
    let ov = _suiEvaluateView(overlay, in: ctx)
    let merged = ctx.preferences
    ctx.preferences = saved
    _SuiEvalContext._mergePreferences(merged, into: &ctx.preferences)
    return .overlay(base: base, overlay: ov, alignment: alignment, isBackground: false)
  }
}

extension _PreferenceWritingModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    let child = contentEval(ctx)
    ctx._writePreference(Key.self, value: value)
    return child
  }
}

extension _AnchorWritingModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    let child = contentEval(ctx)
    let (liveAnchor, box) = anchor._makeLiveAnchor()
    let produced = transform(liveAnchor)
    ctx._writePreference(Key.self, value: produced)
    return .anchorCapture(onRect: { rect in box.rect = rect }, child: child)
  }
}

extension _DelayedPreferenceView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let val = ctx._readPreference(Key.self)
    let pref = _PreferenceValue<Key>(val)
    return _suiEvaluateView(transform(pref), in: ctx)
  }
}

extension _PreferenceReadingView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return _suiEvaluateView(transform(value._value), in: ctx)
  }
}

extension _EnvironmentKeyWritingModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    let saved = ctx.env
    ctx.env[keyPath: keyPath] = value
    defer { ctx.env = saved }
    return contentEval(ctx)
  }
}

extension _EnvironmentKeyTransformModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    let saved = ctx.env
    transform(&ctx.env[keyPath: keyPath])
    defer { ctx.env = saved }
    return contentEval(ctx)
  }
}

extension _AppearanceActionModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    let key = ctx.nextPropKey("app")
    return .lifecycle(key: key, onAppear: appear, onDisappear: disappear, child: contentEval(ctx))
  }
}

extension _ValueActionModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    if let core = ctx.host as? _SuiHostCore {
      let key = ctx.nextPropKey("chg")
      core._checkValueChange(key: key, current: value, action: action)
    }
    return contentEval(ctx)
  }
}

extension _SuiTagModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    if kind == 1 || kind == 2 {
      let saved = ctx.env
      ctx.env._buttonStyleApply = buttonStyleApply
      defer { ctx.env = saved }
      return contentEval(ctx)
    }
    let child = contentEval(ctx)
    if kind == 41 {
      /* macOS 26 Tahoe Liquid Glass material capsule/pill/circle surface */
      var st = _SuiStyleProps()
      let isDark = (ctx.env.colorScheme == .dark)
      st.backgroundColor = isDark
        ? Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.085)
        : Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.68)
      st.borderColor = isDark
        ? Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.15)
        : Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.10)
      st.borderWidth = 1.0
      st.cornerRadius = glassCornerRadius ?? 16
      st.isCircle = glassIsCircle
      st.clip = true
      return .styled(st, child)
    }
    if let tap = onTap {
      return .button(title: _suiExtractText(from: child) ?? "", fg: ctx.env.foregroundColor ?? .primary, action: tap, child: child)
    }
    if let act = taskAction {
      let key = ctx.nextPropKey("tsk")
      return .task(key: key, priority: taskPriority ?? .userInitiated, action: act, child: child)
    }
    if let isPres = presented, isPres.wrappedValue, let makeModal = modalContent {
      let modalNode = _suiEvaluateView(makeModal(), in: ctx)
      return .overlay(base: child, overlay: modalNode, alignment: .center, isBackground: false)
    }
    return child
  }
}

/* --- Representable Evaluation Helpers --- */

internal func _suiEvalNSRep<R: NSViewRepresentable>(_ rep: R, in ctx: _SuiEvalContext) -> _SuiNode {
  let key = ctx.nextPropKey("nsrep")
  let envSnap = ctx.env
  let ops = _SuiRepOps(
    key: key,
    isUIKit: false,
    makeView: {
      let coord = rep.makeCoordinator()
      let rctx = NSViewRepresentableContext<R>(coordinator: coord, transaction: Transaction(), environment: envSnap)
      let v = rep.makeNSView(context: rctx)
      rep.updateNSView(v, context: rctx)
      return (v, coord)
    },
    updateView: { viewObj, coordObj in
      guard let v = viewObj as? R.NSViewType, let coord = coordObj as? R.Coordinator else { return }
      let rctx = NSViewRepresentableContext<R>(coordinator: coord, transaction: Transaction(), environment: envSnap)
      rep.updateNSView(v, context: rctx)
    },
    sizeThatFits: { prop, viewObj, coordObj in
      guard let v = viewObj as? R.NSViewType, let coord = coordObj as? R.Coordinator else { return nil }
      let rctx = NSViewRepresentableContext<R>(coordinator: coord, transaction: Transaction(), environment: envSnap)
      return rep.sizeThatFits(prop, nsView: v, context: rctx)
    },
    dismantleView: { viewObj, coordObj in
      guard let v = viewObj as? R.NSViewType, let coord = coordObj as? R.Coordinator else { return }
      R.dismantleNSView(v, coordinator: coord)
    }
  )
  return .representable(ops)
}

internal func _suiEvalNSVCRep<R: NSViewControllerRepresentable>(_ rep: R, in ctx: _SuiEvalContext) -> _SuiNode {
  let key = ctx.nextPropKey("nsvcrep")
  let envSnap = ctx.env
  let ops = _SuiRepOps(
    key: key,
    isUIKit: false,
    makeView: {
      let coord = rep.makeCoordinator()
      let rctx = NSViewControllerRepresentableContext<R>(coordinator: coord, transaction: Transaction(), environment: envSnap)
      let vc = rep.makeNSViewController(context: rctx)
      rep.updateNSViewController(vc, context: rctx)
      return (vc.view, (vc, coord))
    },
    updateView: { _, boxObj in
      guard let pair = boxObj as? (R.NSViewControllerType, R.Coordinator) else { return }
      let rctx = NSViewControllerRepresentableContext<R>(coordinator: pair.1, transaction: Transaction(), environment: envSnap)
      rep.updateNSViewController(pair.0, context: rctx)
    },
    sizeThatFits: { prop, _, boxObj in
      guard let pair = boxObj as? (R.NSViewControllerType, R.Coordinator) else { return nil }
      let rctx = NSViewControllerRepresentableContext<R>(coordinator: pair.1, transaction: Transaction(), environment: envSnap)
      return rep.sizeThatFits(prop, nsViewController: pair.0, context: rctx)
    },
    dismantleView: { _, boxObj in
      guard let pair = boxObj as? (R.NSViewControllerType, R.Coordinator) else { return }
      R.dismantleNSViewController(pair.0, coordinator: pair.1)
    }
  )
  return .representable(ops)
}

internal func _suiEvalUIRep<R: UIViewRepresentable>(_ rep: R, in ctx: _SuiEvalContext) -> _SuiNode {
  let key = ctx.nextPropKey("uirep")
  let envSnap = ctx.env
  let ops = _SuiRepOps(
    key: key,
    isUIKit: true,
    makeView: {
      let coord = rep.makeCoordinator()
      let rctx = UIViewRepresentableContext<R>(coordinator: coord, transaction: Transaction(), environment: envSnap)
      let v = rep.makeUIView(context: rctx)
      rep.updateUIView(v, context: rctx)
      return (v, coord)
    },
    updateView: { viewObj, coordObj in
      guard let v = viewObj as? R.UIViewType, let coord = coordObj as? R.Coordinator else { return }
      let rctx = UIViewRepresentableContext<R>(coordinator: coord, transaction: Transaction(), environment: envSnap)
      rep.updateUIView(v, context: rctx)
    },
    sizeThatFits: { prop, viewObj, coordObj in
      guard let v = viewObj as? R.UIViewType, let coord = coordObj as? R.Coordinator else { return nil }
      let rctx = UIViewRepresentableContext<R>(coordinator: coord, transaction: Transaction(), environment: envSnap)
      return rep.sizeThatFits(prop, uiView: v, context: rctx)
    },
    dismantleView: { viewObj, coordObj in
      guard let v = viewObj as? R.UIViewType, let coord = coordObj as? R.Coordinator else { return }
      R.dismantleUIView(v, coordinator: coord)
    }
  )
  return .representable(ops)
}

internal func _suiEvalUIVCRep<R: UIViewControllerRepresentable>(_ rep: R, in ctx: _SuiEvalContext) -> _SuiNode {
  let key = ctx.nextPropKey("uivcrep")
  let envSnap = ctx.env
  let ops = _SuiRepOps(
    key: key,
    isUIKit: true,
    makeView: {
      let coord = rep.makeCoordinator()
      let rctx = UIViewControllerRepresentableContext<R>(coordinator: coord, transaction: Transaction(), environment: envSnap)
      let vc = rep.makeUIViewController(context: rctx)
      rep.updateUIViewController(vc, context: rctx)
      return (vc.view, (vc, coord))
    },
    updateView: { _, boxObj in
      guard let pair = boxObj as? (R.UIViewControllerType, R.Coordinator) else { return }
      let rctx = UIViewControllerRepresentableContext<R>(coordinator: pair.1, transaction: Transaction(), environment: envSnap)
      rep.updateUIViewController(pair.0, context: rctx)
    },
    sizeThatFits: { prop, _, boxObj in
      guard let pair = boxObj as? (R.UIViewControllerType, R.Coordinator) else { return nil }
      let rctx = UIViewControllerRepresentableContext<R>(coordinator: pair.1, transaction: Transaction(), environment: envSnap)
      return rep.sizeThatFits(prop, uiViewController: pair.0, context: rctx)
    },
    dismantleView: { _, boxObj in
      guard let pair = boxObj as? (R.UIViewControllerType, R.Coordinator) else { return }
      R.dismantleUIViewController(pair.0, coordinator: pair.1)
    }
  )
  return .representable(ops)
}

/* --- Swift 5 ABI StructMetadata Field-Offset DynamicProperty Injector --- */

internal struct _SuiStructFieldMeta {
  internal let offset: Int
  internal let staticType: Any.Type?
}

internal enum _SuiFieldOffsetCache {
  private static let _lock = _SuiLock()
  private static var _cache: [ObjectIdentifier: [_SuiStructFieldMeta]] = [:]

  private static func _symbolicMangledNameLength(_ ptr: UnsafePointer<UInt8>) -> Int {
    var len = 0
    while len < 4096 {
      let b = ptr[len]
      if b == 0 { break }
      if b >= 0x01 && b <= 0x17 {
        len += 5
      } else if b >= 0x18 && b <= 0x1F {
        len += 1 + MemoryLayout<UnsafeRawPointer>.size
      } else {
        len += 1
      }
    }
    return len
  }

  internal static func fields(for type: Any.Type) -> [_SuiStructFieldMeta]? {
    let tid = ObjectIdentifier(type)
    if let hit = _lock.withLock({ _cache[tid] }) {
      return hit
    }
    let meta = unsafeBitCast(type, to: UnsafeRawPointer.self)
    let kind = meta.load(as: UInt.self)
    // Swift 5 ABI MetadataKind::Struct == 0x200
    guard kind == 0x200 else { return nil }
    let desc = meta.load(fromByteOffset: MemoryLayout<UInt>.stride, as: UnsafeRawPointer.self)
    let descFlags = desc.load(as: UInt32.self)
    let isGeneric = (descFlags & 0x80) != 0
    let genericArgs: UnsafeRawPointer? = isGeneric
      ? meta.advanced(by: 2 * MemoryLayout<UInt>.stride)
      : nil
    let numFields = Int(desc.load(fromByteOffset: 20, as: UInt32.self))
    let vecWordOff = Int(desc.load(fromByteOffset: 24, as: UInt32.self))

    // Resolve Swift 5 FieldDescriptor (relative direct pointer at StructDescriptor + 16).
    let fdRelPtr = desc.advanced(by: 16)
    let fdRel = fdRelPtr.load(as: Int32.self)
    var fieldDesc: UnsafeRawPointer? = nil
    var fdRecordSize = 0
    if fdRel != 0 {
      let cand = fdRelPtr.advanced(by: Int(fdRel))
      let fdKind = cand.load(fromByteOffset: 8, as: UInt16.self)
      let recSize = Int(cand.load(fromByteOffset: 10, as: UInt16.self))
      let fdNum = Int(cand.load(fromByteOffset: 12, as: UInt32.self))
      if fdKind == 0 && recSize >= 12 && fdNum == numFields {
        fieldDesc = cand
        fdRecordSize = recSize
      }
    }

    var res: [_SuiStructFieldMeta] = []
    if numFields > 0 && vecWordOff > 0 {
      res.reserveCapacity(numFields)
      let vecBase = meta.advanced(by: vecWordOff * MemoryLayout<UInt>.stride)
      for i in 0..<numFields {
        let off = Int(vecBase.load(fromByteOffset: i * 4, as: UInt32.self))
        var resolvedType: Any.Type? = nil
        if let fd = fieldDesc {
          let rec = fd.advanced(by: 16 + i * fdRecordSize)
          let mangledField = rec.advanced(by: 4)
          let mRel = mangledField.load(as: Int32.self)
          if mRel != 0 {
            let mPtr = mangledField.advanced(by: Int(mRel)).assumingMemoryBound(to: UInt8.self)
            let mLen = _symbolicMangledNameLength(mPtr)
            if mLen > 0 && mLen < 4096 {
              if let rawMeta = kido_sui_lookup_mangled_type(mPtr, mLen, desc, genericArgs) {
                resolvedType = unsafeBitCast(rawMeta, to: Any.Type.self)
              }
            }
          }
        }
        res.append(_SuiStructFieldMeta(offset: off, staticType: resolvedType))
      }
    }
    _lock.withLock { _cache[tid] = res }
    return res
  }
}

internal func _suiInjectorLayout<T: _SuiFieldInjector>(_ type: T.Type) -> (size: Int, alignment: Int) {
  return (MemoryLayout<T>.size, MemoryLayout<T>.alignment)
}

internal func _suiDynamicPropertyLayout<P: DynamicProperty>(_ type: P.Type) -> (size: Int, alignment: Int) {
  return (MemoryLayout<P>.size, MemoryLayout<P>.alignment)
}

internal func _suiUpdateDynamicPropertyAt<P: DynamicProperty>(_ type: P.Type, ptr: UnsafeMutableRawPointer) {
  ptr.assumingMemoryBound(to: P.self).pointee.update()
}

internal func _suiInjectStructFields(
  basePtr: UnsafeMutableRawPointer,
  byteCount: Int,
  value: Any,
  type: Any.Type,
  in ctx: _SuiEvalContext,
  depth: Int
) {
  guard depth < 16 else { return }
  guard !(value is CustomReflectable) else { return }
  let mirror = Mirror(reflecting: value)
  guard mirror.displayStyle == .struct else { return }
  guard let fields = _SuiFieldOffsetCache.fields(for: type) else {
    if let host = ctx.host {
      for child in mirror.children {
        if let binder = child.value as? any _SuiDynamicPropertyBinder {
          binder._suiBindToHost(host)
        }
      }
    }
    return
  }
  let children = Array(mirror.children)
  guard children.count == fields.count else { return }

  for idx in 0..<children.count {
    let field = fields[idx]
    let off = field.offset
    let childVal = children[idx].value
    let fieldType: Any.Type = Swift.type(of: childVal)

    // Verify static stored field metadata matches runtime dynamic type and is not an existential.
    guard let staticType = field.staticType else { continue }
    let staticMeta = unsafeBitCast(staticType, to: UnsafeRawPointer.self)
    let staticKind = staticMeta.load(as: UInt.self)
    // Swift 5 ABI MetadataKind::Existential == 0x303
    guard staticKind != 0x303 else { continue }
    guard ObjectIdentifier(staticType) == ObjectIdentifier(fieldType) else { continue }

    if let injType = fieldType as? any _SuiFieldInjector.Type {
      let (size, alignment) = _suiInjectorLayout(injType)
      guard off >= 0, size > 0, alignment > 0, off <= byteCount, size <= byteCount - off else { continue }
      let fieldPtr = basePtr.advanced(by: off)
      guard (Int(bitPattern: fieldPtr) % alignment) == 0 else { continue }
      let propKey = ctx.nextPropKey("dp\(idx)_")
      injType._suiBindAt(fieldPtr, ctx: ctx, key: propKey)
    } else if let dpType = fieldType as? any DynamicProperty.Type {
      let (size, alignment) = _suiDynamicPropertyLayout(dpType)
      guard off >= 0, size > 0, alignment > 0, off <= byteCount, size <= byteCount - off else { continue }
      let fieldPtr = basePtr.advanced(by: off)
      guard (Int(bitPattern: fieldPtr) % alignment) == 0 else { continue }
      ctx.push("dp\(idx)")
      _suiInjectStructFields(
        basePtr: fieldPtr,
        byteCount: size,
        value: childVal,
        type: fieldType,
        in: ctx,
        depth: depth + 1
      )
      _suiUpdateDynamicPropertyAt(dpType, ptr: fieldPtr)
      ctx.pop()
    }
  }
}

internal func _suiEvalExistential(_ v: any View, in ctx: _SuiEvalContext, depth: Int = 0) -> _SuiNode {
  return _suiEvaluateView(v, in: ctx, depth: depth)
}

internal func _suiEvaluateView<V: View>(_ view: V, in ctx: _SuiEvalContext, depth: Int = 0) -> _SuiNode {
  guard depth < kSuiMaxDepth else { return .empty }
  // Fast path: built-in primitive views do not hold user DynamicProperty fields.
  if let eval = view as? any _SuiViewEvaluator {
    return eval._suiEval(in: ctx)
  }
  ctx.push(String(describing: V.self))
  defer { ctx.pop() }

  var mutableView = view
  let size = MemoryLayout<V>.size
  if size > 0 {
    withUnsafeMutableBytes(of: &mutableView) { buf in
      if let base = buf.baseAddress {
        _suiInjectStructFields(
          basePtr: base,
          byteCount: buf.count,
          value: view,
          type: V.self,
          in: ctx,
          depth: 0
        )
      }
    }
  }

  if let nsRep = mutableView as? any NSViewRepresentable {
    return _suiEvalNSRep(nsRep, in: ctx)
  }
  if let nsVCRep = mutableView as? any NSViewControllerRepresentable {
    return _suiEvalNSVCRep(nsVCRep, in: ctx)
  }
  if let uiRep = mutableView as? any UIViewRepresentable {
    return _suiEvalUIRep(uiRep, in: ctx)
  }
  if let uiVCRep = mutableView as? any UIViewControllerRepresentable {
    return _suiEvalUIVCRep(uiVCRep, in: ctx)
  }
  if V.Body.self == Never.self {
    return .empty
  }
  return _suiEvaluateView(mutableView.body, in: ctx, depth: depth + 1)
}

internal func _suiFlatten(_ node: _SuiNode, depth: Int = 0) -> [_SuiNode] {
  guard depth < kSuiMaxDepth else { return [] }
  switch node {
  case .empty:
    return []
  case .group(let children):
    var out: [_SuiNode] = []
    for c in children {
      out.append(contentsOf: _suiFlatten(c, depth: depth + 1))
    }
    return out
  default:
    return [node]
  }
}

internal func _suiExtractText(from node: _SuiNode, depth: Int = 0) -> String? {
  guard depth < kSuiMaxDepth else { return nil }
  switch node {
  case .text(let s, _, _, _, _): return s
  case .group(let cs), .vstack(_, _, let cs), .hstack(_, _, let cs), .zstack(_, let cs):
    for c in cs {
      if let s = _suiExtractText(from: c, depth: depth + 1) { return s }
    }
    return nil
  case .fixedFrame(_, _, _, let c), .flexFrame(_, _, _, _, _, _, _, let c),
       .padding(_, let c), .styled(_, let c), .lifecycle(_, _, _, let c),
       .task(_, _, _, let c), .anchorCapture(_, let c), .overlay(let c, _, _, _):
    return _suiExtractText(from: c, depth: depth + 1)
  case .safeAreaInset(_, _, let inset, let base):
    return _suiExtractText(from: base, depth: depth + 1) ?? _suiExtractText(from: inset, depth: depth + 1)
  case .button(let title, _, _, let c):
    if !title.isEmpty { return title }
    return c.flatMap { _suiExtractText(from: $0, depth: depth + 1) }
  default:
    return nil
  }
}

/* --- Recursive Geometry Measurement & Layout Solver --- */

internal struct _SuiLaidOutItem {
  internal let frame: CGRect
  internal let node: _SuiNode
}

internal func _suiIsFlexibleH(_ node: _SuiNode, depth: Int = 0) -> Bool {
  guard depth < kSuiMaxDepth else { return false }
  switch node {
  case .spacer, .color, .shape, .geometry, .scroll, .representable:
    return true
  case .image(let img, _, _):
    return img.provider.resizable
  case .fixedFrame(let w, _, _, let c):
    return w == nil ? _suiIsFlexibleH(c, depth: depth + 1) : false
  case .flexFrame(_, _, let maxW, _, _, _, _, let c):
    if let mw = maxW { return mw == .infinity }
    return _suiIsFlexibleH(c, depth: depth + 1)
  case .styled(_, let c), .lifecycle(_, _, _, let c), .task(_, _, _, let c),
       .anchorCapture(_, let c), .padding(_, let c), .overlay(let c, _, _, _):
    return _suiIsFlexibleH(c, depth: depth + 1)
  case .safeAreaInset(_, _, let inset, let base):
    return _suiIsFlexibleH(base, depth: depth + 1) || _suiIsFlexibleH(inset, depth: depth + 1)
  case .button(_, _, _, let c):
    return c.map { _suiIsFlexibleH($0, depth: depth + 1) } ?? false
  case .vstack(_, _, let ch):
    /* Spacers inside a VStack expand vertically, never horizontally. */
    return ch.contains { child in
      if case .spacer = child { return false }
      return _suiIsFlexibleH(child, depth: depth + 1)
    }
  case .zstack(_, let ch), .hstack(_, _, let ch), .group(let ch):
    return ch.contains { _suiIsFlexibleH($0, depth: depth + 1) }
  default:
    return false
  }
}

internal func _suiIsFlexibleV(_ node: _SuiNode, depth: Int = 0) -> Bool {
  guard depth < kSuiMaxDepth else { return false }
  switch node {
  case .spacer, .color, .shape, .geometry, .scroll, .representable:
    return true
  case .image(let img, _, _):
    return img.provider.resizable
  case .fixedFrame(_, let h, _, let c):
    return h == nil ? _suiIsFlexibleV(c, depth: depth + 1) : false
  case .flexFrame(_, _, _, _, _, let maxH, _, let c):
    if let mh = maxH { return mh == .infinity }
    return _suiIsFlexibleV(c, depth: depth + 1)
  case .styled(_, let c), .lifecycle(_, _, _, let c), .task(_, _, _, let c),
       .anchorCapture(_, let c), .padding(_, let c), .overlay(let c, _, _, _):
    return _suiIsFlexibleV(c, depth: depth + 1)
  case .safeAreaInset(_, _, let inset, let base):
    return _suiIsFlexibleV(base, depth: depth + 1) || _suiIsFlexibleV(inset, depth: depth + 1)
  case .button(_, _, _, let c):
    return c.map { _suiIsFlexibleV($0, depth: depth + 1) } ?? false
  case .hstack(_, _, let ch):
    /* Spacers inside an HStack expand horizontally, never vertically. */
    return ch.contains { child in
      if case .spacer = child { return false }
      return _suiIsFlexibleV(child, depth: depth + 1)
    }
  case .zstack(_, let ch), .vstack(_, _, let ch), .group(let ch):
    return ch.contains { _suiIsFlexibleV($0, depth: depth + 1) }
  default:
    return false
  }
}

internal func _suiIsFlexible(_ node: _SuiNode, depth: Int = 0) -> Bool {
  return _suiIsFlexibleH(node, depth: depth) || _suiIsFlexibleV(node, depth: depth)
}

internal func _suiSafeSize(_ w: CGFloat, _ h: CGFloat) -> CGSize {
  return CGSize(width: max(0, _suiFinite(w, fallback: 0)), height: max(0, _suiFinite(h, fallback: 0)))
}

internal func _suiSafeRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
  return CGRect(
    origin: CGPoint(x: _suiFinite(x, fallback: 0), y: _suiFinite(y, fallback: 0)),
    size: _suiSafeSize(w, h)
  )
}

internal func _suiMeasure(
  _ node: _SuiNode,
  proposal: ProposedViewSize,
  mounted: [String: (AnyObject, Any)],
  depth: Int = 0
) -> CGSize {
  guard depth < kSuiMaxDepth else { return CGSize(width: 0, height: 0) }
  let rawPropW = proposal.width.map { _suiFinite($0, fallback: 320) }
  let rawPropH = proposal.height.map { _suiFinite($0, fallback: 240) }
  let propW = max(0, rawPropW ?? 320)
  let propH = max(0, rawPropH ?? 240)
  let safeProp = ProposedViewSize(width: rawPropW.map { max(0, $0) }, height: rawPropH.map { max(0, $0) })

  switch node {
  case .empty:
    return CGSize(width: 0, height: 0)
  case .group(let children):
    var w: CGFloat = 0
    var h: CGFloat = 0
    for c in children {
      let s = _suiMeasure(c, proposal: safeProp, mounted: mounted, depth: depth + 1)
      w = max(w, s.width)
      h = max(h, s.height)
    }
    return _suiSafeSize(w, h)
  case .text(let str, let font, _, _, _):
    let pt = max(1, _suiFinite(font.provider.size, fallback: 14))
    let rawW = max(pt * 0.6, CGFloat(str.count) * pt * 0.58)
    let estW = min(propW, rawW)
    let denom = max(1.0, Double(propW))
    let rawLines = (Double(CGFloat(str.count) * pt * 0.58) / denom).rounded(.up)
    let clampedLines = min(10000.0, max(1.0, _suiFiniteD(rawLines, fallback: 1.0)))
    let estH = CGFloat(Int(clampedLines)) * (pt * 1.35)
    return _suiSafeSize(estW, estH)
  case .color, .shape:
    return _suiSafeSize(safeProp.width ?? 10, safeProp.height ?? 10)
  case .image(let img, _, let pt):
    if img.provider.resizable {
      return _suiSafeSize(safeProp.width ?? pt, safeProp.height ?? pt)
    }
    return _suiSafeSize(pt, pt)
  case .spacer(let minLen):
    let m = max(0, _suiFinite(minLen ?? 8, fallback: 8))
    return CGSize(width: m, height: m)
  case .divider:
    return _suiSafeSize(safeProp.width ?? 10, 1)
  case .button(let title, _, _, let child):
    if let c = child {
      let cs = _suiMeasure(c, proposal: safeProp, mounted: mounted, depth: depth + 1)
      return _suiSafeSize(max(cs.width, 24), max(cs.height, 22))
    }
    return _suiSafeSize(max(44, CGFloat(title.count) * 8.5 + 16), 28)
  case .toggle(let title, _):
    return _suiSafeSize(max(60, CGFloat(title.count) * 8.5 + 36), 26)
  case .textField(_, _):
    return _suiSafeSize(min(propW, 200), 28)
  case .progress:
    return _suiSafeSize(min(propW, 120), 20)
  case .vstack(_, let rawSpacing, let children):
    if children.isEmpty { return CGSize(width: 0, height: 0) }
    let spacing = max(0, _suiFinite(rawSpacing, fallback: 8))
    var totalH: CGFloat = CGFloat(max(0, children.count - 1)) * spacing
    var maxW: CGFloat = 0
    var hasFlexV = false
    for c in children {
      if _suiIsFlexibleV(c, depth: depth + 1) { hasFlexV = true }
      let s = _suiMeasure(c, proposal: ProposedViewSize(width: safeProp.width, height: nil), mounted: mounted, depth: depth + 1)
      maxW = max(maxW, s.width)
      totalH += s.height
    }
    if hasFlexV, let ph = safeProp.height { totalH = max(totalH, ph) }
    return _suiSafeSize(maxW, totalH)
  case .hstack(_, let rawSpacing, let children):
    if children.isEmpty { return CGSize(width: 0, height: 0) }
    let spacing = max(0, _suiFinite(rawSpacing, fallback: 8))
    var totalW: CGFloat = CGFloat(max(0, children.count - 1)) * spacing
    var maxH: CGFloat = 0
    var hasFlexH = false
    for c in children {
      if _suiIsFlexibleH(c, depth: depth + 1) { hasFlexH = true }
      let s = _suiMeasure(c, proposal: ProposedViewSize(width: nil, height: safeProp.height), mounted: mounted, depth: depth + 1)
      totalW += s.width
      maxH = max(maxH, s.height)
    }
    if hasFlexH, let pw = safeProp.width { totalW = max(totalW, pw) }
    return _suiSafeSize(totalW, maxH)
  case .zstack(_, let children):
    var maxW: CGFloat = 0
    var maxH: CGFloat = 0
    for c in children {
      let s = _suiMeasure(c, proposal: safeProp, mounted: mounted, depth: depth + 1)
      maxW = max(maxW, s.width)
      maxH = max(maxH, s.height)
    }
    return _suiSafeSize(maxW, maxH)
  case .vgrid(let cols, _, let rawSpacing, let children):
    let spacing = max(0, _suiFinite(rawSpacing, fallback: 8))
    let colCount = max(1, _suiGridColCount(cols, availableWidth: propW))
    let colW = max(1, (propW - CGFloat(colCount - 1) * spacing) / CGFloat(colCount))
    let rows = (children.count + colCount - 1) / colCount
    var totalH: CGFloat = CGFloat(max(0, rows - 1)) * spacing
    for r in 0..<rows {
      var rowH: CGFloat = 0
      for cIdx in 0..<colCount {
        let i = r * colCount + cIdx
        if i < children.count {
          let s = _suiMeasure(children[i], proposal: ProposedViewSize(width: colW, height: nil), mounted: mounted, depth: depth + 1)
          rowH = max(rowH, s.height)
        }
      }
      totalH += rowH
    }
    return _suiSafeSize(propW, totalH)
  case .scroll(_, let child):
    let cs = _suiMeasure(child, proposal: safeProp, mounted: mounted, depth: depth + 1)
    return _suiSafeSize(safeProp.width ?? cs.width, safeProp.height ?? cs.height)
  case .geometry:
    return _suiSafeSize(propW, propH)
  case .customLayout(let measureFn, _, let children):
    let nextDepth = depth + 1
    let subviews = LayoutSubviews(children.map { child in
      LayoutSubview(
        measure: { p in _suiMeasure(child, proposal: p, mounted: mounted, depth: nextDepth) },
        place: { _, _, _ in }
      )
    })
    let s = measureFn(safeProp, subviews)
    return _suiSafeSize(s.width, s.height)
  case .fixedFrame(let rawW, let rawH, _, let child):
    let w = rawW.map { max(0, _suiFinite($0, fallback: 0)) }
    let h = rawH.map { max(0, _suiFinite($0, fallback: 0)) }
    let subProp = ProposedViewSize(width: w ?? safeProp.width, height: h ?? safeProp.height)
    let cs = _suiMeasure(child, proposal: subProp, mounted: mounted, depth: depth + 1)
    return _suiSafeSize(w ?? cs.width, h ?? cs.height)
  case .flexFrame(let minW, let idealW, let maxW, let minH, let idealH, let maxH, _, let child):
    let safeMinW = minW.map { max(0, _suiFinite($0, fallback: 0)) }
    let safeIdealW = idealW.map { max(0, _suiFinite($0, fallback: 0)) }
    let safeMinH = minH.map { max(0, _suiFinite($0, fallback: 0)) }
    let safeIdealH = idealH.map { max(0, _suiFinite($0, fallback: 0)) }
    var subW = safeProp.width ?? safeIdealW
    if let mw = maxW, mw.isFinite, let sw = subW { subW = min(sw, max(0, mw)) }
    if let mn = safeMinW, let sw = subW { subW = max(sw, mn) }
    var subH = safeProp.height ?? safeIdealH
    if let mh = maxH, mh.isFinite, let sh = subH { subH = min(sh, max(0, mh)) }
    if let mn = safeMinH, let sh = subH { subH = max(sh, mn) }
    let cs = _suiMeasure(child, proposal: ProposedViewSize(width: subW, height: subH), mounted: mounted, depth: depth + 1)
    var rw = cs.width
    if let mn = safeMinW { rw = max(rw, mn) }
    if let mw = maxW {
      if mw == .infinity, let pw = safeProp.width { rw = max(rw, pw) }
      else if mw.isFinite { rw = min(rw, max(0, mw)) }
    }
    var rh = cs.height
    if let mn = safeMinH { rh = max(rh, mn) }
    if let mh = maxH {
      if mh == .infinity, let ph = safeProp.height { rh = max(rh, ph) }
      else if mh.isFinite { rh = min(rh, max(0, mh)) }
    }
    return _suiSafeSize(rw, rh)
  case .padding(let ins, let child):
    let t = _suiFinite(ins.top, fallback: 0)
    let l = _suiFinite(ins.leading, fallback: 0)
    let b = _suiFinite(ins.bottom, fallback: 0)
    let r = _suiFinite(ins.trailing, fallback: 0)
    let subW = safeProp.width.map { max(0, $0 - l - r) }
    let subH = safeProp.height.map { max(0, $0 - t - b) }
    let cs = _suiMeasure(child, proposal: ProposedViewSize(width: subW, height: subH), mounted: mounted, depth: depth + 1)
    return _suiSafeSize(cs.width + l + r, cs.height + t + b)
  case .styled(_, let child), .lifecycle(_, _, _, let child), .task(_, _, _, let child),
       .anchorCapture(_, let child), .overlay(let child, _, _, _):
    return _suiMeasure(child, proposal: safeProp, mounted: mounted, depth: depth + 1)
  case .safeAreaInset(let edge, let sp, let inset, let base):
    if edge == .top || edge == .bottom {
      let insetSz = _suiMeasure(inset, proposal: ProposedViewSize(width: safeProp.width, height: nil), mounted: mounted, depth: depth + 1)
      let consumed = insetSz.height > 0 ? insetSz.height + sp : 0
      let remH = safeProp.height.map { max(0, $0 - consumed) }
      let baseSz = _suiMeasure(base, proposal: ProposedViewSize(width: safeProp.width, height: remH), mounted: mounted, depth: depth + 1)
      let totalH = baseSz.height + consumed
      let outH = safeProp.height.map { min($0, totalH) } ?? totalH
      return _suiSafeSize(max(insetSz.width, baseSz.width), outH)
    } else {
      let insetSz = _suiMeasure(inset, proposal: ProposedViewSize(width: nil, height: safeProp.height), mounted: mounted, depth: depth + 1)
      let consumed = insetSz.width > 0 ? insetSz.width + sp : 0
      let remW = safeProp.width.map { max(0, $0 - consumed) }
      let baseSz = _suiMeasure(base, proposal: ProposedViewSize(width: remW, height: safeProp.height), mounted: mounted, depth: depth + 1)
      let totalW = baseSz.width + consumed
      let outW = safeProp.width.map { min($0, totalW) } ?? totalW
      return _suiSafeSize(outW, max(insetSz.height, baseSz.height))
    }
  case .representable(let ops):
    if let pair = mounted[ops.key], let sz = ops.sizeThatFits(safeProp, pair.0, pair.1) {
      return _suiSafeSize(sz.width, sz.height)
    }
    return _suiSafeSize(propW, propH)
  }
}

internal func _suiGridColCount(_ cols: [GridItem], availableWidth: CGFloat) -> Int {
  guard !cols.isEmpty else { return 1 }
  if cols.count == 1, case .adaptive(let minW, _) = cols[0].size {
    let safeAvail = max(0, _suiFinite(availableWidth, fallback: 0))
    let safeMin = max(1, _suiFinite(minW, fallback: 1))
    let ratio = Double(safeAvail) / Double(safeMin)
    let clamped = min(1024.0, max(1.0, _suiFiniteD(ratio, fallback: 1.0)))
    return Int(clamped)
  }
  return min(1024, max(1, cols.count))
}

internal func _suiAlignOffsetX(_ alignment: HorizontalAlignment, containerW: CGFloat, childW: CGFloat) -> CGFloat {
  let cw = _suiFinite(containerW, fallback: 0)
  let sw = _suiFinite(childW, fallback: 0)
  switch alignment.key._rawBits {
  case AlignmentKey._leadingBits: return 0
  case AlignmentKey._trailingBits: return max(0, cw - sw)
  default: return (cw - sw) * 0.5
  }
}

internal func _suiAlignOffsetY(_ alignment: VerticalAlignment, containerH: CGFloat, childH: CGFloat) -> CGFloat {
  let ch = _suiFinite(containerH, fallback: 0)
  let sh = _suiFinite(childH, fallback: 0)
  switch alignment.key._rawBits {
  case AlignmentKey._topBits: return 0
  case AlignmentKey._bottomBits: return max(0, ch - sh)
  default: return (ch - sh) * 0.5
  }
}

internal func _suiCollectFrames(
  _ node: _SuiNode,
  in rawRect: CGRect,
  mounted: [String: (AnyObject, Any)],
  into out: inout [_SuiLaidOutItem],
  safeAreaInsets: EdgeInsets = EdgeInsets(),
  depth: Int = 0
) {
  guard depth < kSuiMaxDepth else { return }
  let rect = _suiSafeRect(rawRect.origin.x, rawRect.origin.y, rawRect.size.width, rawRect.size.height)
  switch node {
  case .empty:
    return
  case .group(let children):
    for c in children {
      _suiCollectFrames(c, in: rect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
    }
  case .vstack(let align, let rawSpacing, let children):
    guard !children.isEmpty else { return }
    let spacing = max(0, _suiFinite(rawSpacing, fallback: 8))
    let totalSpacing = CGFloat(max(0, children.count - 1)) * spacing
    var sizes: [CGSize] = []
    var flexIndices: [Int] = []
    var fixedH: CGFloat = 0
    for (idx, c) in children.enumerated() {
      if _suiIsFlexibleV(c, depth: depth + 1) {
        sizes.append(CGSize(width: rect.size.width, height: 0))
        flexIndices.append(idx)
      } else {
        let s = _suiMeasure(c, proposal: ProposedViewSize(width: rect.size.width, height: nil), mounted: mounted, depth: depth + 1)
        sizes.append(s)
        fixedH += s.height
      }
    }
    let remH = max(0, rect.size.height - fixedH - totalSpacing)
    let perFlex = flexIndices.isEmpty ? 0 : remH / CGFloat(flexIndices.count)
    for idx in flexIndices {
      let s = _suiMeasure(children[idx], proposal: ProposedViewSize(width: rect.size.width, height: perFlex), mounted: mounted, depth: depth + 1)
      sizes[idx] = _suiSafeSize(min(rect.size.width, s.width), perFlex)
    }
    var curY = rect.origin.y
    for (idx, c) in children.enumerated() {
      let s = sizes[idx]
      let ox = rect.origin.x + _suiAlignOffsetX(align, containerW: rect.size.width, childW: s.width)
      _suiCollectFrames(c, in: _suiSafeRect(ox, curY, s.width, s.height), mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
      curY += s.height + spacing
    }
  case .hstack(let align, let rawSpacing, let children):
    guard !children.isEmpty else { return }
    let spacing = max(0, _suiFinite(rawSpacing, fallback: 8))
    let totalSpacing = CGFloat(max(0, children.count - 1)) * spacing
    var sizes: [CGSize] = []
    var flexIndices: [Int] = []
    var fixedW: CGFloat = 0
    for (idx, c) in children.enumerated() {
      if _suiIsFlexibleH(c, depth: depth + 1) {
        sizes.append(CGSize(width: 0, height: rect.size.height))
        flexIndices.append(idx)
      } else {
        let s = _suiMeasure(c, proposal: ProposedViewSize(width: nil, height: rect.size.height), mounted: mounted, depth: depth + 1)
        sizes.append(s)
        fixedW += s.width
      }
    }
    let remW = max(0, rect.size.width - fixedW - totalSpacing)
    let perFlex = flexIndices.isEmpty ? 0 : remW / CGFloat(flexIndices.count)
    for idx in flexIndices {
      let s = _suiMeasure(children[idx], proposal: ProposedViewSize(width: perFlex, height: rect.size.height), mounted: mounted, depth: depth + 1)
      sizes[idx] = _suiSafeSize(perFlex, min(rect.size.height, s.height))
    }
    var curX = rect.origin.x
    for (idx, c) in children.enumerated() {
      let s = sizes[idx]
      let oy = rect.origin.y + _suiAlignOffsetY(align, containerH: rect.size.height, childH: s.height)
      _suiCollectFrames(c, in: _suiSafeRect(curX, oy, s.width, s.height), mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
      curX += s.width + spacing
    }
  case .zstack(let align, let children):
    for c in children {
      let s = _suiMeasure(c, proposal: ProposedViewSize(rect.size), mounted: mounted, depth: depth + 1)
      let ox = rect.origin.x + _suiAlignOffsetX(align.horizontal, containerW: rect.size.width, childW: s.width)
      let oy = rect.origin.y + _suiAlignOffsetY(align.vertical, containerH: rect.size.height, childH: s.height)
      _suiCollectFrames(c, in: _suiSafeRect(ox, oy, s.width, s.height), mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
    }
  case .vgrid(let cols, _, let rawSpacing, let children):
    let spacing = max(0, _suiFinite(rawSpacing, fallback: 8))
    let colCount = max(1, _suiGridColCount(cols, availableWidth: rect.size.width))
    let colW = max(1, (rect.size.width - CGFloat(colCount - 1) * spacing) / CGFloat(colCount))
    let rows = (children.count + colCount - 1) / colCount
    var curY = rect.origin.y
    for r in 0..<rows {
      var rowH: CGFloat = 0
      var rowSizes: [CGSize] = []
      for cIdx in 0..<colCount {
        let i = r * colCount + cIdx
        if i < children.count {
          let s = _suiMeasure(children[i], proposal: ProposedViewSize(width: colW, height: nil), mounted: mounted, depth: depth + 1)
          rowSizes.append(s)
          rowH = max(rowH, s.height)
        }
      }
      for cIdx in 0..<rowSizes.count {
        let i = r * colCount + cIdx
        let cellRect = _suiSafeRect(rect.origin.x + CGFloat(cIdx) * (colW + spacing), curY, colW, rowH)
        _suiCollectFrames(children[i], in: cellRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
      }
      curY += rowH + spacing
    }
  case .scroll(_, let child):
    let cs = _suiMeasure(child, proposal: ProposedViewSize(width: rect.size.width, height: nil), mounted: mounted, depth: depth + 1)
    let childRect = _suiSafeRect(rect.origin.x, rect.origin.y, max(rect.size.width, cs.width), max(rect.size.height, cs.height))
    _suiCollectFrames(child, in: childRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
  case .geometry(let makeNode):
    let proxy = GeometryProxy(size: rect.size, safeAreaInsets: safeAreaInsets, globalOrigin: rect.origin)
    _suiCollectFrames(makeNode(proxy), in: rect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
  case .customLayout(_, let placeFn, let children):
    var placed: [(Int, CGRect)] = []
    let nextDepth = depth + 1
    let subviews = LayoutSubviews(children.enumerated().map { idx, child in
      LayoutSubview(
        measure: { p in _suiMeasure(child, proposal: p, mounted: mounted, depth: nextDepth) },
        place: { pt, anchor, prop in
          let sz = _suiMeasure(child, proposal: prop, mounted: mounted, depth: nextDepth)
          let ox = _suiFinite(pt.x, fallback: 0) - _suiFinite(anchor.x, fallback: 0) * sz.width
          let oy = _suiFinite(pt.y, fallback: 0) - _suiFinite(anchor.y, fallback: 0) * sz.height
          placed.append((idx, _suiSafeRect(ox, oy, sz.width, sz.height)))
        }
      )
    })
    placeFn(rect, ProposedViewSize(rect.size), subviews)
    for (idx, r) in placed {
      _suiCollectFrames(children[idx], in: r, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: nextDepth)
    }
  case .fixedFrame(let rawW, let rawH, let align, let child):
    let fw = rawW.map { max(0, _suiFinite($0, fallback: 0)) } ?? rect.size.width
    let fh = rawH.map { max(0, _suiFinite($0, fallback: 0)) } ?? rect.size.height
    let ox = rect.origin.x + _suiAlignOffsetX(align.horizontal, containerW: rect.size.width, childW: fw)
    let oy = rect.origin.y + _suiAlignOffsetY(align.vertical, containerH: rect.size.height, childH: fh)
    _suiCollectFrames(child, in: _suiSafeRect(ox, oy, fw, fh), mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
  case .flexFrame(let minW, _, let maxW, let minH, _, let maxH, let align, let child):
    var fw = rect.size.width
    if let mw = maxW, mw.isFinite { fw = min(fw, max(0, mw)) }
    if let mn = minW, mn.isFinite { fw = max(fw, max(0, mn)) }
    var fh = rect.size.height
    if let mh = maxH, mh.isFinite { fh = min(fh, max(0, mh)) }
    if let mn = minH, mn.isFinite { fh = max(fh, max(0, mn)) }
    let ox = rect.origin.x + _suiAlignOffsetX(align.horizontal, containerW: rect.size.width, childW: fw)
    let oy = rect.origin.y + _suiAlignOffsetY(align.vertical, containerH: rect.size.height, childH: fh)
    _suiCollectFrames(child, in: _suiSafeRect(ox, oy, fw, fh), mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
  case .padding(let ins, let child):
    let t = _suiFinite(ins.top, fallback: 0)
    let l = _suiFinite(ins.leading, fallback: 0)
    let b = _suiFinite(ins.bottom, fallback: 0)
    let r = _suiFinite(ins.trailing, fallback: 0)
    let inner = _suiSafeRect(
      rect.origin.x + l,
      rect.origin.y + t,
      max(0, rect.size.width - l - r),
      max(0, rect.size.height - t - b)
    )
    _suiCollectFrames(child, in: inner, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
  case .styled(let st, let child):
    if st.backgroundColor != nil || st.borderWidth > 0 || st.cornerRadius > 0 || st.hidden || st.opacity < 1.0 {
      out.append(_SuiLaidOutItem(frame: rect, node: .styled(st, .empty)))
    }
    if !st.hidden {
      _suiCollectFrames(child, in: rect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
    }
  case .button(let title, let fg, let action, let child):
    out.append(_SuiLaidOutItem(frame: rect, node: .button(title: title, fg: fg, action: action, child: child != nil ? .empty : nil)))
    if let c = child {
      _suiCollectFrames(c, in: rect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
    }
  case .anchorCapture(let onRect, let child):
    onRect(rect)
    _suiCollectFrames(child, in: rect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
  case .overlay(let base, let ov, let align, let isBackground):
    if isBackground {
      /* Collect base first into temporary buffer so anchorPreference boxes populate before background reads them. */
      var baseOut: [_SuiLaidOutItem] = []
      _suiCollectFrames(base, in: rect, mounted: mounted, into: &baseOut, safeAreaInsets: safeAreaInsets, depth: depth + 1)
      let ovSize = _suiMeasure(ov, proposal: ProposedViewSize(rect.size), mounted: mounted, depth: depth + 1)
      let ox = rect.origin.x + _suiAlignOffsetX(align.horizontal, containerW: rect.size.width, childW: ovSize.width)
      let oy = rect.origin.y + _suiAlignOffsetY(align.vertical, containerH: rect.size.height, childH: ovSize.height)
      let ovRect = _suiSafeRect(ox, oy, ovSize.width, ovSize.height)
      _suiCollectFrames(ov, in: ovRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
      out.append(contentsOf: baseOut)
    } else {
      _suiCollectFrames(base, in: rect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
      let ovSize = _suiMeasure(ov, proposal: ProposedViewSize(rect.size), mounted: mounted, depth: depth + 1)
      let ox = rect.origin.x + _suiAlignOffsetX(align.horizontal, containerW: rect.size.width, childW: ovSize.width)
      let oy = rect.origin.y + _suiAlignOffsetY(align.vertical, containerH: rect.size.height, childH: ovSize.height)
      let ovRect = _suiSafeRect(ox, oy, ovSize.width, ovSize.height)
      _suiCollectFrames(ov, in: ovRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
    }
  case .safeAreaInset(let edge, let sp, let inset, let base):
    switch edge {
    case .top:
      let insetSz = _suiMeasure(inset, proposal: ProposedViewSize(width: rect.size.width, height: nil), mounted: mounted, depth: depth + 1)
      let insetH = min(rect.size.height, insetSz.height)
      let consumed = insetH > 0 ? min(rect.size.height, insetH + sp) : 0
      let baseRect = _suiSafeRect(rect.origin.x, rect.origin.y + consumed, rect.size.width, max(0, rect.size.height - consumed))
      let insetRect = _suiSafeRect(rect.origin.x, rect.origin.y, rect.size.width, insetH)
      _suiCollectFrames(base, in: baseRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
      _suiCollectFrames(inset, in: insetRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
    case .bottom:
      let insetSz = _suiMeasure(inset, proposal: ProposedViewSize(width: rect.size.width, height: nil), mounted: mounted, depth: depth + 1)
      let insetH = min(rect.size.height, insetSz.height)
      let consumed = insetH > 0 ? min(rect.size.height, insetH + sp) : 0
      let baseRect = _suiSafeRect(rect.origin.x, rect.origin.y, rect.size.width, max(0, rect.size.height - consumed))
      let insetRect = _suiSafeRect(rect.origin.x, rect.origin.y + rect.size.height - insetH, rect.size.width, insetH)
      _suiCollectFrames(base, in: baseRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
      _suiCollectFrames(inset, in: insetRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
    case .leading:
      let insetSz = _suiMeasure(inset, proposal: ProposedViewSize(width: nil, height: rect.size.height), mounted: mounted, depth: depth + 1)
      let insetW = min(rect.size.width, insetSz.width)
      let consumed = insetW > 0 ? min(rect.size.width, insetW + sp) : 0
      let baseRect = _suiSafeRect(rect.origin.x + consumed, rect.origin.y, max(0, rect.size.width - consumed), rect.size.height)
      let insetRect = _suiSafeRect(rect.origin.x, rect.origin.y, insetW, rect.size.height)
      _suiCollectFrames(base, in: baseRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
      _suiCollectFrames(inset, in: insetRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
    case .trailing:
      let insetSz = _suiMeasure(inset, proposal: ProposedViewSize(width: nil, height: rect.size.height), mounted: mounted, depth: depth + 1)
      let insetW = min(rect.size.width, insetSz.width)
      let consumed = insetW > 0 ? min(rect.size.width, insetW + sp) : 0
      let baseRect = _suiSafeRect(rect.origin.x, rect.origin.y, max(0, rect.size.width - consumed), rect.size.height)
      let insetRect = _suiSafeRect(rect.origin.x + rect.size.width - insetW, rect.origin.y, insetW, rect.size.height)
      _suiCollectFrames(base, in: baseRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
      _suiCollectFrames(inset, in: insetRect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
    }
  case .lifecycle(_, _, _, let child), .task(_, _, _, let child):
    out.append(_SuiLaidOutItem(frame: rect, node: node))
    _suiCollectFrames(child, in: rect, mounted: mounted, into: &out, safeAreaInsets: safeAreaInsets, depth: depth + 1)
  default:
    out.append(_SuiLaidOutItem(frame: rect, node: node))
  }
}

/* --- Shared Thread-Safe Host Core (Zero Retain Cycles, Coalesced Updates) --- */

internal final class _SuiWeakObjRef {
  internal weak var obj: AnyObject?
  internal init(_ obj: AnyObject) {
    self.obj = obj
  }
}

internal let kSuiMaxRenderPasses: Int = 16

internal final class _SuiHostCore: _SuiInvalidationHost {
  private let _lock = _SuiLock()
  private var _stateSlots: [String: AnyObject] = [:]
  private var _stateObjects: [String: AnyObject] = [:]
  private var _obsSubs: [ObjectIdentifier: (weak: _SuiWeakObjRef, canc: AnyCancellable)] = [:]
  private var _passObsIds: Set<ObjectIdentifier> = []
  private var _viewSubs: [String: (box: AnyObject, canc: AnyCancellable)] = [:]
  private var _passSubKeys: Set<String> = []
  private var _activeTasks: [String: Task<Void, Never>] = [:]
  private var _prevValues: [String: Any] = [:]
  private var _appearedKeys: Set<String> = []
  private var _disappearCallbacks: [String: () -> Void] = [:]

  internal var _mountedReps: [String: (view: AnyObject, coordinator: Any, dismantle: (AnyObject, Any) -> Void, isUIKit: Bool)] = [:]
  internal var _chromeSubviews: [AnyObject] = []
  internal var _lastLaidOut: [_SuiLaidOutItem] = []
  internal var _renderCount: Int = 0
  private var _isDirty: Bool = true
  private var _isRendering: Bool = false
  private var _updateScheduled: Bool = false
  private var _lastIsUIKit: Bool = false

  internal var _onTriggerRender: (() -> Void)?

  internal init() {}

  internal func _suiStateSlot<V>(
    key: String,
    existing: AnyLocation<V>?,
    initial: () -> V
  ) -> AnyLocation<V> {
    if let hit = _lock.withLock({ _stateSlots[key] as? AnyLocation<V> }) {
      return hit
    }
    let created: AnyLocation<V> = existing ?? _SuiBoxLocation<V>(initial())
    created._attach(host: self)
    var discard: AnyObject? = nil
    let winner: AnyLocation<V> = _lock.withLock {
      if let hit = _stateSlots[key] as? AnyLocation<V> {
        discard = created
        return hit
      }
      _stateSlots[key] = created
      return created
    }
    _ = discard
    return winner
  }

  internal func _suiStateObject<T: ObservableObject>(key: String, create: () -> T) -> T {
    if let hit = _lock.withLock({ _stateObjects[key] as? T }) {
      return hit
    }
    let created = create()
    var discard: AnyObject? = nil
    let winner: T = _lock.withLock {
      if let hit = _stateObjects[key] as? T {
        discard = created
        return hit
      }
      _stateObjects[key] = created
      return created
    }
    _ = discard
    return winner
  }

  internal func _suiTrackObservable<T: ObservableObject>(_ object: T) {
    let oid = ObjectIdentifier(object)
    var staleCanc: AnyCancellable? = nil
    let needsSub = _lock.withLock { () -> Bool in
      _passObsIds.insert(oid)
      if let entry = _obsSubs[oid] {
        if entry.weak.obj === object {
          return false
        }
        staleCanc = _obsSubs.removeValue(forKey: oid)?.canc
      }
      return true
    }
    staleCanc?.cancel()
    staleCanc = nil
    guard needsSub else { return }

    let canc = object.objectWillChange.sink { [weak self] _ in
      // ObservableObject.objectWillChange fires in willSet; always defer to next
      // main-queue turn so @Published mutations have committed before re-render!
      self?._suiScheduleDeferredInvalidation()
    }
    let weakRef = _SuiWeakObjRef(object)
    var racedCanc: AnyCancellable? = nil
    _lock.withLock {
      if let prev = _obsSubs[oid] {
        if prev.weak.obj === object {
          racedCanc = canc
          return
        }
        racedCanc = prev.canc
      }
      _obsSubs[oid] = (weakRef, canc)
    }
    racedCanc?.cancel()
  }

  internal func _registerSubscription<Output>(
    key: String,
    action: @escaping (Output) -> Void,
    make: (_SuiSubActionBox<Output>) -> AnyCancellable
  ) {
    var oldAction: ((Output) -> Void)? = nil
    let existingBox: _SuiSubActionBox<Output>? = _lock.withLock {
      _passSubKeys.insert(key)
      return _viewSubs[key]?.box as? _SuiSubActionBox<Output>
    }
    if let box = existingBox {
      oldAction = box.action
      box.action = action
      _ = oldAction
      return
    }
    let box = _SuiSubActionBox<Output>(action)
    let canc = make(box)
    var racedCanc: AnyCancellable? = nil
    var racedBox: AnyObject? = nil
    _lock.withLock {
      if let prev = _viewSubs[key] {
        racedCanc = canc
        racedBox = box
        _ = prev
      } else {
        _viewSubs[key] = (box, canc)
      }
    }
    racedCanc?.cancel()
    _ = racedBox
  }

  internal func _checkValueChange<V: Equatable>(key: String, current: V, action: (V) -> Void) {
    // Snapshot under lock; run user Equatable.== and drop previous values outside lock!
    let prevAny: Any? = _lock.withLock { _prevValues[key] }
    let changed: Bool
    if let prev = prevAny as? V {
      if prev == current {
        return
      }
      changed = true
    } else {
      changed = false
    }
    let dropped: Any? = _lock.withLock {
      return _prevValues.updateValue(current, forKey: key)
    }
    _ = dropped
    if changed {
      action(current)
    }
  }

  internal func _suiScheduleDeferredInvalidation() {
    let shouldSchedule = _lock.withLock { () -> Bool in
      _isDirty = true
      if _updateScheduled { return false }
      _updateScheduled = true
      return true
    }
    guard shouldSchedule else { return }
    let ptr = Unmanaged.passRetained(self).toOpaque()
    kido_sui_main_async({ raw in
      guard let raw = raw else { return }
      let core = Unmanaged<_SuiHostCore>.fromOpaque(raw).takeRetainedValue()
      let fn = core._lock.withLock { () -> (() -> Void)? in
        core._updateScheduled = false
        return core._onTriggerRender
      }
      fn?()
    }, ptr)
  }

  internal func _suiScheduleInvalidation() {
    let (shouldRunNow, shouldScheduleAsync, cb): (Bool, Bool, (() -> Void)?) = _lock.withLock {
      _isDirty = true
      if _isRendering {
        // Active render loop will pick up _isDirty on its next bounded pass.
        return (false, false, nil)
      }
      if _updateScheduled {
        return (false, false, nil)
      }
      if kido_sui_is_main_thread() {
        return (true, false, _onTriggerRender)
      }
      _updateScheduled = true
      return (false, true, nil)
    }
    if shouldRunNow {
      cb?()
    } else if shouldScheduleAsync {
      let ptr = Unmanaged.passRetained(self).toOpaque()
      kido_sui_main_async({ raw in
        guard let raw = raw else { return }
        let core = Unmanaged<_SuiHostCore>.fromOpaque(raw).takeRetainedValue()
        let fn = core._lock.withLock { () -> (() -> Void)? in
          core._updateScheduled = false
          return core._onTriggerRender
        }
        fn?()
      }, ptr)
    }
  }

  internal func _evaluateAndLayout<Content: View>(
    rootView: Content,
    bounds: CGRect,
    env: EnvironmentValues,
    containerView: AnyObject,
    isUIKit: Bool,
    safeAreaInsets: EdgeInsets = EdgeInsets()
  ) {
    let canEnter = _lock.withLock { () -> Bool in
      if _isRendering {
        _isDirty = true
        return false
      }
      _isRendering = true
      _isDirty = false
      return true
    }
    guard canEnter else { return }

    var pass = 0
    var overflowDirty = false
    while true {
      pass += 1
      _runSingleRenderPass(
        rootView: rootView,
        bounds: bounds,
        env: env,
        containerView: containerView,
        isUIKit: isUIKit,
        safeAreaInsets: safeAreaInsets
      )
      let shouldContinue: Bool = _lock.withLock {
        if _isDirty && pass < kSuiMaxRenderPasses {
          _isDirty = false
          return true
        }
        if _isDirty {
          overflowDirty = true
        }
        _isRendering = false
        return false
      }
      if !shouldContinue {
        break
      }
    }
    if overflowDirty {
      _suiScheduleDeferredInvalidation()
    }
  }

  private func _runSingleRenderPass<Content: View>(
    rootView: Content,
    bounds: CGRect,
    env: EnvironmentValues,
    containerView: AnyObject,
    isUIKit: Bool,
    safeAreaInsets: EdgeInsets = EdgeInsets()
  ) {
    _lastIsUIKit = isUIKit
    _lock.withLock {
      _passObsIds.removeAll(keepingCapacity: true)
      _passSubKeys.removeAll(keepingCapacity: true)
    }

    let ctx = _SuiEvalContext(host: self, env: env)
    let tree = _SuiContextStack.withContext(ctx) {
      _suiEvaluateView(rootView, in: ctx)
    }

    // Prune observable and SubscriptionView subscriptions no longer in the active tree.
    let (deadObsCancs, deadViewSubs): ([AnyCancellable], [(box: AnyObject, canc: AnyCancellable)]) = _lock.withLock {
      var obsOut: [AnyCancellable] = []
      let deadOids = _obsSubs.keys.filter { !_passObsIds.contains($0) || _obsSubs[$0]?.weak.obj == nil }
      for oid in deadOids {
        if let e = _obsSubs.removeValue(forKey: oid) { obsOut.append(e.canc) }
      }
      var viewOut: [(box: AnyObject, canc: AnyCancellable)] = []
      let deadKeys = _viewSubs.keys.filter { !_passSubKeys.contains($0) }
      for k in deadKeys {
        if let e = _viewSubs.removeValue(forKey: k) { viewOut.append(e) }
      }
      return (obsOut, viewOut)
    }
    for c in deadObsCancs { c.cancel() }
    for e in deadViewSubs { e.canc.cancel() }

    var repSnapshots: [String: (AnyObject, Any)] = [:]
    for (k, v) in _mountedReps {
      repSnapshots[k] = (v.view, v.coordinator)
    }

    var items: [_SuiLaidOutItem] = []
    _suiCollectFrames(tree, in: bounds, mounted: repSnapshots, into: &items, safeAreaInsets: safeAreaInsets)
    _lastLaidOut = items
    _renderCount &+= 1

    // Remove previous ephemeral chrome views (NEVER detaching live representables!).
    for oldChrome in _chromeSubviews {
      if isUIKit { kido_sui_ui_remove_subview(oldChrome) }
      else { kido_sui_ak_remove_subview(oldChrome) }
    }
    _chromeSubviews.removeAll(keepingCapacity: true)

    var seenReps: Set<String> = []
    var seenLifecycle: Set<String> = []
    var seenTasks: Set<String> = []
    var appearToFire: [() -> Void] = []

    // Walk items in exact back-to-front paint order:
    //  - New chrome views append to the front.
    //  - Existing mounted representables are brought to the current front in place
    //    (zero removeFromSuperview/recreation on UIKit), preventing background chrome
    //    from ever occluding live GPU/PTY representables!
    for item in items {
      switch item.node {
      case .representable(let ops):
        seenReps.insert(ops.key)
        if let existing = _mountedReps[ops.key] {
          ops.updateView(existing.view, existing.coordinator)
          if ops.isUIKit {
            kido_sui_ui_set_frame(existing.view, item.frame)
            kido_sui_ui_bring_to_front(containerView, existing.view)
          } else {
            kido_sui_ak_set_frame(existing.view, item.frame)
            kido_sui_ak_bring_to_front(containerView, existing.view)
          }
        } else {
          let pair = ops.makeView()
          _mountedReps[ops.key] = (pair.view, pair.coordinator, ops.dismantleView, ops.isUIKit)
          if ops.isUIKit {
            kido_sui_ui_set_frame(pair.view, item.frame)
            kido_sui_ui_add_subview(containerView, pair.view)
          } else {
            kido_sui_ak_set_frame(pair.view, item.frame)
            kido_sui_ak_add_subview(containerView, pair.view)
          }
        }

      case .lifecycle(let key, let onAppear, let onDisappear, _):
        seenLifecycle.insert(key)
        if let d = onDisappear { _disappearCallbacks[key] = d }
        if !_appearedKeys.contains(key) {
          _appearedKeys.insert(key)
          if let a = onAppear { appearToFire.append(a) }
        }

      case .task(let key, let prio, let act, _):
        seenTasks.insert(key)
        let shouldSpawn = _lock.withLock { _activeTasks[key] == nil }
        if shouldSpawn {
          let t = Task<Void, Never>(priority: prio) { await act() }
          var racedTask: Task<Void, Never>? = nil
          _lock.withLock {
            if _activeTasks[key] == nil {
              _activeTasks[key] = t
            } else {
              racedTask = t
            }
          }
          racedTask?.cancel()
        }

      case .text(let s, let font, let col, let lineLim, let align):
        let rgba = col._resolvedRGBA(in: env.colorScheme)
        let safeLimit = _suiClampInt32(max(0, lineLim ?? 0))
        let safePt = Double(max(1, _suiFinite(font.provider.size, fallback: 14)))
        let alignIdx: Int32
        switch align {
        case .center: alignIdx = 1
        case .trailing: alignIdx = 2
        default: alignIdx = 0
        }
        let v: AnyObject? = isUIKit
          ? kido_sui_ui_make_label_ex(item.frame, s, safePt, font.provider.weightIdx, font.provider.designIdx, rgba, safeLimit, alignIdx)
          : kido_sui_ak_make_label(item.frame, s, safePt, font.provider.weightIdx, rgba)
        if let v = v {
          if isUIKit { kido_sui_ui_add_subview(containerView, v) }
          else { kido_sui_ak_add_subview(containerView, v) }
          _chromeSubviews.append(v)
        }

      case .color(let col):
        let rgba = col._resolvedRGBA(in: env.colorScheme)
        let v: AnyObject? = isUIKit
          ? kido_sui_ui_make_box(item.frame, rgba, 0, 1, false)
          : kido_sui_ak_make_box(item.frame, rgba, 0, 1, false)
        if let v = v {
          if isUIKit { kido_sui_ui_add_subview(containerView, v) }
          else { kido_sui_ak_add_subview(containerView, v) }
          _chromeSubviews.append(v)
        }

      case .shape(let col, let rad, let isCircle, let strokeW):
        let rgba = col._resolvedRGBA(in: env.colorScheme)
        let clear = kido_sui_rgba_t(r: 0, g: 0, b: 0, a: 0)
        let halfMin = min(item.frame.size.width, item.frame.size.height) * 0.5
        let safeRad = max(0, _suiFinite(rad, fallback: 0))
        let effectiveRad = isCircle ? Double(halfMin) : Double(min(safeRad, halfMin))
        let v: AnyObject?
        if isUIKit {
          if strokeW > 0 {
            v = kido_sui_ui_make_styled_box(item.frame, clear, rgba, Double(strokeW), effectiveRad, 1, false, false)
          } else {
            v = kido_sui_ui_make_styled_box(item.frame, rgba, clear, 0, effectiveRad, 1, false, false)
          }
        } else {
          v = kido_sui_ak_make_box(item.frame, strokeW > 0 ? clear : rgba, effectiveRad, 1, false)
        }
        if let v = v {
          if isUIKit { kido_sui_ui_add_subview(containerView, v) }
          else { kido_sui_ak_add_subview(containerView, v) }
          _chromeSubviews.append(v)
        }

      case .styled(let st, _):
        if st.backgroundColor != nil || st.borderWidth > 0 {
          let clear = kido_sui_rgba_t(r: 0, g: 0, b: 0, a: 0)
          let bgRgba = st.backgroundColor?._resolvedRGBA(in: env.colorScheme) ?? clear
          let bdRgba = st.borderColor?._resolvedRGBA(in: env.colorScheme) ?? clear
          let halfMin = min(item.frame.size.width, item.frame.size.height) * 0.5
          let rad = st.isCircle
            ? Double(halfMin)
            : Double(min(max(0, _suiFinite(st.cornerRadius, fallback: 0)), halfMin))
          let op = max(0.0, min(1.0, _suiFiniteD(st.opacity, fallback: 1.0)))
          let v: AnyObject? = isUIKit
            ? kido_sui_ui_make_styled_box(item.frame, bgRgba, bdRgba, Double(st.borderWidth), rad, op, st.hidden, false)
            : kido_sui_ak_make_box(item.frame, bgRgba, rad, op, st.hidden)
          if let v = v {
            if isUIKit { kido_sui_ui_add_subview(containerView, v) }
            else { kido_sui_ak_add_subview(containerView, v) }
            _chromeSubviews.append(v)
          }
        }

      case .button(let title, let fg, let action, let child):
        let rgba = fg._resolvedRGBA(in: env.colorScheme)
        let v: AnyObject? = isUIKit
          ? kido_sui_ui_make_button_ex(item.frame, title, rgba, child != nil, action)
          : kido_sui_ak_make_button(item.frame, title, action)
        if let v = v {
          if isUIKit { kido_sui_ui_add_subview(containerView, v) }
          else { kido_sui_ak_add_subview(containerView, v) }
          _chromeSubviews.append(v)
        }

      case .toggle(let title, let binding):
        if isUIKit {
          let v = kido_sui_ui_make_button(item.frame, title, Color.primary._resolvedRGBA(in: env.colorScheme)) {
            binding.wrappedValue.toggle()
          }
          if let v = v {
            kido_sui_ui_add_subview(containerView, v)
            _chromeSubviews.append(v)
          }
        } else {
          let v = kido_sui_ak_make_toggle(item.frame, title, binding.wrappedValue) { newVal in
            binding.wrappedValue = newVal
          }
          if let v = v {
            kido_sui_ak_add_subview(containerView, v)
            _chromeSubviews.append(v)
          }
        }

      case .textField(let ph, let binding):
        let v: AnyObject? = isUIKit
          ? kido_sui_ui_make_textfield(item.frame, binding.wrappedValue, ph) { cstr in
              binding.wrappedValue = String(cString: cstr)
            }
          : kido_sui_ak_make_textfield(item.frame, binding.wrappedValue, ph) { cstr in
              binding.wrappedValue = String(cString: cstr)
            }
        if let v = v {
          if isUIKit { kido_sui_ui_add_subview(containerView, v) }
          else { kido_sui_ak_add_subview(containerView, v) }
          _chromeSubviews.append(v)
        }

      case .image(let img, let tint, let pt):
        if isUIKit {
          var drawFrame = item.frame
          guard drawFrame.size.width > 0 && drawFrame.size.height > 0 else { continue }
          let rgba = tint._resolvedRGBA(in: env.colorScheme)
          if !img.provider.resizable {
            let side = min(pt, min(drawFrame.size.width, drawFrame.size.height))
            guard side > 0 else { continue }
            drawFrame = _suiSafeRect(
              drawFrame.origin.x + (drawFrame.size.width - side) * 0.5,
              drawFrame.origin.y + (drawFrame.size.height - side) * 0.5,
              side,
              side
            )
          }
          if let v = kido_sui_ui_make_image_tinted(drawFrame, img.provider.nativeImage, img.provider.systemName, rgba) {
            kido_sui_ui_add_subview(containerView, v)
            _chromeSubviews.append(v)
          }
        }

      case .divider:
        let rgba = kido_sui_rgba_t(r: 0.5, g: 0.5, b: 0.55, a: 0.35)
        let v: AnyObject? = isUIKit
          ? kido_sui_ui_make_box(item.frame, rgba, 0, 1, false)
          : kido_sui_ak_make_box(item.frame, rgba, 0, 1, false)
        if let v = v {
          if isUIKit { kido_sui_ui_add_subview(containerView, v) }
          else { kido_sui_ak_add_subview(containerView, v) }
          _chromeSubviews.append(v)
        }

      default:
        break
      }
    }

    // Dismantle representables removed from the view tree.
    let removedRepKeys = _mountedReps.keys.filter { !seenReps.contains($0) }
    for key in removedRepKeys {
      if let entry = _mountedReps.removeValue(forKey: key) {
        entry.dismantle(entry.view, entry.coordinator)
        if entry.isUIKit { kido_sui_ui_remove_subview(entry.view) }
        else { kido_sui_ak_remove_subview(entry.view) }
      }
    }

    // Cancel .task handles that disappeared from the view tree (outside lock!).
    let deadTasks: [Task<Void, Never>] = _lock.withLock {
      var out: [Task<Void, Never>] = []
      let removed = _activeTasks.keys.filter { !seenTasks.contains($0) }
      for k in removed {
        if let t = _activeTasks.removeValue(forKey: k) { out.append(t) }
      }
      return out
    }
    for t in deadTasks { t.cancel() }

    // Fire disappear for removed lifecycle nodes.
    let removedLC = _appearedKeys.filter { !seenLifecycle.contains($0) }
    for key in removedLC {
      _appearedKeys.remove(key)
      let cb = _disappearCallbacks.removeValue(forKey: key)
      cb?()
    }

    // Fire appear callbacks outside lock.
    for cb in appearToFire {
      cb()
    }

    if !isUIKit {
      kido_sui_ak_set_needs_display(containerView)
    }
  }

  internal func _measure<Content: View>(rootView: Content, in size: CGSize, env: EnvironmentValues) -> CGSize {
    let ctx = _SuiEvalContext(host: self, env: env)
    let tree = _SuiContextStack.withContext(ctx) {
      _suiEvaluateView(rootView, in: ctx)
    }
    var repSnapshots: [String: (AnyObject, Any)] = [:]
    for (k, v) in _mountedReps {
      repSnapshots[k] = (v.view, v.coordinator)
    }
    let w: CGFloat? = size.width.isFinite && size.width > 0 ? size.width : nil
    let h: CGFloat? = size.height.isFinite && size.height > 0 ? size.height : nil
    return _suiMeasure(tree, proposal: ProposedViewSize(width: w, height: h), mounted: repSnapshots)
  }

  internal func _teardown() {
    let (obsCancs, viewSubs, tasks, slots, objs, prevs, oldTrigger): (
      [AnyCancellable],
      [(box: AnyObject, canc: AnyCancellable)],
      [Task<Void, Never>],
      [String: AnyObject],
      [String: AnyObject],
      [String: Any],
      (() -> Void)?
    ) = _lock.withLock {
      let oc = _obsSubs.values.map { $0.canc }; _obsSubs.removeAll()
      let vs = Array(_viewSubs.values); _viewSubs.removeAll()
      let ts = Array(_activeTasks.values); _activeTasks.removeAll()
      let s = _stateSlots; _stateSlots.removeAll()
      let o = _stateObjects; _stateObjects.removeAll()
      let p = _prevValues; _prevValues.removeAll()
      _passObsIds.removeAll()
      _passSubKeys.removeAll()
      let tr = _onTriggerRender; _onTriggerRender = nil
      _isDirty = false
      _isRendering = false
      _updateScheduled = false
      return (oc, vs, ts, s, o, p, tr)
    }
    for c in obsCancs { c.cancel() }
    for e in viewSubs { e.canc.cancel() }
    for t in tasks { t.cancel() }
    _ = (slots, objs, prevs, oldTrigger)

    let reps = _mountedReps
    _mountedReps.removeAll()
    for (_, entry) in reps {
      entry.dismantle(entry.view, entry.coordinator)
      if entry.isUIKit { kido_sui_ui_remove_subview(entry.view) }
      else { kido_sui_ak_remove_subview(entry.view) }
    }

    let chromes = _chromeSubviews
    _chromeSubviews.removeAll()
    for v in chromes {
      if _lastIsUIKit { kido_sui_ui_remove_subview(v) }
      else { kido_sui_ak_remove_subview(v) }
    }

    _lastLaidOut.removeAll()

    let disappears = Array(_disappearCallbacks.values)
    _disappearCallbacks.removeAll()
    _appearedKeys.removeAll()
    for cb in disappears { cb() }
  }
}

/* --- macOS NSHostingView & NSHostingController --- */

open class NSHostingView<Content: View>: NSView {
  internal let _core = _SuiHostCore()
  internal var _env = EnvironmentValues(_empty: ())

  public var rootView: Content {
    didSet {
      _core._suiScheduleInvalidation()
    }
  }

  public required init(rootView: Content) {
    self.rootView = rootView
    super.init(frame: CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: 320, height: 240)))
    _core._onTriggerRender = { [weak self] in
      self?._renderNow()
    }
    _renderNow()
  }

  public required init?(coder aDecoder: NSCoder) {
    fatalError("init(coder:) has not been implemented for NSHostingView")
  }

  deinit {
    _core._teardown()
  }

  open override var isFlipped: Bool {
    return true
  }

  open override func layout() {
    super.layout()
    _renderNow()
  }

  open override func setFrameSize(_ newSize: CGSize) {
    super.setFrameSize(newSize)
    _renderNow()
  }

  public func sizeThatFits(in size: CGSize) -> CGSize {
    return _core._measure(rootView: rootView, in: size, env: _env)
  }

  internal func _renderNow() {
    let b = CGRect(origin: CGPoint(x: 0, y: 0), size: self.bounds.size)
    _core._evaluateAndLayout(rootView: rootView, bounds: b, env: _env, containerView: self, isUIKit: false)
  }
}

open class NSHostingController<Content: View>: NSViewController {
  public var rootView: Content {
    get { return _hostingView.rootView }
    set { _hostingView.rootView = newValue }
  }

  private let _hostingView: NSHostingView<Content>

  public init(rootView: Content) {
    self._hostingView = NSHostingView(rootView: rootView)
    super.init(nibName: nil, bundle: nil)
  }

  public required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented for NSHostingController")
  }

  open override func loadView() {
    self.view = _hostingView
  }

  public func sizeThatFits(in size: CGSize) -> CGSize {
    return _hostingView.sizeThatFits(in: size)
  }
}

/* --- Mac Catalyst / UIKit UIHostingController --- */

open class UIHostingController<Content: View>: UIViewController {
  internal let _core = _SuiHostCore()
  internal var _env = EnvironmentValues(_empty: ())
  private var _sizingOptions: UIHostingControllerSizingOptions = []

  public var rootView: Content {
    didSet {
      _core._suiScheduleInvalidation()
    }
  }

  open var sizingOptions: UIHostingControllerSizingOptions {
    get { return _sizingOptions }
    set { _sizingOptions = newValue }
  }

  public init(rootView: Content) {
    self.rootView = rootView
    super.init(nibName: nil, bundle: nil)
    _core._onTriggerRender = { [weak self] in
      self?._renderNow()
    }
  }

  public required override init?(coder aDecoder: NSCoder) {
    fatalError("init(coder:) has not been implemented for UIHostingController")
  }

  deinit {
    _core._teardown()
  }

  open override func loadView() {
    let v = UIView(frame: CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: 800, height: 600)))
    self.view = v
    _renderNow()
  }

  open override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    _renderNow()
  }

  @objc open func viewSafeAreaInsetsDidChange() {
    _renderNow()
  }

  open func sizeThatFits(in size: CGSize) -> CGSize {
    return _core._measure(rootView: rootView, in: size, env: _env)
  }

  internal func _renderNow() {
    guard self.isViewLoaded else { return }
    _env.colorScheme = kido_sui_ui_is_dark_mode() ? .dark : .light
    let hostView = self.view
    let b = CGRect(origin: CGPoint(x: 0, y: 0), size: hostView.bounds.size)
    var saT: Double = 0, saL: Double = 0, saB: Double = 0, saR: Double = 0
    kido_sui_ui_get_safe_area_insets(hostView, &saT, &saL, &saB, &saR)
    let edgeSa = EdgeInsets(top: CGFloat(saT), leading: CGFloat(saL), bottom: CGFloat(saB), trailing: CGFloat(saR))
    _core._evaluateAndLayout(
      rootView: rootView,
      bounds: b,
      env: _env,
      containerView: hostView,
      isUIKit: true,
      safeAreaInsets: edgeSa
    )
    if _sizingOptions.contains(.preferredContentSize) {
      let sz = sizeThatFits(in: b.size)
      self.preferredContentSize = sz
    }
  }
}

/* --- App.main() Scene Launcher --- */

internal func _suiLaunchScene<S: Scene>(_ scene: S, depth: Int = 0) {
  guard depth < kSuiMaxDepth else { return }
  if let wg = scene as? any _SuiWindowGroupLauncher {
    wg._launch()
    return
  }
  if S.Body.self != Never.self {
    _suiLaunchScene(scene.body, depth: depth + 1)
  }
}

internal protocol _SuiWindowGroupLauncher {
  func _launch()
}

extension WindowGroup: _SuiWindowGroupLauncher {
  internal func _launch() {
    let host = NSHostingView(rootView: content())
    kido_sui_ak_run_app(host, title, 800, 600)
  }
}
