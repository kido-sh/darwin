/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Symbols.framework (macOS 14+ / iOS 17+ / Mac Catalyst)
 * SF Symbol effect descriptors and options.
 */

public struct SymbolEffectConfiguration: Hashable, Sendable {
  internal let _bits: UInt32
  internal init(_ bits: UInt32 = 0) { self._bits = bits }
}

public protocol SymbolEffect: Hashable, Sendable {
  var configuration: SymbolEffectConfiguration { get }
}

@_marker public protocol ContentTransitionSymbolEffect {}
@_marker public protocol DiscreteSymbolEffect {}
@_marker public protocol IndefiniteSymbolEffect {}
@_marker public protocol TransitionSymbolEffect {}

public struct SymbolEffectOptions: Hashable, Sendable {
  internal var _speed: Double
  internal var _repeatCount: Int?
  internal var _repeating: Bool

  internal init(speed: Double = 1.0, repeatCount: Int? = nil, repeating: Bool = false) {
    self._speed = speed
    self._repeatCount = repeatCount
    self._repeating = repeating
  }

  public static var `default`: SymbolEffectOptions {
    return SymbolEffectOptions()
  }

  public static var repeating: SymbolEffectOptions {
    return SymbolEffectOptions(repeating: true)
  }

  public static var nonRepeating: SymbolEffectOptions {
    return SymbolEffectOptions(repeating: false)
  }

  public static func speed(_ speed: Double) -> SymbolEffectOptions {
    return SymbolEffectOptions(speed: speed)
  }

  public func speed(_ speed: Double) -> SymbolEffectOptions {
    var copy = self
    copy._speed = speed
    return copy
  }

  public static func `repeat`(_ count: Int?) -> SymbolEffectOptions {
    return SymbolEffectOptions(repeatCount: count, repeating: count == nil)
  }

  public func `repeat`(_ count: Int?) -> SymbolEffectOptions {
    var copy = self
    copy._repeatCount = count
    copy._repeating = (count == nil)
    return copy
  }

  public var repeating: SymbolEffectOptions {
    var copy = self
    copy._repeating = true
    return copy
  }

  public var nonRepeating: SymbolEffectOptions {
    var copy = self
    copy._repeating = false
    copy._repeatCount = nil
    return copy
  }
}

public struct ReplaceSymbolEffect: SymbolEffect, ContentTransitionSymbolEffect {
  internal var _bits: UInt32

  public init() { self._bits = 0 }
  internal init(_ bits: UInt32) { self._bits = bits }

  public var configuration: SymbolEffectConfiguration {
    return SymbolEffectConfiguration(_bits)
  }

  public static var downUp: ReplaceSymbolEffect { ReplaceSymbolEffect(1) }
  public static var upUp: ReplaceSymbolEffect { ReplaceSymbolEffect(2) }
  public static var offUp: ReplaceSymbolEffect { ReplaceSymbolEffect(4) }
  public static var byLayer: ReplaceSymbolEffect { ReplaceSymbolEffect(8) }
  public static var wholeSymbol: ReplaceSymbolEffect { ReplaceSymbolEffect(16) }

  public var downUp: ReplaceSymbolEffect { ReplaceSymbolEffect(_bits | 1) }
  public var upUp: ReplaceSymbolEffect { ReplaceSymbolEffect(_bits | 2) }
  public var offUp: ReplaceSymbolEffect { ReplaceSymbolEffect(_bits | 4) }
  public var byLayer: ReplaceSymbolEffect { ReplaceSymbolEffect(_bits | 8) }
  public var wholeSymbol: ReplaceSymbolEffect { ReplaceSymbolEffect(_bits | 16) }
}

extension SymbolEffect where Self == ReplaceSymbolEffect {
  public static var replace: ReplaceSymbolEffect { ReplaceSymbolEffect() }
}

public struct AutomaticSymbolEffect: SymbolEffect, ContentTransitionSymbolEffect {
  public init() {}
  public var configuration: SymbolEffectConfiguration { SymbolEffectConfiguration(0) }
}

extension SymbolEffect where Self == AutomaticSymbolEffect {
  public static var automatic: AutomaticSymbolEffect { AutomaticSymbolEffect() }
}

public struct PulseSymbolEffect: SymbolEffect, DiscreteSymbolEffect, IndefiniteSymbolEffect {
  internal var _bits: UInt32
  public init() { self._bits = 0 }
  internal init(_ bits: UInt32) { self._bits = bits }
  public var configuration: SymbolEffectConfiguration { SymbolEffectConfiguration(_bits) }
  public var byLayer: PulseSymbolEffect { PulseSymbolEffect(_bits | 1) }
  public var wholeSymbol: PulseSymbolEffect { PulseSymbolEffect(_bits | 2) }
}

extension SymbolEffect where Self == PulseSymbolEffect {
  public static var pulse: PulseSymbolEffect { PulseSymbolEffect() }
}

public struct BounceSymbolEffect: SymbolEffect, DiscreteSymbolEffect {
  internal var _bits: UInt32
  public init() { self._bits = 0 }
  internal init(_ bits: UInt32) { self._bits = bits }
  public var configuration: SymbolEffectConfiguration { SymbolEffectConfiguration(_bits) }
  public var up: BounceSymbolEffect { BounceSymbolEffect(_bits | 1) }
  public var down: BounceSymbolEffect { BounceSymbolEffect(_bits | 2) }
  public var byLayer: BounceSymbolEffect { BounceSymbolEffect(_bits | 4) }
  public var wholeSymbol: BounceSymbolEffect { BounceSymbolEffect(_bits | 8) }
}

extension SymbolEffect where Self == BounceSymbolEffect {
  public static var bounce: BounceSymbolEffect { BounceSymbolEffect() }
}

public struct ScaleSymbolEffect: SymbolEffect, IndefiniteSymbolEffect {
  internal var _bits: UInt32
  public init() { self._bits = 0 }
  internal init(_ bits: UInt32) { self._bits = bits }
  public var configuration: SymbolEffectConfiguration { SymbolEffectConfiguration(_bits) }
  public var up: ScaleSymbolEffect { ScaleSymbolEffect(_bits | 1) }
  public var down: ScaleSymbolEffect { ScaleSymbolEffect(_bits | 2) }
  public var byLayer: ScaleSymbolEffect { ScaleSymbolEffect(_bits | 4) }
  public var wholeSymbol: ScaleSymbolEffect { ScaleSymbolEffect(_bits | 8) }
}

extension SymbolEffect where Self == ScaleSymbolEffect {
  public static var scale: ScaleSymbolEffect { ScaleSymbolEffect() }
}

public struct AppearSymbolEffect: SymbolEffect, TransitionSymbolEffect {
  internal var _bits: UInt32
  public init() { self._bits = 0 }
  internal init(_ bits: UInt32) { self._bits = bits }
  public var configuration: SymbolEffectConfiguration { SymbolEffectConfiguration(_bits) }
  public var up: AppearSymbolEffect { AppearSymbolEffect(_bits | 1) }
  public var down: AppearSymbolEffect { AppearSymbolEffect(_bits | 2) }
  public var byLayer: AppearSymbolEffect { AppearSymbolEffect(_bits | 4) }
  public var wholeSymbol: AppearSymbolEffect { AppearSymbolEffect(_bits | 8) }
}

extension SymbolEffect where Self == AppearSymbolEffect {
  public static var appear: AppearSymbolEffect { AppearSymbolEffect() }
}

public struct DisappearSymbolEffect: SymbolEffect, TransitionSymbolEffect {
  internal var _bits: UInt32
  public init() { self._bits = 0 }
  internal init(_ bits: UInt32) { self._bits = bits }
  public var configuration: SymbolEffectConfiguration { SymbolEffectConfiguration(_bits) }
  public var up: DisappearSymbolEffect { DisappearSymbolEffect(_bits | 1) }
  public var down: DisappearSymbolEffect { DisappearSymbolEffect(_bits | 2) }
  public var byLayer: DisappearSymbolEffect { DisappearSymbolEffect(_bits | 4) }
  public var wholeSymbol: DisappearSymbolEffect { DisappearSymbolEffect(_bits | 8) }
}

extension SymbolEffect where Self == DisappearSymbolEffect {
  public static var disappear: DisappearSymbolEffect { DisappearSymbolEffect() }
}
