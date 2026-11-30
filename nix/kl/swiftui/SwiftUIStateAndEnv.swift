/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room SwiftUI.framework state storage, property wrappers (@State,
 * @Binding, @ObservedObject, @StateObject, @AppStorage, @FocusState,
 * @GestureState, @Environment, @EnvironmentObject, @SceneStorage),
 * EnvironmentValues, PreferenceKey, Anchor, and ViewTraitKey.
 */

import Combine
import CoreGraphics
import Foundation
@_exported import KidoSwiftUIShim
@_implementationOnly import KidoSwiftUIHelpers

/* --- Internal DynamicProperty Host & Field Binders --- */

internal protocol _SuiDynamicPropertyBinder {
  func _suiBindToHost(_ host: any _SuiInvalidationHost)
}

extension State: _SuiDynamicPropertyBinder, _SuiFieldInjector {
  internal func _suiBindToHost(_ host: any _SuiInvalidationHost) {
    _location?._attach(host: host)
  }

  internal mutating func _suiBindInPlace(ctx: _SuiEvalContext, key: String) {
    guard let host = ctx.host else { return }
    let slot = host._suiStateSlot(key: key, existing: _location) { self._value }
    slot._attach(host: host)
    _location = slot
  }

  internal static func _suiBindAt(_ ptr: UnsafeMutableRawPointer, ctx: _SuiEvalContext, key: String) {
    ptr.assumingMemoryBound(to: Self.self).pointee._suiBindInPlace(ctx: ctx, key: key)
  }
}

extension Binding: _SuiDynamicPropertyBinder, _SuiFieldInjector {
  internal func _suiBindToHost(_ host: any _SuiInvalidationHost) {
    location._attach(host: host)
  }

  internal static func _suiBindAt(_ ptr: UnsafeMutableRawPointer, ctx: _SuiEvalContext, key: String) {
    _ = key
    if let host = ctx.host {
      ptr.assumingMemoryBound(to: Self.self).pointee.location._attach(host: host)
    }
  }
}

extension ObservedObject: _SuiDynamicPropertyBinder, _SuiFieldInjector {
  internal func _suiBindToHost(_ host: any _SuiInvalidationHost) {
    host._suiTrackObservable(wrappedValue)
  }

  internal static func _suiBindAt(_ ptr: UnsafeMutableRawPointer, ctx: _SuiEvalContext, key: String) {
    _ = key
    if let host = ctx.host {
      host._suiTrackObservable(ptr.assumingMemoryBound(to: Self.self).pointee.wrappedValue)
    }
  }
}

extension StateObject: _SuiDynamicPropertyBinder, _SuiFieldInjector {
  internal func _suiBindToHost(_ host: any _SuiInvalidationHost) {
    if case .object(let obs) = storage {
      host._suiTrackObservable(obs.wrappedValue)
    }
  }

  internal mutating func _suiBindInPlace(ctx: _SuiEvalContext, key: String) {
    guard let host = ctx.host else { return }
    switch storage {
    case .initially(let thunk):
      let obj = host._suiStateObject(key: key, create: thunk)
      host._suiTrackObservable(obj)
      storage = .object(ObservedObject(wrappedValue: obj))
    case .object(let obs):
      host._suiTrackObservable(obs.wrappedValue)
    }
  }

  internal static func _suiBindAt(_ ptr: UnsafeMutableRawPointer, ctx: _SuiEvalContext, key: String) {
    ptr.assumingMemoryBound(to: Self.self).pointee._suiBindInPlace(ctx: ctx, key: key)
  }
}

extension AppStorage: _SuiDynamicPropertyBinder, _SuiFieldInjector {
  internal func _suiBindToHost(_ host: any _SuiInvalidationHost) {
    location._attach(host: host)
  }

  internal static func _suiBindAt(_ ptr: UnsafeMutableRawPointer, ctx: _SuiEvalContext, key: String) {
    _ = key
    if let host = ctx.host {
      ptr.assumingMemoryBound(to: Self.self).pointee.location._attach(host: host)
    }
  }
}

extension SceneStorage: _SuiDynamicPropertyBinder, _SuiFieldInjector {
  internal func _suiBindToHost(_ host: any _SuiInvalidationHost) {
    _location?._attach(host: host)
  }

  internal mutating func _suiBindInPlace(ctx: _SuiEvalContext, key: String) {
    guard let host = ctx.host else { return }
    let slotKey = "scene.\(_key)#\(key)"
    let slot = host._suiStateSlot(key: slotKey, existing: _location) { self._value }
    slot._attach(host: host)
    _location = slot
  }

  internal static func _suiBindAt(_ ptr: UnsafeMutableRawPointer, ctx: _SuiEvalContext, key: String) {
    ptr.assumingMemoryBound(to: Self.self).pointee._suiBindInPlace(ctx: ctx, key: key)
  }
}

extension FocusState: _SuiDynamicPropertyBinder, _SuiFieldInjector {
  internal func _suiBindToHost(_ host: any _SuiInvalidationHost) {
    location?._attach(host: host)
  }

  internal mutating func _suiBindInPlace(ctx: _SuiEvalContext, key: String) {
    guard let host = ctx.host else { return }
    let slot = host._suiStateSlot(key: key, existing: location) { self.value }
    slot._attach(host: host)
    location = slot
  }

  internal static func _suiBindAt(_ ptr: UnsafeMutableRawPointer, ctx: _SuiEvalContext, key: String) {
    ptr.assumingMemoryBound(to: Self.self).pointee._suiBindInPlace(ctx: ctx, key: key)
  }
}

extension GestureState: _SuiDynamicPropertyBinder, _SuiFieldInjector {
  internal func _suiBindToHost(_ host: any _SuiInvalidationHost) {
    state._suiBindToHost(host)
  }

  internal static func _suiBindAt(_ ptr: UnsafeMutableRawPointer, ctx: _SuiEvalContext, key: String) {
    ptr.assumingMemoryBound(to: Self.self).pointee.state._suiBindInPlace(ctx: ctx, key: key)
  }
}

extension Environment: _SuiFieldInjector {
  internal static func _suiBindAt(_ ptr: UnsafeMutableRawPointer, ctx: _SuiEvalContext, key: String) {
    _ = key
    let typed = ptr.assumingMemoryBound(to: Self.self)
    if case .keyPath(let kp) = typed.pointee.content {
      typed.pointee.content = .value(ctx.env[keyPath: kp])
    }
  }
}

extension EnvironmentObject: _SuiFieldInjector {
  internal static func _suiBindAt(_ ptr: UnsafeMutableRawPointer, ctx: _SuiEvalContext, key: String) {
    _ = key
    let typed = ptr.assumingMemoryBound(to: Self.self)
    if let obj = ctx.env[keyPath: ObjectType.environmentStore] {
      typed.pointee._store = obj
      typed.pointee._seed &+= 1
      ctx.host?._suiTrackObservable(obj)
    } else if let existing = typed.pointee._store {
      ctx.host?._suiTrackObservable(existing)
    }
  }
}

/* --- DynamicProperty Protocol (Exact Apple Requirement Order) --- */

public protocol DynamicProperty {
  static func _makeProperty<V>(
    in buffer: inout _DynamicPropertyBuffer,
    container: _GraphValue<V>,
    fieldOffset: Int,
    inputs: inout _GraphInputs
  )
  static var _propertyBehaviors: UInt32 { get }
  static var _propertyStorageSize: Int? { get }
  mutating func update()
}

extension DynamicProperty {
  public static func _makeProperty<V>(
    in buffer: inout _DynamicPropertyBuffer,
    container: _GraphValue<V>,
    fieldOffset: Int,
    inputs: inout _GraphInputs
  ) {}
  public static var _propertyBehaviors: UInt32 { return 0 }
  public static var _propertyStorageSize: Int? { return nil }
  public mutating func update() {}
}

/* --- AnyLocation Storage Graph (Thread-Safe, Weak-Host Invalidation) --- */

open class AnyLocationBase: @unchecked Sendable {
  internal let _lock = _SuiLock()
  private var _listeners: [_SuiWeakHostBox] = []

  internal init() {}

  internal func _attach(host: any _SuiInvalidationHost) {
    let targetId = ObjectIdentifier(host)
    _lock.withLock {
      _listeners.removeAll { $0.host == nil }
      if !_listeners.contains(where: { $0.host.map(ObjectIdentifier.init) == targetId }) {
        _listeners.append(_SuiWeakHostBox(host))
      }
    }
  }

  internal func _notifyHosts() {
    let hosts: [any _SuiInvalidationHost] = _lock.withLock {
      _listeners.removeAll { $0.host == nil }
      return _listeners.compactMap { $0.host }
    }
    for h in hosts {
      h._suiScheduleInvalidation()
    }
  }
}

open class AnyLocation<Value>: AnyLocationBase, @unchecked Sendable {
  internal override init() {
    super.init()
  }

  internal func _get() -> Value {
    fatalError("AnyLocation._get() must be overridden")
  }

  internal func _set(_ newValue: Value, transaction: Transaction) {
    _ = (newValue, transaction)
    fatalError("AnyLocation._set(_:transaction:) must be overridden")
  }
}

internal final class _SuiBoxLocation<Value>: AnyLocation<Value>, @unchecked Sendable {
  private var _stored: Value

  internal init(_ initial: Value) {
    self._stored = initial
    super.init()
  }

  internal override func _get() -> Value {
    if let host = _SuiContextStack.current?.host {
      _attach(host: host)
    }
    return _lock.withLock { _stored }
  }

  internal override func _set(_ newValue: Value, transaction: Transaction) {
    _ = transaction
    // Swap under lock so previous value releases outside the lock.
    var old: Value = newValue
    _lock.withLock {
      swap(&_stored, &old)
    }
    _ = old
    _notifyHosts()
  }
}

internal final class _SuiClosureLocation<Value>: AnyLocation<Value>, @unchecked Sendable {
  private let _getter: () -> Value
  private let _setter: (Value, Transaction) -> Void

  internal init(get: @escaping () -> Value, set: @escaping (Value, Transaction) -> Void) {
    self._getter = get
    self._setter = set
    super.init()
  }

  internal override func _get() -> Value {
    return _getter()
  }

  internal override func _set(_ newValue: Value, transaction: Transaction) {
    _setter(newValue, transaction)
    _notifyHosts()
  }
}

internal final class _SuiKeyPathLocation<Root, Value>: AnyLocation<Value>, @unchecked Sendable {
  private let _base: AnyLocation<Root>
  private let _keyPath: WritableKeyPath<Root, Value>

  internal init(base: AnyLocation<Root>, keyPath: WritableKeyPath<Root, Value>) {
    self._base = base
    self._keyPath = keyPath
    super.init()
  }

  internal override func _get() -> Value {
    return _base._get()[keyPath: _keyPath]
  }

  internal override func _set(_ newValue: Value, transaction: Transaction) {
    var root = _base._get()
    root[keyPath: _keyPath] = newValue
    _base._set(root, transaction: transaction)
  }
}

internal final class _SuiRefKeyPathLocation<Root: AnyObject, Value>: AnyLocation<Value>, @unchecked Sendable {
  private let _root: Root
  private let _keyPath: ReferenceWritableKeyPath<Root, Value>

  internal init(root: Root, keyPath: ReferenceWritableKeyPath<Root, Value>) {
    self._root = root
    self._keyPath = keyPath
    super.init()
  }

  internal override func _get() -> Value {
    return _root[keyPath: _keyPath]
  }

  internal override func _set(_ newValue: Value, transaction: Transaction) {
    _ = transaction
    _root[keyPath: _keyPath] = newValue
    _notifyHosts()
  }
}

/* --- @State (Exact @frozen ABI Layout: _value, _location) --- */

@frozen
@propertyWrapper
public struct State<Value>: DynamicProperty {
  @usableFromInline
  internal var _value: Value

  @usableFromInline
  internal var _location: AnyLocation<Value>?

  public init(wrappedValue value: Value) {
    self._value = value
    if let ctx = _SuiContextStack.current, let host = ctx.host {
      let key = ctx.nextPropKey("st")
      self._location = host._suiStateSlot(key: key, existing: nil) { value }
    } else {
      self._location = _SuiBoxLocation(value)
    }
  }

  public init(initialValue value: Value) {
    self.init(wrappedValue: value)
  }

  public var wrappedValue: Value {
    get {
      if let loc = _location {
        return loc._get()
      }
      return _value
    }
    nonmutating set {
      if let loc = _location {
        loc._set(newValue, transaction: Transaction())
      }
    }
  }

  public var projectedValue: Binding<Value> {
    let loc = _location ?? _SuiBoxLocation(_value)
    return Binding(transaction: Transaction(), location: loc, _value: loc._get())
  }
}

extension State where Value: ExpressibleByNilLiteral {
  public init() {
    self.init(wrappedValue: nil)
  }
}

/* --- @Binding (Exact @frozen ABI Layout: transaction, location, _value) --- */

@frozen
@propertyWrapper
@dynamicMemberLookup
public struct Binding<Value> {
  public var transaction: Transaction

  @usableFromInline
  internal var location: AnyLocation<Value>

  @usableFromInline
  internal var _value: Value

  @usableFromInline
  internal init(transaction: Transaction, location: AnyLocation<Value>, _value: Value) {
    self.transaction = transaction
    self.location = location
    self._value = _value
  }

  public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {
    let loc = _SuiClosureLocation(get: get, set: { v, _ in set(v) })
    self.transaction = Transaction()
    self.location = loc
    self._value = get()
  }

  public init(get: @escaping () -> Value, set: @escaping (Value, Transaction) -> Void) {
    let loc = _SuiClosureLocation(get: get, set: set)
    self.transaction = Transaction()
    self.location = loc
    self._value = get()
  }

  public static func constant(_ value: Value) -> Binding<Value> {
    let loc = _SuiClosureLocation(get: { value }, set: { _, _ in })
    return Binding(transaction: Transaction(), location: loc, _value: value)
  }

  public var wrappedValue: Value {
    get { return location._get() }
    nonmutating set { location._set(newValue, transaction: transaction) }
  }

  public var projectedValue: Binding<Value> {
    return self
  }

  public func transaction(_ transaction: Transaction) -> Binding<Value> {
    return Binding(transaction: transaction, location: location, _value: _value)
  }

  public func animation(_ animation: Animation? = .default) -> Binding<Value> {
    var t = transaction
    t.animation = animation
    return Binding(transaction: t, location: location, _value: _value)
  }

  public subscript<Subject>(
    dynamicMember keyPath: WritableKeyPath<Value, Subject>
  ) -> Binding<Subject> {
    let subLoc = _SuiKeyPathLocation(base: location, keyPath: keyPath)
    return Binding<Subject>(transaction: transaction, location: subLoc, _value: subLoc._get())
  }
}

extension Binding where Value: MutableCollection {
  public subscript(position: Value.Index) -> Binding<Value.Element> {
    let loc = location
    let subLoc = _SuiClosureLocation<Value.Element>(
      get: { loc._get()[position] },
      set: { newEl, tx in
        var col = loc._get()
        col[position] = newEl
        loc._set(col, transaction: tx)
      }
    )
    return Binding<Value.Element>(transaction: transaction, location: subLoc, _value: subLoc._get())
  }
}

/* --- @ObservedObject (Exact @frozen ABI Layout: _seed, wrappedValue) --- */

@frozen
@propertyWrapper
public struct ObservedObject<ObjectType: ObservableObject>: DynamicProperty {
  @frozen
  @dynamicMemberLookup
  public struct Wrapper {
    internal let root: ObjectType

    public subscript<Subject>(
      dynamicMember keyPath: ReferenceWritableKeyPath<ObjectType, Subject>
    ) -> Binding<Subject> {
      let loc = _SuiRefKeyPathLocation(root: root, keyPath: keyPath)
      return Binding<Subject>(transaction: Transaction(), location: loc, _value: root[keyPath: keyPath])
    }
  }

  @usableFromInline
  internal var _seed: Int = 0

  public var wrappedValue: ObjectType {
    didSet {
      _seed &+= 1
    }
  }

  public init(wrappedValue: ObjectType) {
    self._seed = 0
    self.wrappedValue = wrappedValue
    if let host = _SuiContextStack.current?.host {
      host._suiTrackObservable(wrappedValue)
    }
  }

  public init(initialValue: ObjectType) {
    self.init(wrappedValue: initialValue)
  }

  public var projectedValue: ObservedObject<ObjectType>.Wrapper {
    if let host = _SuiContextStack.current?.host {
      host._suiTrackObservable(wrappedValue)
    }
    return Wrapper(root: wrappedValue)
  }
}

/* --- @StateObject (Exact @frozen ABI Layout: enum Storage) --- */

@frozen
@propertyWrapper
public struct StateObject<ObjectType: ObservableObject>: DynamicProperty {
  @usableFromInline
  @frozen
  internal enum Storage {
    case initially(() -> ObjectType)
    case object(ObservedObject<ObjectType>)
  }

  @usableFromInline
  internal var storage: StateObject<ObjectType>.Storage

  @inlinable
  public init(wrappedValue thunk: @autoclosure @escaping () -> ObjectType) {
    self.storage = .initially(thunk)
  }

  public var wrappedValue: ObjectType {
    switch storage {
    case .object(let obs):
      if let host = _SuiContextStack.current?.host {
        host._suiTrackObservable(obs.wrappedValue)
      }
      return obs.wrappedValue
    case .initially(let thunk):
      if let ctx = _SuiContextStack.current, let host = ctx.host {
        let key = ctx.pathStack.joined(separator: "/") + ".so_unpatched_\(ObjectIdentifier(ObjectType.self))"
        let obj = host._suiStateObject(key: key, create: thunk)
        host._suiTrackObservable(obj)
        return obj
      }
      return thunk()
    }
  }

  public var projectedValue: ObservedObject<ObjectType>.Wrapper {
    return ObservedObject<ObjectType>.Wrapper(root: wrappedValue)
  }
}

/* --- @AppStorage (Exact @frozen ABI Layout: UserDefaultLocation<Value>) --- */

@usableFromInline
internal final class UserDefaultLocation<Value>: AnyLocation<Value>, @unchecked Sendable {
  internal let _store: AnyObject
  internal let _key: String
  internal let _readFn: (AnyObject, String) -> Value
  internal let _writeFn: (AnyObject, String, Value) -> Void

  internal init(
    store: _SuiUserDefaults?,
    key: String,
    read: @escaping (AnyObject, String) -> Value,
    write: @escaping (AnyObject, String, Value) -> Void
  ) {
    self._store = store ?? kido_sui_ud_standard()
    self._key = key
    self._readFn = read
    self._writeFn = write
    super.init()
  }

  internal override func _get() -> Value {
    if let host = _SuiContextStack.current?.host {
      _attach(host: host)
    }
    return _readFn(_store, _key)
  }

  internal override func _set(_ newValue: Value, transaction: Transaction) {
    _ = transaction
    _writeFn(_store, _key, newValue)
    _notifyHosts()
  }
}

@frozen
@propertyWrapper
public struct AppStorage<Value>: DynamicProperty {
  @usableFromInline
  internal var location: UserDefaultLocation<Value>

  public var wrappedValue: Value {
    get { return location._get() }
    nonmutating set { location._set(newValue, transaction: Transaction()) }
  }

  public var projectedValue: Binding<Value> {
    return Binding(transaction: Transaction(), location: location, _value: location._get())
  }

  public init(wrappedValue: Bool, _ key: String, store: _SuiUserDefaults? = nil) where Value == Bool {
    self.location = UserDefaultLocation<Bool>(
      store: store,
      key: key,
      read: { ud, k in kido_sui_ud_get_bool(ud, k, wrappedValue) },
      write: { ud, k, v in kido_sui_ud_set_bool(ud, k, v) }
    )
  }

  public init(wrappedValue: Int, _ key: String, store: _SuiUserDefaults? = nil) where Value == Int {
    self.location = UserDefaultLocation<Int>(
      store: store,
      key: key,
      read: { ud, k in Int(kido_sui_ud_get_int(ud, k, Int64(wrappedValue))) },
      write: { ud, k, v in kido_sui_ud_set_int(ud, k, Int64(v)) }
    )
  }

  public init(wrappedValue: Double, _ key: String, store: _SuiUserDefaults? = nil) where Value == Double {
    self.location = UserDefaultLocation<Double>(
      store: store,
      key: key,
      read: { ud, k in kido_sui_ud_get_double(ud, k, wrappedValue) },
      write: { ud, k, v in kido_sui_ud_set_double(ud, k, v) }
    )
  }

  public init(wrappedValue: String, _ key: String, store: _SuiUserDefaults? = nil) where Value == String {
    self.location = UserDefaultLocation<String>(
      store: store,
      key: key,
      read: { ud, k in
        if let ptr = kido_sui_ud_copy_utf8(ud, k) {
          defer { kido_sui_free_utf8(ptr) }
          return String(cString: ptr)
        }
        return wrappedValue
      },
      write: { ud, k, v in kido_sui_ud_set_string(ud, k, v) }
    )
  }

  public init(wrappedValue: Value, _ key: String, store: _SuiUserDefaults? = nil)
    where Value: RawRepresentable, Value.RawValue == String
  {
    self.location = UserDefaultLocation<Value>(
      store: store,
      key: key,
      read: { ud, k in
        if let ptr = kido_sui_ud_copy_utf8(ud, k) {
          defer { kido_sui_free_utf8(ptr) }
          let s = String(cString: ptr)
          if let parsed = Value(rawValue: s) { return parsed }
        }
        return wrappedValue
      },
      write: { ud, k, v in kido_sui_ud_set_string(ud, k, v.rawValue) }
    )
  }

  public init(wrappedValue: Value, _ key: String, store: _SuiUserDefaults? = nil)
    where Value: RawRepresentable, Value.RawValue == Int
  {
    self.location = UserDefaultLocation<Value>(
      store: store,
      key: key,
      read: { ud, k in
        if kido_sui_ud_has_key(ud, k) {
          let raw = Int(kido_sui_ud_get_int(ud, k, Int64(wrappedValue.rawValue)))
          if let parsed = Value(rawValue: raw) { return parsed }
        }
        return wrappedValue
      },
      write: { ud, k, v in kido_sui_ud_set_int(ud, k, Int64(v.rawValue)) }
    )
  }
}

extension AppStorage where Value: ExpressibleByNilLiteral {
  public init(_ key: String, store: _SuiUserDefaults? = nil) where Value == String? {
    self.location = UserDefaultLocation<String?>(
      store: store,
      key: key,
      read: { ud, k in
        if let ptr = kido_sui_ud_copy_utf8(ud, k) {
          defer { kido_sui_free_utf8(ptr) }
          return String(cString: ptr)
        }
        return nil
      },
      write: { ud, k, v in
        if let s = v {
          kido_sui_ud_set_string(ud, k, s)
        } else {
          kido_sui_ud_set_string(ud, k, nil)
        }
      }
    )
  }

  public init(_ key: String, store: _SuiUserDefaults? = nil) where Value == Bool? {
    self.location = UserDefaultLocation<Bool?>(
      store: store,
      key: key,
      read: { ud, k in
        guard kido_sui_ud_has_key(ud, k) else { return nil }
        return kido_sui_ud_get_bool(ud, k, false)
      },
      write: { ud, k, v in
        if let b = v { kido_sui_ud_set_bool(ud, k, b) }
        else { kido_sui_ud_set_string(ud, k, nil) }
      }
    )
  }

  public init(_ key: String, store: _SuiUserDefaults? = nil) where Value == Int? {
    self.location = UserDefaultLocation<Int?>(
      store: store,
      key: key,
      read: { ud, k in
        guard kido_sui_ud_has_key(ud, k) else { return nil }
        return Int(kido_sui_ud_get_int(ud, k, 0))
      },
      write: { ud, k, v in
        if let i = v { kido_sui_ud_set_int(ud, k, Int64(i)) }
        else { kido_sui_ud_set_string(ud, k, nil) }
      }
    )
  }

  public init(_ key: String, store: _SuiUserDefaults? = nil) where Value == Double? {
    self.location = UserDefaultLocation<Double?>(
      store: store,
      key: key,
      read: { ud, k in
        guard kido_sui_ud_has_key(ud, k) else { return nil }
        return kido_sui_ud_get_double(ud, k, 0)
      },
      write: { ud, k, v in
        if let d = v { kido_sui_ud_set_double(ud, k, d) }
        else { kido_sui_ud_set_string(ud, k, nil) }
      }
    )
  }
}

/* --- @SceneStorage (Exact @frozen 56B ABI Layout) --- */

@usableFromInline
internal class SceneStorageTransformBox {
  @usableFromInline
  internal init() {}
}

@frozen
@propertyWrapper
public struct SceneStorage<Value>: DynamicProperty {
  @usableFromInline
  internal var _key: String
  @usableFromInline
  internal var _domain: String?
  @usableFromInline
  internal var _value: Value
  @usableFromInline
  internal var _location: AnyLocation<Value>?
  @usableFromInline
  internal var _transformBox: SceneStorageTransformBox

  public var wrappedValue: Value {
    get { return _location?._get() ?? _value }
    nonmutating set { _location?._set(newValue, transaction: Transaction()) }
  }

  public var projectedValue: Binding<Value> {
    let loc = _location ?? _SuiBoxLocation(_value)
    return Binding(transaction: Transaction(), location: loc, _value: loc._get())
  }

  public init(wrappedValue: Value, _ key: String) {
    self._key = key
    self._domain = nil
    self._value = wrappedValue
    if let ctx = _SuiContextStack.current, let host = ctx.host {
      let slotKey = "scene.\(key)#\(ctx.nextPropKey("sc"))"
      self._location = host._suiStateSlot(key: slotKey, existing: nil) { wrappedValue }
    } else {
      self._location = _SuiBoxLocation(wrappedValue)
    }
    self._transformBox = SceneStorageTransformBox()
  }
}

/* --- @FocusState (Exact @frozen ABI Layout: value, location, resetValue) --- */

@usableFromInline
internal typealias _SuiBinding<T> = Binding<T>

@frozen
@propertyWrapper
public struct FocusState<Value: Hashable>: DynamicProperty {
  @frozen
  @propertyWrapper
  public struct Binding {
    private var _binding: _SuiBinding<Value>

    internal init(_ binding: _SuiBinding<Value>) {
      self._binding = binding
    }

    public var wrappedValue: Value {
      get { return _binding.wrappedValue }
      nonmutating set { _binding.wrappedValue = newValue }
    }

    public var projectedValue: FocusState<Value>.Binding {
      return self
    }
  }

  internal var value: Value
  internal var location: AnyLocation<Value>?
  internal var resetValue: Value

  public init() where Value == Bool {
    self.value = false
    self.resetValue = false
    if let ctx = _SuiContextStack.current, let host = ctx.host {
      let key = ctx.nextPropKey("fs")
      self.location = host._suiStateSlot(key: key, existing: nil) { false }
    } else {
      self.location = _SuiBoxLocation(false)
    }
  }

  public init<T: Hashable>() where Value == T? {
    self.value = nil
    self.resetValue = nil
    if let ctx = _SuiContextStack.current, let host = ctx.host {
      let key = ctx.nextPropKey("fs")
      self.location = host._suiStateSlot(key: key, existing: nil) { nil }
    } else {
      self.location = _SuiBoxLocation(nil)
    }
  }

  public var wrappedValue: Value {
    get { return location?._get() ?? value }
    nonmutating set { location?._set(newValue, transaction: Transaction()) }
  }

  public var projectedValue: FocusState<Value>.Binding {
    let loc = location ?? _SuiBoxLocation(value)
    return FocusState<Value>.Binding(
      _SuiBinding(transaction: Transaction(), location: loc, _value: loc._get())
    )
  }
}

/* --- @GestureState (Exact @frozen ABI Layout: state, reset) --- */

@frozen
@propertyWrapper
public struct GestureState<Value>: DynamicProperty {
  fileprivate var state: State<Value>
  fileprivate let reset: (Binding<Value>) -> Void

  public init(wrappedValue: Value) {
    self.state = State(wrappedValue: wrappedValue)
    self.reset = { b in b.wrappedValue = wrappedValue }
  }

  public init(wrappedValue: Value, resetTransaction: Transaction) {
    self.state = State(wrappedValue: wrappedValue)
    self.reset = { b in b.transaction(resetTransaction).wrappedValue = wrappedValue }
  }

  public init(wrappedValue: Value, reset: @escaping (Value, inout Transaction) -> Void) {
    self.state = State(wrappedValue: wrappedValue)
    self.reset = { b in
      var tx = Transaction()
      reset(b.wrappedValue, &tx)
      b.transaction(tx).wrappedValue = wrappedValue
    }
  }

  public var wrappedValue: Value {
    return state.wrappedValue
  }

  public var projectedValue: GestureState<Value> {
    return self
  }

  internal func _setGestureValue(_ v: Value) {
    state.wrappedValue = v
  }

  internal func _resetGestureValue() {
    reset(state.projectedValue)
  }
}

/* --- EnvironmentKey, DismissAction, EnvironmentValues & @Environment --- */

public protocol EnvironmentKey {
  associatedtype Value
  static var defaultValue: Self.Value { get }
  static func _valuesEqual(_ lhs: Self.Value, _ rhs: Self.Value) -> Bool
}

extension EnvironmentKey {
  public static func _valuesEqual(_ lhs: Self.Value, _ rhs: Self.Value) -> Bool {
    _ = (lhs, rhs)
    return false
  }
}

extension EnvironmentKey where Value: Equatable {
  public static func _valuesEqual(_ lhs: Self.Value, _ rhs: Self.Value) -> Bool {
    return lhs == rhs
  }
}

public struct DismissAction {
  internal let _action: () -> Void

  internal init(_ action: @escaping () -> Void = {}) {
    self._action = action
  }

  public func callAsFunction() {
    _action()
  }
}

public struct EnvironmentValues {
  private var _storage: [ObjectIdentifier: Any] = [:]
  internal var _envObjects: [ObjectIdentifier: AnyObject] = [:]

  public var colorScheme: ColorScheme = kido_sui_ui_is_dark_mode() ? .dark : .light
  public var controlSize: ControlSize = .regular
  public var displayScale: CGFloat = 2.0
  public var dynamicTypeSize: DynamicTypeSize = .large
  public var font: Font? = nil
  public var foregroundColor: Color? = nil
  public var accentColor: Color? = nil
  public var tintColor: Color? = nil
  public var tint: AnyShapeStyle? = nil
  public var imageScale: Image.Scale = .medium
  public var isEnabled: Bool = true
  public var layoutDirection: LayoutDirection = .leftToRight
  public var lineLimit: Int? = nil
  public var lineSpacing: CGFloat = 0
  public var minimumScaleFactor: CGFloat = 1.0
  public var multilineTextAlignment: TextAlignment = .leading
  public var scenePhase: ScenePhase = .active
  public var textContentType: String? = nil
  public var truncationMode: Text.TruncationMode = .tail
  public var horizontalSizeClass: UserInterfaceSizeClass? = .regular
  public var verticalSizeClass: UserInterfaceSizeClass? = .regular
  public var accessibilityReduceMotion: Bool = false
  public var contentTransition: ContentTransition = .identity
  public var _buttonBorderShape: ButtonBorderShape = .automatic
  public var labelsHidden: Bool = false
  internal var _dismissAction: DismissAction = DismissAction()
  internal var _buttonStyleApply: ((ButtonRole?, AnyView, Bool) -> AnyView)? = nil

  public init() {
    if let cur = _SuiContextStack.current {
      self = cur.env
    }
  }

  internal init(_empty: Void) {}

  public var dismiss: DismissAction {
    return _dismissAction
  }

  public subscript<K: EnvironmentKey>(key: K.Type) -> K.Value {
    get {
      if let v = _storage[ObjectIdentifier(key)] as? K.Value {
        return v
      }
      return K.defaultValue
    }
    set {
      _storage[ObjectIdentifier(key)] = newValue
    }
  }
}

internal struct _SuiEnvObjBox<T: ObservableObject>: Hashable {
  internal init() {}
}

extension EnvironmentValues {
  internal subscript<T: ObservableObject>(_envObj box: _SuiEnvObjBox<T>) -> T? {
    get {
      _ = box
      return _envObjects[ObjectIdentifier(T.self)] as? T
    }
    set {
      _ = box
      _envObjects[ObjectIdentifier(T.self)] = newValue
    }
  }
}

extension ObservableObject {
  @usableFromInline
  internal static var environmentStore: WritableKeyPath<EnvironmentValues, Self?> {
    return \EnvironmentValues.[_envObj: _SuiEnvObjBox<Self>()]
  }
}

@frozen
@propertyWrapper
public struct Environment<Value>: DynamicProperty {
  @usableFromInline
  @frozen
  internal enum Content: @unchecked Sendable {
    case keyPath(KeyPath<EnvironmentValues, Value>)
    case value(Value)
  }

  @usableFromInline
  internal var content: Environment<Value>.Content

  @inlinable
  public init(_ keyPath: KeyPath<EnvironmentValues, Value>) {
    self.content = .keyPath(keyPath)
  }

  public var wrappedValue: Value {
    switch content {
    case .value(let v):
      return v
    case .keyPath(let kp):
      if let ctx = _SuiContextStack.current {
        return ctx.env[keyPath: kp]
      }
      return EnvironmentValues()[keyPath: kp]
    }
  }
}

@frozen
@propertyWrapper
public struct EnvironmentObject<ObjectType: ObservableObject>: DynamicProperty {
  @dynamicMemberLookup
  @frozen
  public struct Wrapper {
    @usableFromInline
    internal let root: ObjectType

    @usableFromInline
    internal init(root: ObjectType) {
      self.root = root
    }

    public subscript<Subject>(
      dynamicMember keyPath: ReferenceWritableKeyPath<ObjectType, Subject>
    ) -> Binding<Subject> {
      let loc = _SuiRefKeyPathLocation(root: root, keyPath: keyPath)
      return Binding<Subject>(transaction: Transaction(), location: loc, _value: root[keyPath: keyPath])
    }
  }

  @usableFromInline
  internal var _store: ObjectType?

  @usableFromInline
  internal var _seed: Int = 0

  @inlinable
  public var wrappedValue: ObjectType {
    get {
      guard let store = _store else { error() }
      return store
    }
  }

  @usableFromInline
  internal func error() -> Never {
    fatalError("No ObservableObject of type \(ObjectType.self) found in EnvironmentValues")
  }

  public init() {
    if let ctx = _SuiContextStack.current,
       let obj = ctx.env[keyPath: ObjectType.environmentStore]
    {
      self._store = obj
      ctx.host?._suiTrackObservable(obj)
    } else {
      self._store = nil
    }
    self._seed = 0
  }

  public var projectedValue: EnvironmentObject<ObjectType>.Wrapper {
    return Wrapper(root: wrappedValue)
  }
}

/* --- PreferenceKey, Anchor, and View Traits --- */

public protocol PreferenceKey {
  associatedtype Value
  static var defaultValue: Self.Value { get }
  static func reduce(value: inout Self.Value, nextValue: () -> Self.Value)
  static var _includesRemovedValues: Bool { get }
  static var _isReadableByHost: Bool { get }
}

extension PreferenceKey {
  public static var _includesRemovedValues: Bool { return false }
  public static var _isReadableByHost: Bool { return false }
}

public struct _PreferenceValue<Key: PreferenceKey> {
  internal var _value: Key.Value
  internal init(_ value: Key.Value) { self._value = value }
}

@usableFromInline
internal class AnchorValueBoxBase<Value> {
  internal var value: Value
  internal var makeFromRect: ((CGRect) -> Value)?
  internal var rect: CGRect = CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: 0, height: 0))
  internal init(_ value: Value) { self.value = value }
  internal init(initial: Value, makeFromRect: @escaping (CGRect) -> Value) {
    self.value = initial
    self.makeFromRect = makeFromRect
  }
  internal func resolve(relativeTo origin: CGPoint) -> Value {
    if let fn = makeFromRect {
      let rel = CGRect(
        origin: CGPoint(x: rect.origin.x - origin.x, y: rect.origin.y - origin.y),
        size: rect.size
      )
      return fn(rel)
    }
    return value
  }
}

@usableFromInline
internal class AnchorBoxBase<Value> {
  internal let makeValue: (CGRect) -> Value
  internal init(_ makeValue: @escaping (CGRect) -> Value) { self.makeValue = makeValue }
}

@frozen
public struct Anchor<Value> {
  fileprivate let box: AnchorValueBoxBase<Value>

  internal init(_ value: Value) {
    self.box = AnchorValueBoxBase(value)
  }

  internal init(_box: AnchorValueBoxBase<Value>) {
    self.box = _box
  }

  internal var _resolvedValue: Value { box.value }

  internal func _resolve(relativeTo origin: CGPoint) -> Value {
    return box.resolve(relativeTo: origin)
  }

  @frozen
  public struct Source {
    internal var box: AnchorBoxBase<Value>

    internal init(_ make: @escaping (CGRect) -> Value) {
      self.box = AnchorBoxBase(make)
    }

    internal func _resolve(in rect: CGRect) -> Anchor<Value> {
      return Anchor<Value>(box.makeValue(rect))
    }

    internal func _makeLiveAnchor() -> (Anchor<Value>, AnchorValueBoxBase<Value>) {
      let zero = CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: 0, height: 0))
      let vBox = AnchorValueBoxBase<Value>(initial: box.makeValue(zero), makeFromRect: box.makeValue)
      return (Anchor<Value>(_box: vBox), vBox)
    }
  }
}

extension Anchor.Source where Value == CGRect {
  public static var bounds: Anchor<CGRect>.Source {
    return Anchor<CGRect>.Source { $0 }
  }
}

public enum PopoverAttachmentAnchor {
  case rect(Anchor<CGRect>.Source)
  case point(UnitPoint)
}

public struct PreferredColorSchemeKey: PreferenceKey {
  public static var defaultValue: ColorScheme? { return nil }
  public static func reduce(value: inout ColorScheme?, nextValue: () -> ColorScheme?) {
    if let next = nextValue() { value = next }
  }
}

public protocol _ViewTraitKey {
  associatedtype Value
  static var defaultValue: Self.Value { get }
}

public struct ZIndexTraitKey: _ViewTraitKey {
  public static var defaultValue: Double { return 0 }
}

public struct LayoutPriorityTraitKey: _ViewTraitKey {
  public static var defaultValue: Double { return 0 }
}

public struct TransitionTraitKey: _ViewTraitKey {
  public static var defaultValue: AnyTransition { return .identity }
}
