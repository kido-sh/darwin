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
}

public protocol NSViewControllerRepresentable: View where Self.Body == Never {
  associatedtype NSViewControllerType: NSViewController
  associatedtype Coordinator = Void
  func makeNSViewController(context: Self.Context) -> Self.NSViewControllerType
  func updateNSViewController(_ nsViewController: Self.NSViewControllerType, context: Self.Context)
  static func dismantleNSViewController(_ nsViewController: Self.NSViewControllerType, coordinator: Self.Coordinator)
  func makeCoordinator() -> Self.Coordinator
  typealias Context = NSViewControllerRepresentableContext<Self>
}

extension NSViewControllerRepresentable {
  public static func dismantleNSViewController(_ nsViewController: Self.NSViewControllerType, coordinator: Self.Coordinator) {}
  public var body: Never { fatalError("NSViewControllerRepresentable.body should never be called") }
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
}

public protocol UIViewControllerRepresentable: View where Self.Body == Never {
  associatedtype UIViewControllerType: UIViewController
  associatedtype Coordinator = Void
  func makeUIViewController(context: Self.Context) -> Self.UIViewControllerType
  func updateUIViewController(_ uiViewController: Self.UIViewControllerType, context: Self.Context)
  static func dismantleUIViewController(_ uiViewController: Self.UIViewControllerType, coordinator: Self.Coordinator)
  func makeCoordinator() -> Self.Coordinator
  typealias Context = UIViewControllerRepresentableContext<Self>
}

extension UIViewControllerRepresentable {
  public static func dismantleUIViewController(_ uiViewController: Self.UIViewControllerType, coordinator: Self.Coordinator) {}
  public var body: Never { fatalError("UIViewControllerRepresentable.body should never be called") }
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
  internal var allowsHitTesting: Bool = true
  internal var backgroundColor: Color? = nil
}

internal indirect enum _SuiNode {
  case empty
  case group([_SuiNode])
  case text(String, Font, Color, Int?)
  case color(Color)
  case shape(color: Color, cornerRadius: CGFloat, isCircle: Bool)
  case image(Image)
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
  case representable(_SuiRepOps)
  case lifecycle(key: String, onAppear: (() -> Void)?, onDisappear: (() -> Void)?, child: _SuiNode)
}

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
    ctx.push("id_\(id.hashValue)")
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
    var nodes: [_SuiNode] = []
    for (idx, v) in items.enumerated() {
      ctx.push("arr_\(idx)")
      nodes.append(_suiEvaluateView(v, in: ctx))
      ctx.pop()
    }
    return .group(nodes)
  }
}

extension TupleView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let mirror = Mirror(reflecting: value)
    if mirror.children.isEmpty {
      if let v = value as? any View {
        return _suiEvalExistential(v, in: ctx)
      }
      return .empty
    }
    var nodes: [_SuiNode] = []
    for (idx, child) in mirror.children.enumerated() {
      ctx.push("tup_\(idx)")
      if let v = child.value as? any View {
        nodes.append(_suiEvalExistential(v, in: ctx))
      }
      ctx.pop()
    }
    return .group(nodes)
  }
}

extension ForEach: _SuiViewEvaluator where Content: View {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    var nodes: [_SuiNode] = []
    for el in data {
      let idVal = _idProvider(el)
      ctx.push("fe_\(idVal.hashValue)")
      nodes.append(_suiEvaluateView(content(el), in: ctx))
      ctx.pop()
    }
    return .group(nodes)
  }
}

extension Text: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let font = _resolvedFont ?? ctx.env.font ?? .body
    let color = _resolvedColor ?? ctx.env.foregroundColor ?? .primary
    return .text(_plainString, font, color, ctx.env.lineLimit)
  }
}

extension Color: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return .color(self)
  }
}

extension Image: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    return .image(self)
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
    if let rr = shape as? RoundedRectangle {
      return .shape(color: col, cornerRadius: rr.cornerSize.width, isCircle: false)
    }
    if shape is Circle {
      return .shape(color: col, cornerRadius: 0, isCircle: true)
    }
    if shape is Capsule {
      return .shape(color: col, cornerRadius: 9999, isCircle: false)
    }
    return .shape(color: col, cornerRadius: 0, isCircle: false)
  }
}

extension Button: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    let fg = ctx.env.tint?._color(in: ctx.env) ?? ctx.env.tintColor ?? ctx.env.foregroundColor ?? .accentColor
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
    return .hstack(.center, 8, [_suiEvaluateView(label, in: ctx), .shape(color: selection.wrappedValue, cornerRadius: 4, isCircle: false)])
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
    var items: [_SuiNode] = []
    let h = _suiEvaluateView(header, in: ctx)
    if case .empty = h {} else { items.append(h) }
    items.append(contentsOf: _suiFlatten(_suiEvaluateView(content, in: ctx)))
    let f = _suiEvaluateView(footer, in: ctx)
    if case .empty = f {} else { items.append(f) }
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
    let s = _suiEvaluateView(sidebar, in: ctx)
    let c = _suiEvaluateView(content, in: ctx)
    let d = _suiEvaluateView(detail, in: ctx)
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
    let hostWeak = ctx.host
    let pathSnap = ctx.pathStack
    let bodyFn = content
    return .geometry { proxy in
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

extension SubscriptionView: _SuiViewEvaluator {
  internal func _suiEval(in ctx: _SuiEvalContext) -> _SuiNode {
    if let core = ctx.host as? _SuiHostCore {
      let key = ctx.nextPropKey("sub")
      core._registerSubscription(key: key) { [publisher, action] in
        publisher.sink { val in
          action(val)
        }
      }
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
      let baseNode = _suiEvaluateView(content, in: ctx)
      return _suiEvaluateView(modifier.body(content: _ViewModifier_Content(baseNode)), in: ctx)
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
    if let rr = shape as? RoundedRectangle {
      st.cornerRadius = rr.cornerSize.width
    } else if shape is Capsule || shape is Circle {
      st.cornerRadius = 9999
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
    if let rr = shape as? RoundedRectangle { st.cornerRadius = rr.cornerSize.width }
    return .styled(st, contentEval(ctx))
  }
}

extension _InsettableBackgroundShapeModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    var st = _SuiStyleProps()
    st.backgroundColor = style._suiColor(in: ctx.env)
    if let rr = shape as? RoundedRectangle { st.cornerRadius = rr.cornerSize.width }
    return .styled(st, contentEval(ctx))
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
    let bg = _suiEvaluateView(background, in: ctx)
    let base = contentEval(ctx)
    return .overlay(base: base, overlay: bg, alignment: alignment, isBackground: true)
  }
}

extension _OverlayModifier: _SuiModifierEvaluator {
  internal func _suiApply(to contentEval: (_SuiEvalContext) -> _SuiNode, in ctx: _SuiEvalContext) -> _SuiNode {
    let base = contentEval(ctx)
    let ov = _suiEvaluateView(overlay, in: ctx)
    return .overlay(base: base, overlay: ov, alignment: alignment, isBackground: false)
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
    let child = contentEval(ctx)
    if let tap = onTap {
      return .button(title: _suiExtractText(from: child) ?? "", fg: ctx.env.foregroundColor ?? .primary, action: tap, child: child)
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

internal func _suiEvalExistential(_ v: any View, in ctx: _SuiEvalContext) -> _SuiNode {
  return _suiEvaluateView(v, in: ctx)
}

internal func _suiEvaluateView<V: View>(_ view: V, in ctx: _SuiEvalContext) -> _SuiNode {
  if let host = ctx.host {
    let mirror = Mirror(reflecting: view)
    for child in mirror.children {
      if let binder = child.value as? any _SuiDynamicPropertyBinder {
        binder._suiBindToHost(host)
      }
    }
  }
  if let eval = view as? any _SuiViewEvaluator {
    return eval._suiEval(in: ctx)
  }
  if let nsRep = view as? any NSViewRepresentable {
    return _suiEvalNSRep(nsRep, in: ctx)
  }
  if let uiRep = view as? any UIViewRepresentable {
    return _suiEvalUIRep(uiRep, in: ctx)
  }
  if V.Body.self == Never.self {
    return .empty
  }
  ctx.push(String(describing: V.self))
  defer { ctx.pop() }
  return _suiEvaluateView(view.body, in: ctx)
}

internal func _suiFlatten(_ node: _SuiNode) -> [_SuiNode] {
  switch node {
  case .empty:
    return []
  case .group(let children):
    var out: [_SuiNode] = []
    for c in children {
      out.append(contentsOf: _suiFlatten(c))
    }
    return out
  default:
    return [node]
  }
}

internal func _suiExtractText(from node: _SuiNode) -> String? {
  switch node {
  case .text(let s, _, _, _): return s
  case .group(let cs), .vstack(_, _, let cs), .hstack(_, _, let cs), .zstack(_, let cs):
    for c in cs {
      if let s = _suiExtractText(from: c) { return s }
    }
    return nil
  case .fixedFrame(_, _, _, let c), .flexFrame(_, _, _, _, _, _, _, let c),
       .padding(_, let c), .styled(_, let c), .lifecycle(_, _, _, let c),
       .overlay(let c, _, _, _):
    return _suiExtractText(from: c)
  default:
    return nil
  }
}

/* --- Recursive Geometry Measurement & Layout Solver --- */

internal struct _SuiLaidOutItem {
  internal let frame: CGRect
  internal let node: _SuiNode
}

internal func _suiIsFlexible(_ node: _SuiNode) -> Bool {
  switch node {
  case .spacer, .color, .shape, .geometry, .scroll:
    return true
  case .flexFrame(_, _, let maxW, _, _, let maxH, _, _):
    return maxW == .infinity || maxH == .infinity
  case .styled(_, let c), .lifecycle(_, _, _, let c), .padding(_, let c):
    return _suiIsFlexible(c)
  default:
    return false
  }
}

internal func _suiMeasure(_ node: _SuiNode, proposal: ProposedViewSize, mounted: [String: (AnyObject, Any)]) -> CGSize {
  let propW = proposal.width ?? 320
  let propH = proposal.height ?? 240
  switch node {
  case .empty:
    return CGSize(width: 0, height: 0)
  case .group(let children):
    var w: CGFloat = 0
    var h: CGFloat = 0
    for c in children {
      let s = _suiMeasure(c, proposal: proposal, mounted: mounted)
      w = max(w, s.width)
      h = max(h, s.height)
    }
    return CGSize(width: w, height: h)
  case .text(let str, let font, _, _):
    let pt = font.provider.size
    let estW = min(propW, max(pt * 0.6, CGFloat(str.count) * pt * 0.58))
    let lines = max(1, Int((Double(CGFloat(str.count) * pt * 0.58) / max(1.0, Double(propW))).rounded(.up)))
    let estH = CGFloat(lines) * (pt * 1.35)
    return CGSize(width: estW, height: estH)
  case .color, .shape:
    return CGSize(width: proposal.width ?? 10, height: proposal.height ?? 10)
  case .image(let img):
    if img.provider.resizable {
      return CGSize(width: proposal.width ?? 24, height: proposal.height ?? 24)
    }
    return CGSize(width: 20, height: 20)
  case .spacer(let minLen):
    let m = minLen ?? 8
    return CGSize(width: m, height: m)
  case .divider:
    return CGSize(width: proposal.width ?? 10, height: 1)
  case .button(let title, _, _, let child):
    if let c = child {
      let cs = _suiMeasure(c, proposal: proposal, mounted: mounted)
      return CGSize(width: max(cs.width, 24), height: max(cs.height, 22))
    }
    return CGSize(width: max(44, CGFloat(title.count) * 8.5 + 16), height: 28)
  case .toggle(let title, _):
    return CGSize(width: max(60, CGFloat(title.count) * 8.5 + 36), height: 26)
  case .textField(_, _):
    return CGSize(width: min(propW, 200), height: 28)
  case .progress:
    return CGSize(width: min(propW, 120), height: 20)
  case .vstack(_, let spacing, let children):
    if children.isEmpty { return CGSize(width: 0, height: 0) }
    var totalH: CGFloat = CGFloat(max(0, children.count - 1)) * spacing
    var maxW: CGFloat = 0
    for c in children {
      let s = _suiMeasure(c, proposal: ProposedViewSize(width: proposal.width, height: nil), mounted: mounted)
      maxW = max(maxW, s.width)
      totalH += s.height
    }
    return CGSize(width: maxW, height: totalH)
  case .hstack(_, let spacing, let children):
    if children.isEmpty { return CGSize(width: 0, height: 0) }
    var totalW: CGFloat = CGFloat(max(0, children.count - 1)) * spacing
    var maxH: CGFloat = 0
    for c in children {
      let s = _suiMeasure(c, proposal: ProposedViewSize(width: nil, height: proposal.height), mounted: mounted)
      totalW += s.width
      maxH = max(maxH, s.height)
    }
    return CGSize(width: totalW, height: maxH)
  case .zstack(_, let children):
    var maxW: CGFloat = 0
    var maxH: CGFloat = 0
    for c in children {
      let s = _suiMeasure(c, proposal: proposal, mounted: mounted)
      maxW = max(maxW, s.width)
      maxH = max(maxH, s.height)
    }
    return CGSize(width: maxW, height: maxH)
  case .vgrid(let cols, _, let spacing, let children):
    let colCount = max(1, _suiGridColCount(cols, availableWidth: propW))
    let colW = max(1, (propW - CGFloat(colCount - 1) * spacing) / CGFloat(colCount))
    let rows = (children.count + colCount - 1) / colCount
    var totalH: CGFloat = CGFloat(max(0, rows - 1)) * spacing
    for r in 0..<rows {
      var rowH: CGFloat = 0
      for cIdx in 0..<colCount {
        let i = r * colCount + cIdx
        if i < children.count {
          let s = _suiMeasure(children[i], proposal: ProposedViewSize(width: colW, height: nil), mounted: mounted)
          rowH = max(rowH, s.height)
        }
      }
      totalH += rowH
    }
    return CGSize(width: propW, height: totalH)
  case .scroll(_, let child):
    let cs = _suiMeasure(child, proposal: proposal, mounted: mounted)
    return CGSize(width: proposal.width ?? cs.width, height: proposal.height ?? cs.height)
  case .geometry:
    return CGSize(width: propW, height: propH)
  case .customLayout(let measureFn, _, let children):
    let subviews = LayoutSubviews(children.map { child in
      LayoutSubview(
        measure: { p in _suiMeasure(child, proposal: p, mounted: mounted) },
        place: { _, _, _ in }
      )
    })
    return measureFn(proposal, subviews)
  case .fixedFrame(let w, let h, _, let child):
    let subProp = ProposedViewSize(width: w ?? proposal.width, height: h ?? proposal.height)
    let cs = _suiMeasure(child, proposal: subProp, mounted: mounted)
    return CGSize(width: w ?? cs.width, height: h ?? cs.height)
  case .flexFrame(let minW, let idealW, let maxW, let minH, let idealH, let maxH, _, let child):
    var subW = proposal.width ?? idealW
    if let mw = maxW, let sw = subW { subW = min(sw, mw) }
    if let mn = minW, let sw = subW { subW = max(sw, mn) }
    var subH = proposal.height ?? idealH
    if let mh = maxH, let sh = subH { subH = min(sh, mh) }
    if let mn = minH, let sh = subH { subH = max(sh, mn) }
    let cs = _suiMeasure(child, proposal: ProposedViewSize(width: subW, height: subH), mounted: mounted)
    var rw = cs.width
    if let mn = minW { rw = max(rw, mn) }
    if let mw = maxW {
      if mw == .infinity, let pw = proposal.width { rw = max(rw, pw) }
      else { rw = min(rw, mw) }
    }
    var rh = cs.height
    if let mn = minH { rh = max(rh, mn) }
    if let mh = maxH {
      if mh == .infinity, let ph = proposal.height { rh = max(rh, ph) }
      else { rh = min(rh, mh) }
    }
    return CGSize(width: rw, height: rh)
  case .padding(let ins, let child):
    let subW = proposal.width.map { max(0, $0 - ins.leading - ins.trailing) }
    let subH = proposal.height.map { max(0, $0 - ins.top - ins.bottom) }
    let cs = _suiMeasure(child, proposal: ProposedViewSize(width: subW, height: subH), mounted: mounted)
    return CGSize(width: cs.width + ins.leading + ins.trailing, height: cs.height + ins.top + ins.bottom)
  case .styled(_, let child), .lifecycle(_, _, _, let child), .overlay(let child, _, _, _):
    return _suiMeasure(child, proposal: proposal, mounted: mounted)
  case .representable(let ops):
    if let pair = mounted[ops.key], let sz = ops.sizeThatFits(proposal, pair.0, pair.1) {
      return sz
    }
    return CGSize(width: propW, height: propH)
  }
}

internal func _suiGridColCount(_ cols: [GridItem], availableWidth: CGFloat) -> Int {
  guard !cols.isEmpty else { return 1 }
  if cols.count == 1, case .adaptive(let minW, _) = cols[0].size {
    return max(1, Int(availableWidth / max(1, minW)))
  }
  return cols.count
}

internal func _suiAlignOffsetX(_ alignment: HorizontalAlignment, containerW: CGFloat, childW: CGFloat) -> CGFloat {
  switch alignment.key._rawBits {
  case AlignmentKey._leadingBits: return 0
  case AlignmentKey._trailingBits: return max(0, containerW - childW)
  default: return (containerW - childW) * 0.5
  }
}

internal func _suiAlignOffsetY(_ alignment: VerticalAlignment, containerH: CGFloat, childH: CGFloat) -> CGFloat {
  switch alignment.key._rawBits {
  case AlignmentKey._topBits: return 0
  case AlignmentKey._bottomBits: return max(0, containerH - childH)
  default: return (containerH - childH) * 0.5
  }
}

internal func _suiCollectFrames(
  _ node: _SuiNode,
  in rect: CGRect,
  mounted: [String: (AnyObject, Any)],
  into out: inout [_SuiLaidOutItem]
) {
  switch node {
  case .empty:
    return
  case .group(let children):
    for c in children {
      _suiCollectFrames(c, in: rect, mounted: mounted, into: &out)
    }
  case .vstack(let align, let spacing, let children):
    guard !children.isEmpty else { return }
    let totalSpacing = CGFloat(max(0, children.count - 1)) * spacing
    var sizes: [CGSize] = []
    var flexIndices: [Int] = []
    var fixedH: CGFloat = 0
    for (idx, c) in children.enumerated() {
      if _suiIsFlexible(c) {
        sizes.append(CGSize(width: rect.size.width, height: 0))
        flexIndices.append(idx)
      } else {
        let s = _suiMeasure(c, proposal: ProposedViewSize(width: rect.size.width, height: nil), mounted: mounted)
        sizes.append(s)
        fixedH += s.height
      }
    }
    let remH = max(0, rect.size.height - fixedH - totalSpacing)
    let perFlex = flexIndices.isEmpty ? 0 : remH / CGFloat(flexIndices.count)
    for idx in flexIndices {
      let s = _suiMeasure(children[idx], proposal: ProposedViewSize(width: rect.size.width, height: perFlex), mounted: mounted)
      sizes[idx] = CGSize(width: min(rect.size.width, s.width), height: perFlex)
    }
    var curY = rect.origin.y
    for (idx, c) in children.enumerated() {
      let s = sizes[idx]
      let ox = rect.origin.x + _suiAlignOffsetX(align, containerW: rect.size.width, childW: s.width)
      _suiCollectFrames(c, in: CGRect(origin: CGPoint(x: ox, y: curY), size: s), mounted: mounted, into: &out)
      curY += s.height + spacing
    }
  case .hstack(let align, let spacing, let children):
    guard !children.isEmpty else { return }
    let totalSpacing = CGFloat(max(0, children.count - 1)) * spacing
    var sizes: [CGSize] = []
    var flexIndices: [Int] = []
    var fixedW: CGFloat = 0
    for (idx, c) in children.enumerated() {
      if _suiIsFlexible(c) {
        sizes.append(CGSize(width: 0, height: rect.size.height))
        flexIndices.append(idx)
      } else {
        let s = _suiMeasure(c, proposal: ProposedViewSize(width: nil, height: rect.size.height), mounted: mounted)
        sizes.append(s)
        fixedW += s.width
      }
    }
    let remW = max(0, rect.size.width - fixedW - totalSpacing)
    let perFlex = flexIndices.isEmpty ? 0 : remW / CGFloat(flexIndices.count)
    for idx in flexIndices {
      let s = _suiMeasure(children[idx], proposal: ProposedViewSize(width: perFlex, height: rect.size.height), mounted: mounted)
      sizes[idx] = CGSize(width: perFlex, height: min(rect.size.height, s.height))
    }
    var curX = rect.origin.x
    for (idx, c) in children.enumerated() {
      let s = sizes[idx]
      let oy = rect.origin.y + _suiAlignOffsetY(align, containerH: rect.size.height, childH: s.height)
      _suiCollectFrames(c, in: CGRect(origin: CGPoint(x: curX, y: oy), size: s), mounted: mounted, into: &out)
      curX += s.width + spacing
    }
  case .zstack(let align, let children):
    for c in children {
      let s = _suiMeasure(c, proposal: ProposedViewSize(rect.size), mounted: mounted)
      let ox = rect.origin.x + _suiAlignOffsetX(align.horizontal, containerW: rect.size.width, childW: s.width)
      let oy = rect.origin.y + _suiAlignOffsetY(align.vertical, containerH: rect.size.height, childH: s.height)
      _suiCollectFrames(c, in: CGRect(origin: CGPoint(x: ox, y: oy), size: s), mounted: mounted, into: &out)
    }
  case .vgrid(let cols, _, let spacing, let children):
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
          let s = _suiMeasure(children[i], proposal: ProposedViewSize(width: colW, height: nil), mounted: mounted)
          rowSizes.append(s)
          rowH = max(rowH, s.height)
        }
      }
      for cIdx in 0..<rowSizes.count {
        let i = r * colCount + cIdx
        let cellRect = CGRect(
          origin: CGPoint(x: rect.origin.x + CGFloat(cIdx) * (colW + spacing), y: curY),
          size: CGSize(width: colW, height: rowH)
        )
        _suiCollectFrames(children[i], in: cellRect, mounted: mounted, into: &out)
      }
      curY += rowH + spacing
    }
  case .scroll(_, let child):
    let cs = _suiMeasure(child, proposal: ProposedViewSize(width: rect.size.width, height: nil), mounted: mounted)
    let childRect = CGRect(origin: rect.origin, size: CGSize(width: max(rect.size.width, cs.width), height: max(rect.size.height, cs.height)))
    _suiCollectFrames(child, in: childRect, mounted: mounted, into: &out)
  case .geometry(let makeNode):
    let proxy = GeometryProxy(size: rect.size, globalOrigin: rect.origin)
    _suiCollectFrames(makeNode(proxy), in: rect, mounted: mounted, into: &out)
  case .customLayout(_, let placeFn, let children):
    var placed: [(Int, CGRect)] = []
    let subviews = LayoutSubviews(children.enumerated().map { idx, child in
      LayoutSubview(
        measure: { p in _suiMeasure(child, proposal: p, mounted: mounted) },
        place: { pt, anchor, prop in
          let sz = _suiMeasure(child, proposal: prop, mounted: mounted)
          let ox = pt.x - anchor.x * sz.width
          let oy = pt.y - anchor.y * sz.height
          placed.append((idx, CGRect(origin: CGPoint(x: ox, y: oy), size: sz)))
        }
      )
    })
    placeFn(rect, ProposedViewSize(rect.size), subviews)
    for (idx, r) in placed {
      _suiCollectFrames(children[idx], in: r, mounted: mounted, into: &out)
    }
  case .fixedFrame(let w, let h, let align, let child):
    let fw = w ?? rect.size.width
    let fh = h ?? rect.size.height
    let ox = rect.origin.x + _suiAlignOffsetX(align.horizontal, containerW: rect.size.width, childW: fw)
    let oy = rect.origin.y + _suiAlignOffsetY(align.vertical, containerH: rect.size.height, childH: fh)
    _suiCollectFrames(child, in: CGRect(origin: CGPoint(x: ox, y: oy), size: CGSize(width: fw, height: fh)), mounted: mounted, into: &out)
  case .flexFrame(let minW, _, let maxW, let minH, _, let maxH, let align, let child):
    var fw = rect.size.width
    if let mw = maxW, mw != .infinity { fw = min(fw, mw) }
    if let mn = minW { fw = max(fw, mn) }
    var fh = rect.size.height
    if let mh = maxH, mh != .infinity { fh = min(fh, mh) }
    if let mn = minH { fh = max(fh, mn) }
    let ox = rect.origin.x + _suiAlignOffsetX(align.horizontal, containerW: rect.size.width, childW: fw)
    let oy = rect.origin.y + _suiAlignOffsetY(align.vertical, containerH: rect.size.height, childH: fh)
    _suiCollectFrames(child, in: CGRect(origin: CGPoint(x: ox, y: oy), size: CGSize(width: fw, height: fh)), mounted: mounted, into: &out)
  case .padding(let ins, let child):
    let inner = CGRect(
      origin: CGPoint(x: rect.origin.x + ins.leading, y: rect.origin.y + ins.top),
      size: CGSize(
        width: max(0, rect.size.width - ins.leading - ins.trailing),
        height: max(0, rect.size.height - ins.top - ins.bottom)
      )
    )
    _suiCollectFrames(child, in: inner, mounted: mounted, into: &out)
  case .styled(let st, let child):
    if st.backgroundColor != nil || st.cornerRadius > 0 || st.hidden || st.opacity < 1.0 {
      out.append(_SuiLaidOutItem(frame: rect, node: .styled(st, .empty)))
    }
    if !st.hidden {
      _suiCollectFrames(child, in: rect, mounted: mounted, into: &out)
    }
  case .overlay(let base, let ov, let align, let isBackground):
    let ovSize = _suiMeasure(ov, proposal: ProposedViewSize(rect.size), mounted: mounted)
    let ox = rect.origin.x + _suiAlignOffsetX(align.horizontal, containerW: rect.size.width, childW: ovSize.width)
    let oy = rect.origin.y + _suiAlignOffsetY(align.vertical, containerH: rect.size.height, childH: ovSize.height)
    let ovRect = CGRect(origin: CGPoint(x: ox, y: oy), size: ovSize)
    if isBackground {
      _suiCollectFrames(ov, in: ovRect, mounted: mounted, into: &out)
      _suiCollectFrames(base, in: rect, mounted: mounted, into: &out)
    } else {
      _suiCollectFrames(base, in: rect, mounted: mounted, into: &out)
      _suiCollectFrames(ov, in: ovRect, mounted: mounted, into: &out)
    }
  case .lifecycle(_, _, _, let child):
    out.append(_SuiLaidOutItem(frame: rect, node: node))
    _suiCollectFrames(child, in: rect, mounted: mounted, into: &out)
  default:
    out.append(_SuiLaidOutItem(frame: rect, node: node))
  }
}

/* --- Shared Thread-Safe Host Core (Zero Retain Cycles, Coalesced Updates) --- */

internal final class _SuiHostCore: _SuiInvalidationHost {
  private let _lock = _SuiLock()
  private var _stateSlots: [String: AnyObject] = [:]
  private var _stateObjects: [String: AnyObject] = [:]
  private var _trackedObjIds: Set<ObjectIdentifier> = []
  private var _cancellables: [AnyCancellable] = []
  private var _subKeys: Set<String> = []
  private var _prevValues: [String: Any] = [:]
  private var _appearedKeys: Set<String> = []
  private var _disappearCallbacks: [String: () -> Void] = [:]

  internal var _mountedReps: [String: (view: AnyObject, coordinator: Any, dismantle: (AnyObject, Any) -> Void, isUIKit: Bool)] = [:]
  internal var _chromeSubviews: [AnyObject] = []
  internal var _lastLaidOut: [_SuiLaidOutItem] = []
  internal var _renderCount: Int = 0
  internal var _isDirty: Bool = true
  private var _updateScheduled: Bool = false

  internal var _onTriggerRender: (() -> Void)?

  internal init() {}

  internal func _suiStateSlot<V>(key: String, initial: () -> V) -> AnyLocation<V> {
    if let existing = _lock.withLock({ _stateSlots[key] as? AnyLocation<V> }) {
      return existing
    }
    let created = _SuiBoxLocation<V>(initial())
    created._attach(host: self)
    let winner: AnyLocation<V> = _lock.withLock {
      if let existing = _stateSlots[key] as? AnyLocation<V> {
        return existing
      }
      _stateSlots[key] = created
      return created
    }
    return winner
  }

  internal func _suiStateObject<T: ObservableObject>(key: String, create: () -> T) -> T {
    if let existing = _lock.withLock({ _stateObjects[key] as? T }) {
      return existing
    }
    let created = create()
    let winner: T = _lock.withLock {
      if let existing = _stateObjects[key] as? T {
        return existing
      }
      _stateObjects[key] = created
      return created
    }
    return winner
  }

  internal func _suiTrackObservable<T: ObservableObject>(_ object: T) {
    let oid = ObjectIdentifier(object)
    let needsSub = _lock.withLock { () -> Bool in
      if _trackedObjIds.contains(oid) { return false }
      _trackedObjIds.insert(oid)
      return true
    }
    guard needsSub else { return }
    let canc = object.objectWillChange.sink { [weak self] _ in
      // ObservableObject.objectWillChange fires in willSet; always defer to next
      // main-queue turn so @Published mutations have committed before re-render!
      self?._suiScheduleDeferredInvalidation()
    }
    _lock.withLock {
      _cancellables.append(canc)
    }
  }

  internal func _registerSubscription(key: String, make: () -> AnyCancellable) {
    let needsSub = _lock.withLock { () -> Bool in
      if _subKeys.contains(key) { return false }
      _subKeys.insert(key)
      return true
    }
    guard needsSub else { return }
    let canc = make()
    _lock.withLock {
      _cancellables.append(canc)
    }
  }

  internal func _checkValueChange<V: Equatable>(key: String, current: V, action: (V) -> Void) {
    let changed: Bool = _lock.withLock {
      if let prev = _prevValues[key] as? V {
        if prev == current { return false }
        _prevValues[key] = current
        return true
      }
      _prevValues[key] = current
      return false
    }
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
    let shouldSchedule = _lock.withLock { () -> Bool in
      _isDirty = true
      if _updateScheduled { return false }
      _updateScheduled = true
      return true
    }
    guard shouldSchedule else { return }
    let cb = _lock.withLock { _onTriggerRender }
    if kido_sui_is_main_thread() {
      _lock.withLock { _updateScheduled = false }
      cb?()
    } else {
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
    isUIKit: Bool
  ) {
    let ctx = _SuiEvalContext(host: self, env: env)
    let tree = _SuiContextStack.withContext(ctx) {
      _suiEvaluateView(rootView, in: ctx)
    }

    var repSnapshots: [String: (AnyObject, Any)] = [:]
    for (k, v) in _mountedReps {
      repSnapshots[k] = (v.view, v.coordinator)
    }

    var items: [_SuiLaidOutItem] = []
    _suiCollectFrames(tree, in: bounds, mounted: repSnapshots, into: &items)
    _lastLaidOut = items
    _renderCount &+= 1
    _isDirty = false

    // Remove previous ephemeral chrome views (NEVER tearing down live representables!).
    for oldChrome in _chromeSubviews {
      if isUIKit { kido_sui_ui_remove_subview(oldChrome) }
      else { kido_sui_ak_remove_subview(oldChrome) }
    }
    _chromeSubviews.removeAll(keepingCapacity: true)

    var seenReps: Set<String> = []
    var seenLifecycle: Set<String> = []
    var appearToFire: [() -> Void] = []

    for item in items {
      switch item.node {
      case .representable(let ops):
        seenReps.insert(ops.key)
        if let existing = _mountedReps[ops.key] {
          // Live update in-place: zero view recreation, zero GPU layer disruption!
          ops.updateView(existing.view, existing.coordinator)
          if ops.isUIKit {
            kido_sui_ui_set_frame(existing.view, item.frame)
          } else {
            kido_sui_ak_apply_style(existing.view, item.frame, false, kido_sui_rgba_t(r: 0, g: 0, b: 0, a: 0), 0, 1, false, false)
          }
        } else {
          let pair = ops.makeView()
          _mountedReps[ops.key] = (pair.view, pair.coordinator, ops.dismantleView, ops.isUIKit)
          if ops.isUIKit {
            kido_sui_ui_set_frame(pair.view, item.frame)
            kido_sui_ui_add_subview(containerView, pair.view)
          } else {
            kido_sui_ak_apply_style(pair.view, item.frame, false, kido_sui_rgba_t(r: 0, g: 0, b: 0, a: 0), 0, 1, false, false)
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

      case .text(let s, let font, let col, let lineLim):
        let rgba = col._resolvedRGBA(in: env.colorScheme)
        let v: AnyObject? = isUIKit
          ? kido_sui_ui_make_label(item.frame, s, Double(font.provider.size), font.provider.weightIdx, rgba, Int32(lineLim ?? 0))
          : kido_sui_ak_make_label(item.frame, s, Double(font.provider.size), font.provider.weightIdx, rgba)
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

      case .shape(let col, let rad, let isCircle):
        let rgba = col._resolvedRGBA(in: env.colorScheme)
        let effectiveRad = isCircle ? Double(min(item.frame.size.width, item.frame.size.height) * 0.5)
          : Double(min(rad, min(item.frame.size.width, item.frame.size.height) * 0.5))
        let v: AnyObject? = isUIKit
          ? kido_sui_ui_make_box(item.frame, rgba, effectiveRad, 1, false)
          : kido_sui_ak_make_box(item.frame, rgba, effectiveRad, 1, false)
        if let v = v {
          if isUIKit { kido_sui_ui_add_subview(containerView, v) }
          else { kido_sui_ak_add_subview(containerView, v) }
          _chromeSubviews.append(v)
        }

      case .styled(let st, _):
        if let bg = st.backgroundColor {
          let rgba = bg._resolvedRGBA(in: env.colorScheme)
          let rad = Double(min(st.cornerRadius, min(item.frame.size.width, item.frame.size.height) * 0.5))
          let v: AnyObject? = isUIKit
            ? kido_sui_ui_make_box(item.frame, rgba, rad, st.opacity, st.hidden)
            : kido_sui_ak_make_box(item.frame, rgba, rad, st.opacity, st.hidden)
          if let v = v {
            if isUIKit { kido_sui_ui_add_subview(containerView, v) }
            else { kido_sui_ak_add_subview(containerView, v) }
            _chromeSubviews.append(v)
          }
        }

      case .button(let title, let fg, let action, _):
        let rgba = fg._resolvedRGBA(in: env.colorScheme)
        let v: AnyObject? = isUIKit
          ? kido_sui_ui_make_button(item.frame, title, rgba, action)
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

      case .image(let img):
        if isUIKit {
          if let v = kido_sui_ui_make_image(item.frame, img.provider.nativeImage, img.provider.systemName) {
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
    let (cancs, slots, objs, prevs): ([AnyCancellable], [String: AnyObject], [String: AnyObject], [String: Any]) = _lock.withLock {
      let c = _cancellables; _cancellables.removeAll()
      let s = _stateSlots; _stateSlots.removeAll()
      let o = _stateObjects; _stateObjects.removeAll()
      let p = _prevValues; _prevValues.removeAll()
      _trackedObjIds.removeAll()
      _subKeys.removeAll()
      _onTriggerRender = nil
      return (c, s, o, p)
    }
    for c in cancs { c.cancel() }
    _ = (slots, objs, prevs)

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
      kido_sui_ui_remove_subview(v)
      kido_sui_ak_remove_subview(v)
    }

    let disappears = Array(_disappearCallbacks.values)
    _disappearCallbacks.removeAll()
    _appearedKeys.removeAll()
    for cb in disappears { cb() }
  }
}

/* --- macOS NSHostingView & NSHostingController --- */

open class NSHostingView<Content: View>: NSView {
  internal let _core = _SuiHostCore()
  internal var _env = EnvironmentValues()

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
  internal var _env = EnvironmentValues()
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

  open func sizeThatFits(in size: CGSize) -> CGSize {
    return _core._measure(rootView: rootView, in: size, env: _env)
  }

  internal func _renderNow() {
    let hostView = self.view
    let b = CGRect(origin: CGPoint(x: 0, y: 0), size: hostView.bounds.size)
    _core._evaluateAndLayout(rootView: rootView, bounds: b, env: _env, containerView: hostView, isUIKit: true)
    if _sizingOptions.contains(.preferredContentSize) {
      let sz = sizeThatFits(in: b.size)
      self.preferredContentSize = sz
    }
  }
}

/* --- App.main() Scene Launcher --- */

internal func _suiLaunchScene<S: Scene>(_ scene: S) {
  if let wg = scene as? any _SuiWindowGroupLauncher {
    wg._launch()
    return
  }
  if S.Body.self != Never.self {
    _suiLaunchScene(scene.body)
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
