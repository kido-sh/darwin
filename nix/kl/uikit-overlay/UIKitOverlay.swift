/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5/6 ABI-compatible Mac Catalyst UIKit overlay
 * (/System/iOSSupport/usr/lib/swift/libswiftUIKit.dylib).
 */

@_exported import UIKit
import CoreGraphics
import Foundation
import ObjectiveC

/* --- Geometry Value Conformances --- */

extension UIEdgeInsets: Equatable {
  public static func == (lhs: UIEdgeInsets, rhs: UIEdgeInsets) -> Bool {
    return lhs.top == rhs.top && lhs.left == rhs.left &&
      lhs.bottom == rhs.bottom && lhs.right == rhs.right
  }
}

extension NSDirectionalEdgeInsets: Equatable {
  public static func == (lhs: NSDirectionalEdgeInsets, rhs: NSDirectionalEdgeInsets) -> Bool {
    return lhs.top == rhs.top && lhs.leading == rhs.leading &&
      lhs.bottom == rhs.bottom && lhs.trailing == rhs.trailing
  }
}

extension UIOffset: Equatable {
  public static func == (lhs: UIOffset, rhs: UIOffset) -> Bool {
    return lhs.horizontal == rhs.horizontal && lhs.vertical == rhs.vertical
  }
}

/* --- UIPointerShape & UIPointerStyle --- */

public enum UIPointerShape {
  public static let defaultCornerRadius: CGFloat = 8.0

  case path(UIBezierPath)
  case roundedRect(CGRect, radius: CGFloat = UIPointerShape.defaultCornerRadius)
  case verticalBeam(length: CGFloat)
  case horizontalBeam(length: CGFloat)

  internal func _bridgeToObjC() -> __UIPointerShape {
    switch self {
    case .path(let bp):
      return __UIPointerShape(path: bp)
    case .roundedRect(let rect, let radius):
      return __UIPointerShape(roundedRect: rect, cornerRadius: radius.native)
    case .verticalBeam(let length):
      return __UIPointerShape.beam(withPreferredLength: length.native, axis: .vertical)
    case .horizontalBeam(let length):
      return __UIPointerShape.beam(withPreferredLength: length.native, axis: .horizontal)
    }
  }
}

extension UIPointerStyle {
  public convenience init(shape: UIPointerShape, constrainedAxes: UIAxis = []) {
    self.init(kidoShape: shape._bridgeToObjC(), constrainedAxes: constrainedAxes)
  }
}

/* --- UIFocusSystem --- */

extension UIFocusSystem {
  public class func focusSystem(for environment: UIFocusEnvironment) -> UIFocusSystem? {
    return self.__kidoFocusSystem(for: environment)
  }
}

/* --- UIAction / UICommand / UIKeyCommand / UIMenu / UIEditMenuConfiguration --- */

extension UIAction {
  public convenience init(
    title: String = "",
    image: UIImage? = nil,
    identifier: UIActionIdentifier? = nil,
    discoverabilityTitle: String? = nil,
    attributes: UIMenuElementAttributes = [],
    state: UIMenuElementState = .off,
    handler: @escaping (UIAction) -> Void
  ) {
    self.init(
      kidoTitle: title._bridgeToObjectiveC(),
      image: image,
      identifier: identifier,
      discoverabilityTitle: discoverabilityTitle?._bridgeToObjectiveC(),
      attributes: attributes,
      state: state,
      handler: handler
    )
  }
}

extension UICommand {
  public convenience init(
    title: String = "",
    image: UIImage? = nil,
    action: Selector,
    propertyList: Any? = nil,
    alternates: [UICommandAlternate] = [],
    discoverabilityTitle: String? = nil,
    attributes: UIMenuElementAttributes = [],
    state: UIMenuElementState = .off
  ) {
    self.init(
      kidoTitle: title._bridgeToObjectiveC(),
      image: image,
      action: action,
      propertyList: propertyList,
      alternates: alternates._bridgeToObjectiveC(),
      discoverabilityTitle: discoverabilityTitle?._bridgeToObjectiveC(),
      attributes: attributes,
      state: state
    )
  }
}

extension UIKeyCommand {
  public convenience init(
    title: String = "",
    image: UIImage? = nil,
    action: Selector,
    input: String,
    modifierFlags: UIKeyModifierFlags = [],
    propertyList: Any? = nil,
    alternates: [UICommandAlternate] = [],
    discoverabilityTitle: String? = nil,
    attributes: UIMenuElementAttributes = [],
    state: UIMenuElementState = .off
  ) {
    self.init(
      kidoTitle: title._bridgeToObjectiveC(),
      image: image,
      action: action,
      input: input._bridgeToObjectiveC(),
      modifierFlags: modifierFlags,
      propertyList: propertyList,
      alternates: alternates._bridgeToObjectiveC(),
      discoverabilityTitle: discoverabilityTitle?._bridgeToObjectiveC(),
      attributes: attributes,
      state: state
    )
  }
}

extension UIMenu {
  public convenience init(
    title: String = "",
    image: UIImage? = nil,
    identifier: UIMenuIdentifier? = nil,
    options: UIMenuOptions = [],
    children: [UIMenuElement] = []
  ) {
    self.init(
      kidoTitle: title._bridgeToObjectiveC(),
      subtitle: nil,
      image: image,
      identifier: identifier,
      options: options,
      preferredElementSize: .automatic,
      children: children._bridgeToObjectiveC()
    )
  }

  public convenience init(
    title: String = "",
    subtitle: String? = nil,
    image: UIImage? = nil,
    identifier: UIMenuIdentifier? = nil,
    options: UIMenuOptions = [],
    preferredElementSize: UIMenuElementSize = .automatic,
    children: [UIMenuElement] = []
  ) {
    self.init(
      kidoTitle: title._bridgeToObjectiveC(),
      subtitle: subtitle?._bridgeToObjectiveC(),
      image: image,
      identifier: identifier,
      options: options,
      preferredElementSize: preferredElementSize,
      children: children._bridgeToObjectiveC()
    )
  }
}

extension UIEditMenuConfiguration {
  public convenience init(identifier: AnyHashable?, sourcePoint: CGPoint) {
    let bridged: Any? = identifier?.base
    self.init(kidoIdentifier: bridged, sourcePoint: sourcePoint)
  }

  public var identifier: AnyHashable {
    let raw = self.__identifier
    if let s = raw as? NSString {
      return AnyHashable(String._unconditionallyBridgeFromObjectiveC(s))
    }
    if let h = raw as? AnyHashable {
      return h
    }
    return AnyHashable(ObjectIdentifier(raw as AnyObject))
  }
}
