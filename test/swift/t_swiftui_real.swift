/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host verification suite exercising our actual clean-room SwiftUI.framework
 * sources: @frozen ABI layouts, state/reactive graph, ViewBuilder, layout
 * solver, Color <-> NSColor/UIColor, NSViewRepresentable & UIViewRepresentable
 * mounting/update/dismantle lifecycles, and zero retain cycles on teardown.
 */

import AppKit
import Combine
import CoreGraphics
import Foundation
import KidoSymbols
import KidoSwiftUI
import os.log

var gPassed = 0
var gFailed = 0

func check(_ cond: @autoclosure () -> Bool, _ msg: String, file: StaticString = #file, line: UInt = #line) {
  if cond() {
    gPassed += 1
  } else {
    gFailed += 1
    print("FAIL [\(file):\(line)]: \(msg)")
  }
}

func checkLayout<T>(_ name: String, _ type: T.Type, size: Int, align: Int, stride: Int) {
  let s = MemoryLayout<T>.size
  let a = MemoryLayout<T>.alignment
  let st = MemoryLayout<T>.stride
  check(s == size && a == align && st == stride,
        "\(name) ABI mismatch: got (size=\(s), align=\(a), stride=\(st)), expected (\(size), \(align), \(stride))")
}

final class TestModel: ObservableObject {
  @Published var count: Int = 0
  @Published var label: String = "init"
}

struct CustomEnvKey: EnvironmentKey {
  static let defaultValue: String = "default-env"
}

extension EnvironmentValues {
  var customValue: String {
    get { self[CustomEnvKey.self] }
    set { self[CustomEnvKey.self] = newValue }
  }
}

enum ThemeMode: String {
  case light
  case dark
}

struct ListRow: Identifiable {
  let id: Int
  let title: String
}

/* --- 1. @frozen ABI MemoryLayout Ground-Truth Verification --- */

func testFrozenABILayouts() {
  checkLayout("Alignment", Alignment.self, size: 16, align: 8, stride: 16)
  checkLayout("HorizontalAlignment", HorizontalAlignment.self, size: 8, align: 8, stride: 8)
  checkLayout("VerticalAlignment", VerticalAlignment.self, size: 8, align: 8, stride: 8)
  checkLayout("UnitPoint", UnitPoint.self, size: 16, align: 8, stride: 16)
  checkLayout("EdgeInsets", EdgeInsets.self, size: 32, align: 8, stride: 32)
  checkLayout("Edge", Edge.self, size: 1, align: 1, stride: 1)
  checkLayout("Edge.Set", Edge.Set.self, size: 1, align: 1, stride: 1)
  checkLayout("Axis", Axis.self, size: 1, align: 1, stride: 1)
  checkLayout("Axis.Set", Axis.Set.self, size: 1, align: 1, stride: 1)
  checkLayout("VerticalEdge", VerticalEdge.self, size: 1, align: 1, stride: 1)
  checkLayout("TextAlignment", TextAlignment.self, size: 1, align: 1, stride: 1)
  checkLayout("ContentMode", ContentMode.self, size: 1, align: 1, stride: 1)
  checkLayout("FillStyle", FillStyle.self, size: 2, align: 1, stride: 2)
  checkLayout("Angle", Angle.self, size: 8, align: 8, stride: 8)
  checkLayout("ProposedViewSize", ProposedViewSize.self, size: 25, align: 8, stride: 32)
  checkLayout("GestureMask", GestureMask.self, size: 4, align: 4, stride: 4)
  checkLayout("SafeAreaRegions", SafeAreaRegions.self, size: 8, align: 8, stride: 8)
  checkLayout("Transaction", Transaction.self, size: 8, align: 8, stride: 8)
  checkLayout("Animation", Animation.self, size: 8, align: 8, stride: 8)
  checkLayout("AnyTransition", AnyTransition.self, size: 8, align: 8, stride: 8)
  checkLayout("AnyView", AnyView.self, size: 8, align: 8, stride: 8)
  checkLayout("Color", Color.self, size: 8, align: 8, stride: 8)
  checkLayout("Font", Font.self, size: 8, align: 8, stride: 8)
  checkLayout("Image", Image.self, size: 8, align: 8, stride: 8)
  checkLayout("Text", Text.self, size: 32, align: 8, stride: 32)
  checkLayout("LocalizedStringKey", LocalizedStringKey.self, size: 32, align: 8, stride: 32)
  checkLayout("AnyShapeStyle", AnyShapeStyle.self, size: 8, align: 8, stride: 8)
  checkLayout("ForegroundStyle", ForegroundStyle.self, size: 0, align: 1, stride: 1)
  checkLayout("HierarchicalShapeStyle", HierarchicalShapeStyle.self, size: 4, align: 4, stride: 4)
  checkLayout("Path", Path.self, size: 33, align: 8, stride: 40)
  checkLayout("StrokeStyle", StrokeStyle.self, size: 40, align: 8, stride: 40)
  checkLayout("Rectangle", Rectangle.self, size: 0, align: 1, stride: 1)
  checkLayout("Circle", Circle.self, size: 0, align: 1, stride: 1)
  checkLayout("Capsule", Capsule.self, size: 1, align: 1, stride: 1)
  checkLayout("RoundedRectangle", RoundedRectangle.self, size: 17, align: 8, stride: 24)
  checkLayout("EmptyView", EmptyView.self, size: 0, align: 1, stride: 1)
  checkLayout("EmptyAnimatableData", EmptyAnimatableData.self, size: 0, align: 1, stride: 1)
  checkLayout("Spacer", Spacer.self, size: 9, align: 8, stride: 16)
  checkLayout("State<Int>", State<Int>.self, size: 16, align: 8, stride: 16)
  checkLayout("Binding<Int>", Binding<Int>.self, size: 24, align: 8, stride: 24)
  checkLayout("ObservedObject<TestModel>", ObservedObject<TestModel>.self, size: 16, align: 8, stride: 16)
  checkLayout("ObservedObject<TestModel>.Wrapper", ObservedObject<TestModel>.Wrapper.self, size: 8, align: 8, stride: 8)
  checkLayout("StateObject<TestModel>", StateObject<TestModel>.self, size: 17, align: 8, stride: 24)
  checkLayout("Environment<Int>", Environment<Int>.self, size: 9, align: 8, stride: 16)
  checkLayout("AppStorage<Int>", AppStorage<Int>.self, size: 8, align: 8, stride: 8)
  checkLayout("FocusState<Bool>", FocusState<Bool>.self, size: 17, align: 8, stride: 24)
  checkLayout("FocusState<Bool>.Binding", FocusState<Bool>.Binding.self, size: 17, align: 8, stride: 24)
  checkLayout("GestureState<Int>", GestureState<Int>.self, size: 32, align: 8, stride: 32)
  checkLayout("VStack<EmptyView>", VStack<EmptyView>.self, size: 17, align: 8, stride: 24)
  checkLayout("HStack<EmptyView>", HStack<EmptyView>.self, size: 17, align: 8, stride: 24)
  checkLayout("ZStack<EmptyView>", ZStack<EmptyView>.self, size: 16, align: 8, stride: 16)
  checkLayout("_FrameLayout", _FrameLayout.self, size: 48, align: 8, stride: 48)
  checkLayout("_FlexFrameLayout", _FlexFrameLayout.self, size: 112, align: 8, stride: 112)
  checkLayout("_PaddingLayout", _PaddingLayout.self, size: 41, align: 8, stride: 48)
  checkLayout("_FixedSizeLayout", _FixedSizeLayout.self, size: 2, align: 1, stride: 2)
  checkLayout("_OpacityEffect", _OpacityEffect.self, size: 8, align: 8, stride: 8)
  checkLayout("_OffsetEffect", _OffsetEffect.self, size: 16, align: 8, stride: 16)
  checkLayout("_ScaleEffect", _ScaleEffect.self, size: 32, align: 8, stride: 32)
  checkLayout("_RotationEffect", _RotationEffect.self, size: 24, align: 8, stride: 24)
  checkLayout("_ShadowEffect", _ShadowEffect.self, size: 32, align: 8, stride: 32)
  checkLayout("_HiddenModifier", _HiddenModifier.self, size: 0, align: 1, stride: 1)
  checkLayout("_AllowsHitTestingModifier", _AllowsHitTestingModifier.self, size: 1, align: 1, stride: 1)
  checkLayout("_AppearanceActionModifier", _AppearanceActionModifier.self, size: 32, align: 8, stride: 32)
  checkLayout("_HoverRegionModifier", _HoverRegionModifier.self, size: 16, align: 8, stride: 16)
  checkLayout("_TransactionModifier", _TransactionModifier.self, size: 16, align: 8, stride: 16)
  checkLayout("_AspectRatioLayout", _AspectRatioLayout.self, size: 10, align: 8, stride: 16)
  checkLayout("_SafeAreaRegionsIgnoringLayout", _SafeAreaRegionsIgnoringLayout.self, size: 9, align: 8, stride: 16)
  checkLayout("_ClipEffect<Rectangle>", _ClipEffect<Rectangle>.self, size: 2, align: 1, stride: 2)
  checkLayout("_BackgroundModifier<Color>", _BackgroundModifier<Color>.self, size: 24, align: 8, stride: 24)
  checkLayout("_OverlayModifier<Color>", _OverlayModifier<Color>.self, size: 24, align: 8, stride: 24)
  checkLayout("_BackgroundStyleModifier<Color>", _BackgroundStyleModifier<Color>.self, size: 9, align: 8, stride: 16)
  checkLayout("_ForegroundStyleModifier<Color>", _ForegroundStyleModifier<Color>.self, size: 8, align: 8, stride: 8)
  checkLayout("_EnvironmentKeyWritingModifier<Int>", _EnvironmentKeyWritingModifier<Int>.self, size: 16, align: 8, stride: 16)
  checkLayout("_EnvironmentKeyTransformModifier<Int>", _EnvironmentKeyTransformModifier<Int>.self, size: 24, align: 8, stride: 24)
  checkLayout("HoverPhase", HoverPhase.self, size: 17, align: 8, stride: 24)
}

/* --- 2. State, Binding, AppStorage, FocusState, Environment, Collection --- */

func testStateAndStorage() {
  struct Pair { var a: Int; var b: String }
  let st = State(wrappedValue: Pair(a: 10, b: "hi"))
  let b = st.projectedValue
  check(st.wrappedValue.a == 10, "@State initial value")
  b.a.wrappedValue = 42
  check(st.wrappedValue.a == 42, "@Binding dynamicMember write-back")

  let arrState = State(wrappedValue: ["x", "y", "z"])
  arrState.projectedValue[1].wrappedValue = "Y"
  check(arrState.wrappedValue == ["x", "Y", "z"], "@Binding MutableCollection subscript")

  var arr = ["a", "b", "c", "d"]
  arr.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
  check(arr == ["b", "c", "a", "d"], "MutableCollection.move(fromOffsets:toOffset:)")

  let focus = FocusState<Bool>()
  check(focus.wrappedValue == false, "@FocusState<Bool> defaults false")
  focus.projectedValue.wrappedValue = true
  check(focus.wrappedValue == true, "@FocusState<Bool>.Binding updates focus")

  let optFocus = FocusState<String?>()
  check(optFocus.wrappedValue == nil, "@FocusState<String?> defaults nil")
  optFocus.wrappedValue = "search"
  check(optFocus.wrappedValue == "search", "@FocusState<String?> updates value")

  // @AppStorage backed by real UserDefaults.standard
  let kBool = "kido.sui.test.bool.\(UUID().uuidString)"
  let kInt = "kido.sui.test.int.\(UUID().uuidString)"
  let kStr = "kido.sui.test.str.\(UUID().uuidString)"
  let kEnum = "kido.sui.test.enum.\(UUID().uuidString)"
  let kOpt = "kido.sui.test.opt.\(UUID().uuidString)"
  defer {
    for k in [kBool, kInt, kStr, kEnum, kOpt] {
      UserDefaults.standard.removeObject(forKey: k)
    }
  }
  let asBool = AppStorage(wrappedValue: false, kBool)
  let asInt = AppStorage(wrappedValue: 7, kInt)
  let asStr = AppStorage(wrappedValue: "def", kStr)
  let asEnum = AppStorage(wrappedValue: ThemeMode.light, kEnum)
  let asOpt = AppStorage<String?>(kOpt)
  check(asBool.wrappedValue == false && asInt.wrappedValue == 7 && asStr.wrappedValue == "def", "@AppStorage defaults")
  check(asEnum.wrappedValue == .light && asOpt.wrappedValue == nil, "@AppStorage enum/optional defaults")
  asBool.wrappedValue = true
  asInt.projectedValue.wrappedValue = 99
  asStr.wrappedValue = "saved"
  asEnum.wrappedValue = .dark
  asOpt.wrappedValue = "present"
  check(UserDefaults.standard.bool(forKey: kBool) == true, "@AppStorage persisted Bool")
  check(UserDefaults.standard.integer(forKey: kInt) == 99, "@AppStorage persisted Int via Binding")
  check(UserDefaults.standard.string(forKey: kStr) == "saved", "@AppStorage persisted String")
  check(asEnum.wrappedValue == .dark && UserDefaults.standard.string(forKey: kEnum) == "dark", "@AppStorage persisted RawRepresentable")
  check(asOpt.wrappedValue == "present", "@AppStorage persisted String?")

  // EnvironmentValues & custom EnvironmentKey
  var env = EnvironmentValues()
  check(env.customValue == "default-env", "EnvironmentKey defaultValue")
  env.customValue = "override"
  check(env.customValue == "override", "EnvironmentKey write/read")
  check(CustomEnvKey._valuesEqual("a", "a") && !CustomEnvKey._valuesEqual("a", "b"), "EnvironmentKey._valuesEqual")
}

/* --- 3. Colors, Text, LocalizedStringKey, Shapes --- */

func testColorTextShapes() {
  let suiColor = Color(.sRGB, red: 0.25, green: 0.5, blue: 0.75, opacity: 0.8)
  let nsCol = NSColor(suiColor)
  let roundNS = Color(nsColor: nsCol)
  let nsCol2 = NSColor(roundNS)
  check(abs(nsCol2.redComponent - 0.25) < 0.01 && abs(nsCol2.greenComponent - 0.5) < 0.01 &&
        abs(nsCol2.blueComponent - 0.75) < 0.01 && abs(nsCol2.alphaComponent - 0.8) < 0.01,
        "Color <-> NSColor round-trip")

  let uiCol = UIColor(suiColor)
  let roundUI = Color(uiColor: uiCol)
  let uiCol2 = UIColor(roundUI)
  var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
  _ = uiCol2.getRed(&r, green: &g, blue: &b, alpha: &a)
  check(abs(r - 0.25) < 0.01 && abs(g - 0.5) < 0.01 && abs(b - 0.75) < 0.01 && abs(a - 0.8) < 0.01,
        "Color <-> UIColor round-trip")

  let n = 42
  let key: LocalizedStringKey = "Count: \(n, specifier: "%lld") items"
  let t = Text(key) + Text("!")
  check(t == (Text(key) + Text("!")), "LocalizedStringKey interpolation + Text concatenation")

  let p = RoundedRectangle(cornerRadius: 8).path(in: CGRect(x: 10, y: 20, width: 100, height: 50))
  check(p.boundingRect.size.width == 100 && p.boundingRect.size.height == 50, "RoundedRectangle path boundingRect")
}

/* --- 4. ViewBuilder, Layout Geometry, Custom Layout Protocol --- */

struct TwoColumnLayout: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    var totalW: CGFloat = 0
    var maxH: CGFloat = 0
    for s in subviews {
      let sz = s.sizeThatFits(.unspecified)
      totalW += sz.width
      maxH = max(maxH, sz.height)
    }
    return CGSize(width: totalW, height: maxH)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = bounds.origin.x
    for s in subviews {
      let sz = s.sizeThatFits(.unspecified)
      s.place(at: CGPoint(x: x, y: bounds.origin.y), anchor: .topLeading, proposal: ProposedViewSize(sz))
      x += sz.width
    }
  }
}

func testLayoutEngine() {
  struct LayoutTestView: View {
    let showExtra: Bool
    let rows = [ListRow(id: 1, title: "One"), ListRow(id: 2, title: "Two")]

    var body: some View {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 5) {
          Color.red.frame(width: 40, height: 20)
          Color.blue.frame(width: 60, height: 30)
        }
        if showExtra {
          Color.green.frame(width: 100, height: 25)
        } else {
          EmptyView()
        }
        ForEach(rows) { row in
          Text(row.title).frame(width: 80, height: 15)
        }
      }
      .padding(EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6))
    }
  }

  let host1 = NSHostingView(rootView: LayoutTestView(showExtra: true))
  let sz1 = host1.sizeThatFits(in: CGSize(width: 400, height: 400))
  // HStack: w=105, h=30; green: w=100, h=25; 2 rows: 15 each; 3 gaps*10=30 -> inner h=115 + 8 = 123, inner w=105 + 12 = 117
  check(abs(sz1.width - 117) < 0.5, "VStack/HStack/ForEach measured width=\(sz1.width) expected 117")
  check(abs(sz1.height - 123) < 0.5, "VStack/HStack/ForEach measured height=\(sz1.height) expected 123")

  let host2 = NSHostingView(rootView: LayoutTestView(showExtra: false))
  let sz2 = host2.sizeThatFits(in: CGSize(width: 400, height: 400))
  // Without green: 30 + 15 + 15 + 2*10 = 80 + 8 = 88
  check(abs(sz2.height - 88) < 0.5, "ConditionalContent false branch height=\(sz2.height) expected 88")

  // Custom Layout protocol
  let customHost = NSHostingView(rootView: TwoColumnLayout() {
    Color.red.frame(width: 50, height: 20)
    Color.blue.frame(width: 70, height: 40)
  })
  let customSz = customHost.sizeThatFits(in: CGSize(width: 300, height: 300))
  check(abs(customSz.width - 120) < 0.5 && abs(customSz.height - 40) < 0.5,
        "Custom Layout protocol sizeThatFits=\(customSz) expected (120, 40)")

  // GeometryReader receives exact container size
  var observedGeoSize = CGSize.zero
  let geoHost = NSHostingView(rootView: GeometryReader { proxy in
    let _ = { observedGeoSize = proxy.size }()
    Color.clear
  })
  geoHost.frame = CGRect(x: 0, y: 0, width: 512, height: 384)
  geoHost.layout()
  check(abs(observedGeoSize.width - 512) < 0.5 && abs(observedGeoSize.height - 384) < 0.5,
        "GeometryReader proxy.size=\(observedGeoSize) expected (512, 384)")
}

/* --- 5. NSViewRepresentable + NSHostingView + Reactive ObservableObject + Teardown --- */

final class RepTracker {
  var coordCreated = 0
  var made = 0
  var updated = 0
  var dismantled = 0
  var lastValue = -1
  weak var createdView: AnyObject?
}

struct TestNSRep: NSViewRepresentable {
  final class Coordinator {
    let tracker: RepTracker
    init(_ tracker: RepTracker) {
      self.tracker = tracker
      tracker.coordCreated += 1
    }
  }

  let tracker: RepTracker
  let value: Int

  func makeCoordinator() -> Coordinator { Coordinator(tracker) }

  func makeNSView(context: Context) -> NSView {
    tracker.made += 1
    let v = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    tracker.createdView = v
    return v
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    tracker.updated += 1
    tracker.lastValue = value
  }

  static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
    coordinator.tracker.dismantled += 1
  }
}

func testAppKitHostingAndLifecycle() {
  let tracker = RepTracker()
  var appeared = 0
  var disappeared = 0
  var observedChange = -1
  var envSeen = ""
  let subject = PassthroughSubject<Int, Never>()
  var receivedSum = 0

  struct HostRoot: View {
    @ObservedObject var vm: TestModel
    @Environment(\.customValue) var customVal
    let tracker: RepTracker
    let subject: PassthroughSubject<Int, Never>
    let onAppearCb: () -> Void
    let onDisappearCb: () -> Void
    let onChangeCb: (Int) -> Void
    let onEnvCb: (String) -> Void
    let onRecvCb: (Int) -> Void

    var body: some View {
      let _ = onEnvCb(customVal)
      VStack {
        Text("Val: \(vm.count)")
        TestNSRep(tracker: tracker, value: vm.count)
          .frame(width: 200, height: 120)
      }
      .onAppear(perform: onAppearCb)
      .onDisappear(perform: onDisappearCb)
      .onChange(of: vm.count, perform: onChangeCb)
      .onReceive(subject, perform: onRecvCb)
    }
  }

  weak var weakHost: AnyObject?
  weak var weakVM: TestModel?

  autoreleasepool {
    let vm = TestModel()
    weakVM = vm
    let root = HostRoot(
      vm: vm,
      tracker: tracker,
      subject: subject,
      onAppearCb: { appeared += 1 },
      onDisappearCb: { disappeared += 1 },
      onChangeCb: { observedChange = $0 },
      onEnvCb: { envSeen = $0 },
      onRecvCb: { receivedSum += $0 }
    ).environment(\.customValue, "injected-mac")

    let host = NSHostingView(rootView: root)
    weakHost = host

    check(envSeen == "injected-mac", "@Environment propagation inside NSHostingView")
    check(appeared == 1, ".onAppear fired once on initial mount")
    check(tracker.coordCreated == 1 && tracker.made == 1 && tracker.updated == 1 && tracker.lastValue == 0,
          "NSViewRepresentable initial mount lifecycle")
    check(host.subviews.contains(where: { $0 === (tracker.createdView as? NSView) }),
          "NSViewRepresentable view mounted directly in NSHostingView.subviews")

    // Reactive @Published burst -> coalesces into a SINGLE in-place update after willSet commits!
    let firstViewId = tracker.createdView.map(ObjectIdentifier.init)
    vm.count = 1
    vm.count = 2
    vm.count = 7
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    check(tracker.made == 1, "NSViewRepresentable NOT recreated on @Published update (zero GPU churn!)")
    check(tracker.updated == 2 && tracker.lastValue == 7, "NSViewRepresentable coalesced burst into 1 updateNSView (updated=\(tracker.updated), last=\(tracker.lastValue))")
    check(tracker.createdView.map(ObjectIdentifier.init) == firstViewId, "NSView identity preserved")
    check(observedChange == 7, ".onChange fired on state change")

    // Combine .onReceive delivery
    subject.send(10)
    subject.send(5)
    check(receivedSum == 15, ".onReceive delivered Combine values")
  }

  // Zero retain cycles & clean dismantle on host deinit!
  check(weakHost == nil, "NSHostingView deallocated with zero retain cycles")
  check(weakVM == nil, "ObservedObject VM deallocated with zero retain cycles")
  check(tracker.dismantled == 1, "NSViewRepresentable dismantleNSView fired on host deinit")
  check(disappeared == 1, ".onDisappear fired on host teardown")

  // Publishing after host deinit must NOT fire cancelled .onReceive
  subject.send(100)
  check(receivedSum == 15, ".onReceive subscription cancelled on host deinit")
}

/* --- 6. UIViewRepresentable + UIHostingController (Catalyst Zero-Copy Direct Mount) --- */

struct TestUIRep: UIViewRepresentable {
  final class Coordinator {
    let tracker: RepTracker
    init(_ tracker: RepTracker) {
      self.tracker = tracker
      tracker.coordCreated += 1
    }
  }

  let tracker: RepTracker
  let value: Int

  func makeCoordinator() -> Coordinator { Coordinator(tracker) }

  func makeUIView(context: Context) -> UIView {
    tracker.made += 1
    let v = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
    tracker.createdView = v
    return v
  }

  func updateUIView(_ uiView: UIView, context: Context) {
    tracker.updated += 1
    tracker.lastValue = value
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
    return CGSize(width: 640, height: 480)
  }

  static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
    coordinator.tracker.dismantled += 1
  }
}

func testUIKitCatalystHosting() {
  let tracker = RepTracker()
  weak var weakHC: AnyObject?
  weak var weakVM: TestModel?

  struct CatalystRoot: View {
    @ObservedObject var vm: TestModel
    let tracker: RepTracker

    var body: some View {
      ZStack {
        TestUIRep(tracker: tracker, value: vm.count)
        Button("Inc") {
          vm.count += 1
        }
      }
    }
  }

  autoreleasepool {
    let vm = TestModel()
    weakVM = vm
    let hc = UIHostingController(rootView: CatalystRoot(vm: vm, tracker: tracker))
    hc.sizingOptions = .preferredContentSize
    weakHC = hc

    let rootUIView = hc.view
    check(tracker.made == 1 && tracker.coordCreated == 1 && tracker.updated == 1,
          "UIViewRepresentable mounted via UIHostingController.loadView")
    let directSub = rootUIView.subviews.contains(where: { ($0 as AnyObject) === tracker.createdView })
    check(directSub, "UIViewRepresentable mounted DIRECTLY into UIHostingController.view (zero-copy GPU layer safe!)")

    let fit = hc.sizeThatFits(in: CGSize(width: 800, height: 600))
    check(abs(fit.width - 640) < 0.5 && abs(fit.height - 480) < 0.5,
          "UIHostingController.sizeThatFits uses UIViewRepresentable.sizeThatFits (\(fit))")

    // Mutate state & verify zero view recreation (coalesced on main queue)
    let origId = tracker.createdView.map(ObjectIdentifier.init)
    vm.count = 3
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    check(tracker.made == 1 && tracker.lastValue == 3, "UIViewRepresentable updated in-place")
    check(tracker.createdView.map(ObjectIdentifier.init) == origId, "UIView identity preserved across updates")

    // Trigger live native UIButton subview action -> mutates vm.count -> updates UIViewRepresentable!
    let selSend = Selector(("sendActionsForControlEvents:"))
    var tappedBtn = false
    for sub in rootUIView.subviews {
      if let obj = sub as? NSObject, obj.responds(to: selSend) {
        obj.perform(selSend, with: NSNumber(value: 1 << 6))
        tappedBtn = true
        break
      }
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    check(tappedBtn && vm.count == 4 && tracker.lastValue == 4,
          "Live UIButton action mutated state and updated mounted UIViewRepresentable (count=\(vm.count), last=\(tracker.lastValue))")
  }

  check(weakHC == nil, "UIHostingController deallocated with zero retain cycles")
  check(weakVM == nil, "Catalyst ObservedObject VM deallocated with zero retain cycles")
  check(tracker.dismantled == 1, "UIViewRepresentable dismantleUIView fired on deinit")
}

func testConcurrentStateSafety() {
  let st = State(wrappedValue: 0)
  let group = DispatchGroup()
  for i in 1...8 {
    group.enter()
    DispatchQueue.global().async {
      for j in 0..<200 {
        st.wrappedValue = i * 1000 + j
        _ = st.wrappedValue
      }
      group.leave()
    }
  }
  group.wait()
  check(st.wrappedValue >= 1000, "Concurrent @State reads/writes safe with zero deadlocks/crashes")
}

/* --- SwiftUI ABI, Reflection, State, and Hosting Edge-Case Suite --- */

final class SOTrackerModel: ObservableObject {
  static var initCount = 0
  @Published var n: Int = 10
  init() { SOTrackerModel.initCount += 1 }
}

final class EnvObjModel: ObservableObject {
  @Published var label: String = "initial"
}

struct ReentrantEq: Equatable {
  let id: Int
  let onCompare: () -> Void
  static func == (lhs: ReentrantEq, rhs: ReentrantEq) -> Bool {
    lhs.onCompare()
    return lhs.id == rhs.id
  }
}

final class TabRepTracker {
  var made: [String: Int] = [:]
  var dismantled: [String: Int] = [:]
  var views: [String: UIView] = [:]
}

struct TabUIRep: UIViewRepresentable {
  let tabId: String
  let tracker: TabRepTracker

  func makeUIView(context: Context) -> UIView {
    tracker.made[tabId, default: 0] += 1
    let v = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    tracker.views[tabId] = v
    return v
  }

  func updateUIView(_ uiView: UIView, context: Context) {
    _ = (uiView, context)
  }

  static func dismantleUIView(_ uiView: UIView, coordinator: Void) {
    _ = (uiView, coordinator)
  }
}

struct TrackedTabUIRep: UIViewRepresentable {
  let tabId: String
  let tracker: TabRepTracker

  final class Coord {
    let tabId: String
    let tracker: TabRepTracker
    init(tabId: String, tracker: TabRepTracker) {
      self.tabId = tabId
      self.tracker = tracker
    }
  }

  func makeCoordinator() -> Coord { Coord(tabId: tabId, tracker: tracker) }

  func makeUIView(context: Context) -> UIView {
    tracker.made[tabId, default: 0] += 1
    let v = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    tracker.views[tabId] = v
    return v
  }

  func updateUIView(_ uiView: UIView, context: Context) {
    _ = (uiView, context)
  }

  static func dismantleUIView(_ uiView: UIView, coordinator: Coord) {
    _ = uiView
    coordinator.tracker.dismantled[coordinator.tabId, default: 0] += 1
  }
}

struct TestUIVCRep: UIViewControllerRepresentable {
  let tracker: RepTracker

  final class Coord {
    let tracker: RepTracker
    init(_ t: RepTracker) { self.tracker = t }
  }

  func makeCoordinator() -> Coord {
    tracker.coordCreated += 1
    return Coord(tracker)
  }

  func makeUIViewController(context: Context) -> UIViewController {
    tracker.made += 1
    let vc = UIViewController(nibName: nil, bundle: nil)
    tracker.createdView = vc.view
    return vc
  }

  func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
    _ = (uiViewController, context)
    tracker.updated += 1
  }

  static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: Coord) {
    _ = uiViewController
    coordinator.tracker.dismantled += 1
  }
}

struct AlphaNSRep: NSViewRepresentable {
  let onView: (NSView) -> Void
  func makeNSView(context: Context) -> NSView {
    let v = NSView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
    v.alphaValue = 0.42
    onView(v)
    return v
  }
  func updateNSView(_ nsView: NSView, context: Context) {
    _ = context
    onView(nsView)
  }
}

func testSwiftUIABIReflectionAndLifecycleEdges() {
  // New @frozen MemoryLayout ground-truth checks
  checkLayout("Font.Weight", Font.Weight.self, size: 8, align: 8, stride: 8)
  checkLayout("EnvironmentObject<EnvObjModel>", EnvironmentObject<EnvObjModel>.self, size: 16, align: 8, stride: 16)
  checkLayout("SceneStorage<Int>", SceneStorage<Int>.self, size: 56, align: 8, stride: 56)
  checkLayout("Visibility", Visibility.self, size: 1, align: 1, stride: 1)
  checkLayout("Gradient", Gradient.self, size: 8, align: 8, stride: 8)
  checkLayout("Gradient.Stop", Gradient.Stop.self, size: 16, align: 8, stride: 16)
  checkLayout("LinearGradient", LinearGradient.self, size: 40, align: 8, stride: 40)
  checkLayout("AngularGradient", AngularGradient.self, size: 40, align: 8, stride: 40)
  checkLayout("Path", Path.self, size: 33, align: 8, stride: 40)
  checkLayout("EventModifiers", EventModifiers.self, size: 8, align: 8, stride: 8)

  check(LinearGradient.Body.self == _ShapeView<Rectangle, LinearGradient>.self,
        "LinearGradient.Body == _ShapeView<Rectangle, LinearGradient>")
  check(AngularGradient.Body.self == _ShapeView<Rectangle, AngularGradient>.self,
        "AngularGradient.Body == _ShapeView<Rectangle, AngularGradient>")
  check(Font.Weight.bold != Font.Weight.regular && Font.Weight.semibold != Font.Weight.medium,
        "Font.Weight distinct Apple CGFloat constants")

  // Path roundedRect storage case
  var rp = Path(roundedRect: CGRect(x: 4, y: 8, width: 50, height: 20), cornerRadius: 6)
  check(!rp.isEmpty && rp.boundingRect.size.width == 50 && rp.boundingRect.origin.y == 8,
        "Path.Storage.roundedRect boundingRect & non-empty")
  rp.addLine(to: CGPoint(x: 100, y: 100))
  check(rp.boundingRect.size.width >= 96, "Path.Storage.roundedRect mutates cleanly to .path")

  // View.disabled(_:) nested semantics (disabled(true) wrapping disabled(false) stays disabled!)
  var seenInnerEnabled = true
  struct DisabledProbe: View {
    @Environment(\.isEnabled) var isEnabled
    let report: (Bool) -> Void
    var body: some View {
      report(isEnabled)
      return Text("probe")
    }
  }
  _ = NSHostingView(rootView: DisabledProbe { seenInnerEnabled = $0 }.disabled(false).disabled(true))
  check(seenInnerEnabled == false, "nested disabled(false) inside disabled(true) keeps isEnabled == false")

  // Log.runtimeIssuesLog real OSLog & EnvironmentValues() inside evaluation inherits active env
  let logObj = Log.runtimeIssuesLog
  check(type(of: logObj) == OSLog.self, "Log.runtimeIssuesLog is real OSLog")
  var precompiledEnvScheme: ColorScheme = .light
  struct PrecompiledEnvProbe: View {
    let report: (ColorScheme) -> Void
    var body: some View {
      report(EnvironmentValues().colorScheme)
      return EmptyView()
    }
  }
  _ = NSHostingView(rootView: PrecompiledEnvProbe { precompiledEnvScheme = $0 }.environment(\.colorScheme, .dark))
  check(precompiledEnvScheme == .dark, "EnvironmentValues() inside eval inherits active .environment")

  // @EnvironmentObject injection and projected binding mutation
  let envModel = EnvObjModel()
  var envObjObserved: String = ""
  var envObjBinding: Binding<String>? = nil
  struct EnvObjChild: View {
    @EnvironmentObject var model: EnvObjModel
    let onRead: (String, Binding<String>) -> Void
    var body: some View {
      onRead(model.label, $model.label)
      return Text(model.label)
    }
  }
  let envHost = NSHostingView(rootView: EnvObjChild { s, b in
    envObjObserved = s
    envObjBinding = b
  }.environmentObject(envModel))
  check(envObjObserved == "initial", "@EnvironmentObject reads injected ObservableObject")
  envObjBinding?.wrappedValue = "updated"
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
  check(envModel.label == "updated" && envObjObserved == "updated",
        "@EnvironmentObject projected binding mutates & re-renders")
  _ = envHost

  // @StateObject multi-read + Button closure mutation preserves single persistent instance
  SOTrackerModel.initCount = 0
  var soIds: [ObjectIdentifier] = []
  var soLastN = 0
  struct StateObjView: View {
    @StateObject var vm = SOTrackerModel()
    let onRender: (ObjectIdentifier, ObjectIdentifier, Int) -> Void
    var body: some View {
      let id1 = ObjectIdentifier(vm)
      let id2 = ObjectIdentifier(vm)
      onRender(id1, id2, vm.n)
      return VStack {
        Text("n=\(vm.n)")
        Button("Bump") {
          vm.n += 5
        }
      }
    }
  }
  let soHC = UIHostingController(rootView: StateObjView { a, b, val in
    soIds.append(a)
    soIds.append(b)
    soLastN = val
  })
  // Setting rootView BEFORE accessing .view must NOT force loadView()!
  check(!soHC.isViewLoaded, "UIHostingController.isViewLoaded is false before .view accessed")
  soHC.rootView = StateObjView { a, b, val in
    soIds.append(a)
    soIds.append(b)
    soLastN = val
  }
  check(!soHC.isViewLoaded, "mutating rootView before loadView does not prematurely load view")
  let soRootView = soHC.view
  check(SOTrackerModel.initCount == 1, "@StateObject thunk invoked exactly once (count=\(SOTrackerModel.initCount))")
  check(soIds.count == 2 && soIds[0] == soIds[1] && soLastN == 10,
        "@StateObject multi-read in body returns exact same instance")
  // Trigger live UIButton -> mutates vm.n += 5 -> old button destroyed mid-render (also exercises MRC UAF guard!)
  let selSend = Selector(("sendActionsForControlEvents:"))
  for sub in soRootView.subviews {
    if let obj = sub as? NSObject, obj.responds(to: selSend) {
      obj.perform(selSend, with: NSNumber(value: 1 << 6))
      break
    }
  }
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
  check(SOTrackerModel.initCount == 1 && soLastN == 15 && soIds.last == soIds.first,
        "Button mutating @StateObject preserves single instance and survives button rebuild (n=\(soLastN), inits=\(SOTrackerModel.initCount))")

  // Re-entrant Equatable.== in onChange does NOT deadlock
  let reModel = TestModel()
  var eqCalls = 0
  var onChangeFired = 0
  struct ReentrantOnChangeView: View {
    @ObservedObject var vm: TestModel
    let onEq: () -> Void
    let onChg: () -> Void
    var body: some View {
      Text("v=\(vm.count)")
        .onChange(of: ReentrantEq(id: vm.count, onCompare: onEq)) { _ in
          onChg()
        }
    }
  }
  let reHost = NSHostingView(rootView: ReentrantOnChangeView(
    vm: reModel,
    onEq: {
      eqCalls += 1
      _ = reModel.count
    },
    onChg: { onChangeFired += 1 }
  ))
  reModel.count = 2
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
  check(eqCalls >= 1 && onChangeFired == 1, "onChange Equatable.== executes outside lock without deadlock")
  _ = reHost

  // Z-Order Non-Occlusion: background chrome stays BEHIND mounted UIViewRepresentable across state updates!
  let zTracker = RepTracker()
  let zModel = TestModel()
  struct ZOrderRoot: View {
    @ObservedObject var vm: TestModel
    let tracker: RepTracker
    var body: some View {
      ZStack {
        Color.black
        TestUIRep(tracker: tracker, value: vm.count)
        Color.red
      }
    }
  }
  let zHC = UIHostingController(rootView: ZOrderRoot(vm: zModel, tracker: zTracker))
  let zRoot = zHC.view
  zModel.count = 7
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
  let zSubs = zRoot.subviews
  let repIdx = zSubs.firstIndex(where: { ($0 as AnyObject) === zTracker.createdView })
  check(zTracker.made == 1 && zSubs.count == 3 && repIdx == 1,
        "Z-order preserved [bg, rep, overlay] without recreating representable (made=\(zTracker.made), repIdx=\(String(describing: repIdx)), count=\(zSubs.count))")

  // ForEach tab-0 removal: removing tab 0 keeps tab 1 representable alive and untouched!
  final class TabsModel: ObservableObject {
    @Published var tabs: [String] = ["tabA", "tabB", "tabC"]
  }
  let tabTracker = TabRepTracker()
  let tabsModel = TabsModel()
  struct TabsView: View {
    @ObservedObject var vm: TabsModel
    let tracker: TabRepTracker
    var body: some View {
      HStack {
        ForEach(vm.tabs, id: \.self) { tid in
          TrackedTabUIRep(tabId: tid, tracker: tracker)
        }
      }
    }
  }
  let tabHC = UIHostingController(rootView: TabsView(vm: tabsModel, tracker: tabTracker))
  _ = tabHC.view
  let tabBViewBefore = tabTracker.views["tabB"].map(ObjectIdentifier.init)
  tabsModel.tabs.removeFirst() // Close tabA!
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
  let tabBViewAfter = tabTracker.views["tabB"].map(ObjectIdentifier.init)
  check(tabTracker.dismantled["tabA"] == 1 && tabTracker.dismantled["tabB", default: 0] == 0 &&
        tabTracker.made["tabB"] == 1 && tabBViewBefore == tabBViewAfter,
        "ForEach removing tab 0 dismantles tabA while keeping tabB representable alive untouched")

  // NaN / Infinity layout and Color(hue:) safety
  let nanColor = Color(hue: .nan, saturation: .infinity, brightness: -.infinity, opacity: .nan)
  let nanView = VStack(spacing: .nan) {
    nanColor
    Text("Safe").frame(width: .nan, height: .infinity).padding(.nan).opacity(.nan).cornerRadius(.nan)
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 0))]) {
      Text("A")
      Text("B")
    }
  }
  let nanHost = NSHostingView(rootView: nanView)
  let nanSz = nanHost.sizeThatFits(in: CGSize(width: CGFloat.nan, height: CGFloat.infinity))
  check(nanSz.width.isFinite && nanSz.height.isFinite && nanSz.width >= 0 && nanSz.height >= 0,
        "NaN/Inf Color & layout produce finite non-negative size (\(nanSz))")

  // Multi-thread _SuiContextStack isolation via concurrent UIHostingController.sizeThatFits
  struct MTEnvProbe: View {
    let expected: ColorScheme
    let onCheck: (Bool) -> Void
    var body: some View {
      let got = EnvironmentValues().colorScheme
      onCheck(got == expected)
      return Text("mt")
    }
  }
  let mtGroup = DispatchGroup()
  var mtErrors: Int32 = 0
  let mtLock = NSLock()
  for t in 0..<8 {
    mtGroup.enter()
    DispatchQueue.global().async {
      let expected: ColorScheme = (t % 2 == 0) ? .dark : .light
      let hc = UIHostingController(rootView: MTEnvProbe(expected: expected) { ok in
        if !ok {
          mtLock.lock(); mtErrors += 1; mtLock.unlock()
        }
      }.environment(\.colorScheme, expected))
      for _ in 0..<40 {
        _ = hc.sizeThatFits(in: CGSize(width: 200, height: 100))
      }
      mtGroup.leave()
    }
  }
  mtGroup.wait()
  check(mtErrors == 0, "per-thread _SuiContextStack has zero cross-thread env leaks (errors=\(mtErrors))")

  // GeometryReader teardown zero retain cycle
  weak var weakGeoHC: UIHostingController<GeometryReader<Text>>? = nil
  autoreleasepool {
    let ghc = UIHostingController(rootView: GeometryReader { geo in Text("w=\(Int(geo.size.width))") })
    weakGeoHC = ghc
    _ = ghc.view
  }
  check(weakGeoHC == nil, "GeometryReader UIHostingController deallocates with zero retain cycles")

  // SubscriptionView latest action + cancel on disappear, and .task cancellation
  let subj = PassthroughSubject<Int, Never>()
  var recvLog: [String] = []
  final class SubToggleModel: ObservableObject {
    @Published var show = true
    @Published var tag = "v1"
  }
  let subModel = SubToggleModel()
  struct SubTestView: View {
    @ObservedObject var vm: SubToggleModel
    let pub: PassthroughSubject<Int, Never>
    let log: (String) -> Void
    var body: some View {
      if vm.show {
        let curTag = vm.tag
        Text(curTag).onReceive(pub) { n in
          log("\(curTag):\(n)")
        }
      } else {
        EmptyView()
      }
    }
  }
  let subHost = NSHostingView(rootView: SubTestView(vm: subModel, pub: subj) { recvLog.append($0) })
  subj.send(1)
  subModel.tag = "v2"
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
  subj.send(2)
  subModel.show = false
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
  subj.send(3)
  check(recvLog == ["v1:1", "v2:2"], "SubscriptionView uses latest closure and cancels on disappear (\(recvLog))")
  _ = subHost

  // .task runs on appear and cancels cleanly on disappear / host teardown
  final class TaskStateBox: @unchecked Sendable {
    let lock = NSLock()
    var started = false
    var cancelled = false
    let startedSem = DispatchSemaphore(value: 0)
    let doneSem = DispatchSemaphore(value: 0)
  }
  let taskBox = TaskStateBox()
  autoreleasepool {
    let thc = UIHostingController(rootView: Text("async").task {
      taskBox.lock.withLock { taskBox.started = true }
      taskBox.startedSem.signal()
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 2_000_000)
      }
      taskBox.lock.withLock { taskBox.cancelled = true }
      taskBox.doneSem.signal()
    })
    _ = thc.view
    _ = taskBox.startedSem.wait(timeout: .now() + 1.0)
  }
  _ = taskBox.doneSem.wait(timeout: .now() + 1.0)
  let taskOk = taskBox.lock.withLock { taskBox.started && taskBox.cancelled }
  check(taskOk, ".task launches on appear and cancels on host teardown")

  // TupleView wrapping a single struct view (Text)
  let singleTupHost = NSHostingView(rootView: TupleView(Text("solo")))
  let tupHasSolo = singleTupHost.subviews.contains { sub in
    if let tf = sub as? NSTextField { return tf.stringValue == "solo" }
    return false
  }
  check(tupHasSolo, "single-element TupleView(Text(\"solo\")) evaluates cleanly")

  // NavigationPath + NavigationStack
  var navPath = NavigationPath()
  navPath.append("detail1")
  navPath.append(2)
  check(navPath.count == 2 && !navPath.isEmpty, "NavigationPath append & count")
  navPath.removeLast()
  check(navPath.count == 1, "NavigationPath removeLast")
  _ = NSHostingView(rootView: NavigationStack { Text("Home") })

  // OptionSet raw values
  check(SafeAreaRegions.all.rawValue == UInt.max, "SafeAreaRegions.all == UInt.max")
  check(ContentShapeKinds.focusEffect.rawValue == (1 << 4) && ContentShapeKinds.accessibility.rawValue == (1 << 6),
        "ContentShapeKinds focusEffect/accessibility bit positions")
  check(SubmitTriggers.search.rawValue == (1 << 2), "SubmitTriggers.search == 1 << 2")
  check(EventModifiers.all.rawValue == 63, "EventModifiers.all == 63")

  // UIViewControllerRepresentable hosting + NSViewRepresentable style preservation
  let vcTracker = RepTracker()
  autoreleasepool {
    let vchc = UIHostingController(rootView: TestUIVCRep(tracker: vcTracker))
    let rv = vchc.view
    check(vcTracker.made == 1 && vcTracker.updated == 1 &&
          rv.subviews.contains(where: { ($0 as AnyObject) === vcTracker.createdView }),
          "UIViewControllerRepresentable mounted and updated")
  }
  check(vcTracker.dismantled == 1, "UIViewControllerRepresentable dismantleUIViewController fired")

  var alphaView: NSView? = nil
  let alphaHost = NSHostingView(rootView: AlphaNSRep { alphaView = $0 })
  alphaHost.setFrameSize(NSSize(width: 400, height: 300))
  check(alphaView != nil && abs(Double(alphaView!.alphaValue) - 0.42) < 0.01,
        "NSViewRepresentable frame updates do NOT clobber custom alphaValue")

  // UITextField live onChange target/action updates Binding<String>
  let tfState = State(wrappedValue: "abc")
  let tfHC = UIHostingController(rootView: TextField("Name", text: tfState.projectedValue))
  let tfRoot = tfHC.view
  let selSetText = Selector(("setText:"))
  for sub in tfRoot.subviews {
    if let obj = sub as? NSObject, obj.responds(to: selSetText) && obj.responds(to: selSend) {
      obj.perform(selSetText, with: "hello-edited")
      obj.perform(selSend, with: NSNumber(value: 1 << 17))
      break
    }
  }
  check(tfState.wrappedValue == "hello-edited",
        "UITextField editingChanged action updates SwiftUI Binding (\(tfState.wrappedValue))")

  // LocalizedStringKey literal % and interpolated literal % + KeyboardShortcut
  let pctLiteral: LocalizedStringKey = "100% done"
  let pctLitHost = NSHostingView(rootView: Text(pctLiteral))
  let pctLitStr = (pctLitHost.subviews.compactMap { $0 as? NSTextField }.first)?.stringValue ?? ""
  check(pctLitStr == "100% done", "LocalizedStringKey literal percent preserved (\(pctLitStr))")
  let pctInterp: LocalizedStringKey = "100% done: \(42)"
  let pctInterpHost = NSHostingView(rootView: Text(pctInterp))
  let pctInterpStr = (pctInterpHost.subviews.compactMap { $0 as? NSTextField }.first)?.stringValue ?? ""
  check(pctInterpStr == "100% done: 42",
        "LocalizedStringKey interpolated literal percent preserved (\(pctInterpStr))")
  let ks = KeyboardShortcut(.return, modifiers: [.command, .shift])
  check(ks.key == .return && ks.modifiers == [.command, .shift], "KeyboardShortcut uses KeyEquivalent & EventModifiers")
}

struct _TahoePillButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .padding(8)
      .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
  }
}

struct _TahoeBoundsPrefKey: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? { nil }
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    if let n = nextValue() { value = n }
  }
}

struct _TahoeEnvMod: ViewModifier {
  @Environment(\.colorScheme) var scheme
  let onEval: (ColorScheme) -> Void
  func body(content: Content) -> some View {
    onEval(scheme)
    return content
  }
}

func testTahoeChromeAndLayoutPolish() {
  // 1. Custom Button child views & ButtonStyle render full child hierarchy
  var tapped = false
  let btnView = VStack(spacing: 8) {
    Button(action: { tapped = true }) {
      HStack(spacing: 6) {
        Image(systemName: "plus")
        Text("New Session")
      }
    }
    .buttonStyle(_TahoePillButtonStyle())
    Spacer()
    HStack {
      Button(action: {}) {
        Image(systemName: "gearshape")
          .frame(width: 40, height: 40)
      }
      .accessibilityLabel("Preferences")
      Spacer()
    }
  }
  .frame(width: 300, height: 600)
  .glassEffect(.regular, in: Capsule())

  let hc = UIHostingController(rootView: btnView)
  hc.view.frame = CGRect(x: 0, y: 0, width: 300, height: 600)
  hc.viewWillLayoutSubviews()
  let subs = hc.view.subviews.compactMap { $0 as? UIView }
  check(subs.count >= 5, "Tahoe: Button child views + ButtonStyle + glassEffect materialized (\(subs.count))")
  var hasGearAtBottom = false
  var hasCompactIcon = false
  var hasLabel = false
  for v in subs {
    let f = v.frame
    if f.size.width == 40 && f.size.height == 40 && f.origin.y >= 540 {
      hasGearAtBottom = true
    }
    if String(describing: type(of: v)).contains("UIImageView") && f.size.width <= 24 && f.size.height <= 24 {
      hasCompactIcon = true
    }
    if String(describing: type(of: v)).contains("UILabel") {
      hasLabel = true
    }
  }
  check(hasGearAtBottom, "Tahoe: HStack{Button; Spacer()} inside VStack pins gear button to bottom")
  check(hasCompactIcon, "Tahoe: Non-resizable SF Symbol renders at natural compact size inside 40x40 hit target")
  check(hasLabel, "Tahoe: Custom Button child label rendered as UILabel")
  _ = tapped

  // 2. _InsetViewModifier (safeAreaInset) top bar layout splits top bar (56pt) and base pane below
  let topBar = HStack(spacing: 8) {
    ZStack(alignment: .leading) {
      Text("Session Title").padding(.horizontal, 16)
    }
    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    .background(Material.ultraThin, in: Capsule())
    Image(systemName: "ellipsis")
      .frame(width: 40, height: 40)
      .background(Material.ultraThin, in: Circle())
  }
  .padding(.horizontal, 8)
  .padding(.top, 8)
  .padding(.bottom, 8)

  let insetView = ModifiedContent(
    content: Color.black,
    modifier: _InsetViewModifier(
      content: topBar,
      edge: .top,
      regions: .container,
      spacing: 0,
      alignmentKey: HorizontalAlignment.center.key
    )
  )
  let insetHC = UIHostingController(rootView: insetView)
  insetHC.view.frame = CGRect(x: 0, y: 0, width: 820, height: 620)
  insetHC.viewWillLayoutSubviews()
  let insetSubs = insetHC.view.subviews.compactMap { $0 as? UIView }
  let hasBaseBelow56 = insetSubs.contains { $0.frame.origin.y >= 55 && $0.frame.size.height <= 566 && $0.frame.size.width >= 818 }
  let hasTopTitle = insetSubs.contains { v in
    String(describing: type(of: v)).contains("UILabel") && v.frame.origin.y >= 0 && v.frame.origin.y < 56
  }
  let hasTopEllipsis = insetSubs.contains { v in
    String(describing: type(of: v)).contains("UIImageView") && v.frame.origin.x > 750 && v.frame.origin.y < 56
  }
  check(hasBaseBelow56 && hasTopTitle && hasTopEllipsis,
        "Tahoe: _InsetViewModifier places top bar (56pt) above base content with capsule title and ellipsis")

  // 3. PreferenceKey + Anchor<CGRect> resolution and custom ViewModifier @Environment injection
  var resolvedRect: CGRect = .zero
  var modScheme: ColorScheme = .light
  let prefView = ModifiedContent(
    content: Text("Anchored")
      .frame(width: 120, height: 32)
      .modifier(_AnchorWritingModifier<CGRect, _TahoeBoundsPrefKey>(
        anchor: .bounds,
        transform: { $0 }
      ))
      .modifier(_TahoeEnvMod { modScheme = $0 }),
    modifier: _OverlayModifier(
      overlay: _DelayedPreferenceView<_TahoeBoundsPrefKey, AnyView> { prefVal in
        AnyView(_PreferenceReadingView(value: prefVal) { anchor in
          GeometryReader { proxy in
            let _ = { if let a = anchor { resolvedRect = proxy[a] } }()
            Color.clear
          }
        })
      },
      alignment: .center
    )
  )
  .environment(\.colorScheme, .dark)
  let prefHC = UIHostingController(rootView: prefView)
  prefHC.view.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
  prefHC.viewWillLayoutSubviews()
  check(resolvedRect.size.width >= 119 && resolvedRect.size.height >= 31,
        "Tahoe: Anchor<CGRect> preference resolves live layout bounds (\(resolvedRect))")
  check(modScheme == .dark, "Tahoe: Custom ViewModifier receives injected @Environment(\\.colorScheme)")

  // 4. UIViewRepresentable updateUIView called immediately on initial mount
  let initTracker = RepTracker()
  let initHC = UIHostingController(rootView: TestUIRep(tracker: initTracker, value: 99))
  _ = initHC.view
  check(initTracker.made == 1 && initTracker.updated >= 1,
        "Tahoe: UIViewRepresentable invokes updateUIView on initial mount (made=\(initTracker.made), upd=\(initTracker.updated))")

  // 5. @frozen ScrollViewReader evaluates cleanly inside GeometryReader
  let svrView = GeometryReader { _ in
    ScrollViewReader { _ in
      Text("ChipItem")
    }
  }
  let svrHC = UIHostingController(rootView: svrView)
  svrHC.view.frame = CGRect(x: 0, y: 0, width: 400, height: 40)
  svrHC.viewWillLayoutSubviews()
  let hasChipLbl = svrHC.view.subviews.contains { String(describing: type(of: $0)).contains("UILabel") }
  check(hasChipLbl, "Tahoe: @frozen ScrollViewReader evaluates content inside GeometryReader")

  // 6. Existential stored properties (Any / any DynamicProperty) and CustomReflectable safety
  struct ExistentialView: View {
    let box: Any = State(initialValue: 1)
    let dpBox: any DynamicProperty = State(initialValue: 2)
    @State var realCount: Int = 7
    var body: some View {
      let _ = (box, dpBox)
      Text("ex=\(realCount)")
    }
  }
  struct ExistentialModifier: ViewModifier {
    let box: Any = State(initialValue: 3)
    let dpBox: any DynamicProperty = State(initialValue: 4)
    @Environment(\.colorScheme) var scheme
    func body(content: Content) -> some View {
      let _ = (box, dpBox, scheme)
      content
    }
  }
  struct CustomMirrorView: View, CustomReflectable {
    var payload: Int = 99
    var customMirror: Mirror {
      let kids: [(label: String?, value: Any)] = [
        (label: "fake1", value: State(initialValue: 10)),
        (label: "fake2", value: State(initialValue: 20)),
      ]
      return Mirror(self, children: kids, displayStyle: .struct)
    }
    var body: some View { Text("cm=\(payload)") }
  }
  struct CustomMirrorMod: ViewModifier, CustomReflectable {
    var tag: Int = 5
    var customMirror: Mirror {
      let kids: [(label: String?, value: Any)] = [(label: "fake", value: State(initialValue: 1))]
      return Mirror(self, children: kids, displayStyle: .struct)
    }
    func body(content: Content) -> some View { content }
  }

  let exHC = UIHostingController(rootView: ExistentialView().modifier(ExistentialModifier()))
  exHC.view.frame = CGRect(x: 0, y: 0, width: 200, height: 60)
  exHC.viewWillLayoutSubviews()
  check(!exHC.view.subviews.isEmpty, "Existential Any / any DynamicProperty fields do not crash or corrupt memory")

  let cmHC = UIHostingController(rootView: CustomMirrorView().modifier(CustomMirrorMod()))
  cmHC.view.frame = CGRect(x: 0, y: 0, width: 200, height: 60)
  cmHC.viewWillLayoutSubviews()
  check(!cmHC.view.subviews.isEmpty, "CustomReflectable View & ViewModifier rejected safely without OOB")

  // 7. Sibling preference isolation (no lateral leakage, parent sees merged values)
  struct _SiblingPrefKey: PreferenceKey {
    static var defaultValue: String { "" }
    static func reduce(value: inout String, nextValue: () -> String) {
      let n = nextValue()
      if !n.isEmpty { value = value.isEmpty ? n : (value + "+" + n) }
    }
  }
  var siblingBSaw = "unset"
  var parentSaw = "unset"
  let prefScopeView = ModifiedContent(
    content: HStack {
      Text("A").modifier(_PreferenceWritingModifier<_SiblingPrefKey>(value: "A"))
      ModifiedContent(
        content: Text("B").modifier(_PreferenceWritingModifier<_SiblingPrefKey>(value: "B")),
        modifier: _OverlayModifier(
          overlay: _DelayedPreferenceView<_SiblingPrefKey, AnyView> { pv in
            AnyView(_PreferenceReadingView(value: pv) { val in
              siblingBSaw = val
              return Color.clear
            })
          },
          alignment: .center
        )
      )
    },
    modifier: _OverlayModifier(
      overlay: _DelayedPreferenceView<_SiblingPrefKey, AnyView> { pv in
        AnyView(_PreferenceReadingView(value: pv) { val in
          parentSaw = val
          return Color.clear
        })
      },
      alignment: .center
    )
  )
  let prefScopeHC = UIHostingController(rootView: prefScopeView)
  prefScopeHC.view.frame = CGRect(x: 0, y: 0, width: 300, height: 60)
  prefScopeHC.viewWillLayoutSubviews()
  check(siblingBSaw == "B", "Sibling B overlayPreferenceValue sees only B, not A (got '\(siblingBSaw)')")
  check(parentSaw == "A+B", "Parent overlayPreferenceValue merges both A and B (got '\(parentSaw)')")

  // 8. Zero-sized Image skips drawing instead of forcing 8x8 icon
  let zeroImgHC = UIHostingController(rootView: Image(systemName: "plus").frame(width: 0, height: 0))
  zeroImgHC.view.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
  zeroImgHC.viewWillLayoutSubviews()
  let zeroImgViews = zeroImgHC.view.subviews.filter { String(describing: type(of: $0)).contains("UIImageView") }
  check(zeroImgViews.isEmpty, "0x0 Image frame skips creating UIImageView (count=\(zeroImgViews.count))")

  // 9. Clean-room Symbols.swift static ReplaceSymbolEffect + ContentTransition.symbolEffect
  let ct1: ContentTransition = .symbolEffect(.replace, options: .default)
  let ct2: ContentTransition = .symbolEffect(ReplaceSymbolEffect.downUp.byLayer, options: .nonRepeating.speed(1.5))
  let ct3: ContentTransition = .symbolEffect(ReplaceSymbolEffect.upUp.wholeSymbol)
  let ct4: ContentTransition = .symbolEffect(ReplaceSymbolEffect.offUp)
  check(ct1 == ct2 && ct2 == ct3 && ct3 == ct4 && ct1 != .identity,
        "ContentTransition.symbolEffect and static ReplaceSymbolEffect properties work on host")
}

@main
struct SwiftUIRealTestMain {
  static func main() {
    testFrozenABILayouts()
    testStateAndStorage()
    testColorTextShapes()
    testLayoutEngine()
    testAppKitHostingAndLifecycle()
    testUIKitCatalystHosting()
    testConcurrentStateSafety()
    testSwiftUIABIReflectionAndLifecycleEdges()
    testTahoeChromeAndLayoutPolish()
    print("t_swiftui_real: \(gPassed) passed, \(gFailed) failed")
    if gFailed > 0 {
      exit(1)
    }
  }
}
