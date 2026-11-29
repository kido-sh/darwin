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
import KidoSwiftUI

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
    print("t_swiftui_real: \(gPassed) passed, \(gFailed) failed")
    if gFailed > 0 {
      exit(1)
    }
  }
}
