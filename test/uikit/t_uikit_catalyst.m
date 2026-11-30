/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan unit test suite for clean-room Mac Catalyst UIKit.framework
 * (compiled and executed in BOTH MRC and ARC modes with -Wall -Wextra -Werror).
 */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#import "../../darwin/src/Frameworks/UIKit/KidoUIKitInternal.h"

/* Stub Metal entry point referenced by CAMetalLayer inside KidoQuartzCore.m. */
id MTLCreateSystemDefaultDevice(void) { return nil; }

static int gPassed = 0;
static int gFailed = 0;

#define CHECK(cond, msg) do { \
    if (cond) { \
        gPassed++; \
    } else { \
        gFailed++; \
        fprintf(stderr, "FAIL [%s:%d]: %s\n", __FILE__, __LINE__, (msg)); \
    } \
} while (0)

/* --- Test Helpers --- */

@interface TestSurfaceView : UIView
@end

@implementation TestSurfaceView
+ (Class)layerClass
{
    return [CAIOSurfaceLayer class];
}
@end

#include <objc/runtime.h>

@interface TestAliasSurfaceView : UIView
@end

static Class kidoTestDynamicIOSurfaceLayerClass(void)
{
    Class cls = objc_getClass("IOSurfaceLayer");
    if (!cls) {
        cls = objc_allocateClassPair([CAIOSurfaceLayer class], "IOSurfaceLayer", 0);
        if (cls) objc_registerClassPair(cls);
    }
    return cls;
}

@implementation TestAliasSurfaceView
+ (Class)layerClass
{
    return kidoTestDynamicIOSurfaceLayerClass();
}
@end

@interface TestKeyView : UIView {
    NSArray *_customCommands;
    int _cmdHits;
    int _pressHits;
    int _layoutCount;
}
@property (nonatomic, readonly) int cmdHits;
@property (nonatomic, readonly) int pressHits;
@property (nonatomic, readonly) int layoutCount;
@end

@implementation TestKeyView
@synthesize cmdHits = _cmdHits;
@synthesize pressHits = _pressHits;
@synthesize layoutCount = _layoutCount;

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        UIKeyCommand *kc = [UIKeyCommand keyCommandWithInput:@"k"
                                               modifierFlags:UIKeyModifierCommand
                                                      action:@selector(onTestKeyCmd:)];
        _customCommands = KUI_RETAIN([NSArray arrayWithObject:kc]);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_customCommands);
    KUI_SUPER_DEALLOC();
}

- (BOOL)canBecomeFirstResponder { return YES; }
- (NSArray *)keyCommands { return _customCommands; }
- (void)onTestKeyCmd:(id)sender { (void)sender; _cmdHits++; }
- (void)pressesBegan:(NSSet *)presses withEvent:(UIEvent *)event
{
    (void)presses; (void)event;
    _pressHits++;
}
- (void)layoutSubviews
{
    [super layoutSubviews];
    _layoutCount++;
}
- (void)buildMenuWithBuilder:(id<UIMenuBuilder>)builder
{
    UIAction *act = [UIAction actionWithTitle:@"Custom Action" image:nil identifier:@"kido.test.act" handler:^(UIAction *a) {
        (void)a;
        self->_cmdHits += 10;
    }];
    UIMenu *sub = [UIMenu menuWithTitle:@"Custom" image:nil identifier:@"kido.test.menu" options:0 children:@[ act ]];
    [builder insertChildMenu:sub atEndOfMenuForIdentifier:UIMenuFile];
}
@end

@interface TestVC : UIViewController {
    int _didLoadCount;
    int _willAppearCount;
    int _didAppearCount;
    int _willDisappearCount;
    int _didDisappearCount;
    int _didLayoutCount;
}
@property (nonatomic, readonly) int didLoadCount;
@property (nonatomic, readonly) int willAppearCount;
@property (nonatomic, readonly) int didAppearCount;
@property (nonatomic, readonly) int willDisappearCount;
@property (nonatomic, readonly) int didDisappearCount;
@property (nonatomic, readonly) int didLayoutCount;
@end

@implementation TestVC
@synthesize didLoadCount = _didLoadCount;
@synthesize willAppearCount = _willAppearCount;
@synthesize didAppearCount = _didAppearCount;
@synthesize willDisappearCount = _willDisappearCount;
@synthesize didDisappearCount = _didDisappearCount;
@synthesize didLayoutCount = _didLayoutCount;

- (void)viewDidLoad { [super viewDidLoad]; _didLoadCount++; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; _willAppearCount++; }
- (void)viewDidAppear:(BOOL)animated { [super viewDidAppear:animated]; _didAppearCount++; }
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; _willDisappearCount++; }
- (void)viewDidDisappear:(BOOL)animated { [super viewDidDisappear:animated]; _didDisappearCount++; }
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; _didLayoutCount++; }
@end

@interface TestGestureTarget : NSObject {
    int _tapCount;
    int _panCount;
    int _hoverCount;
    int _btnCount;
}
@property (nonatomic, readonly) int tapCount;
@property (nonatomic, readonly) int panCount;
@property (nonatomic, readonly) int hoverCount;
@property (nonatomic, readonly) int btnCount;
- (void)onTap:(UITapGestureRecognizer *)gr;
- (void)onPan:(UIPanGestureRecognizer *)gr;
- (void)onHover:(UIHoverGestureRecognizer *)gr;
- (void)onButton:(UIButton *)btn;
@end

@implementation TestGestureTarget
@synthesize tapCount = _tapCount;
@synthesize panCount = _panCount;
@synthesize hoverCount = _hoverCount;
@synthesize btnCount = _btnCount;
- (void)onTap:(UITapGestureRecognizer *)gr { (void)gr; _tapCount++; }
- (void)onPan:(UIPanGestureRecognizer *)gr { (void)gr; _panCount++; }
- (void)onHover:(UIHoverGestureRecognizer *)gr { (void)gr; _hoverCount++; }
- (void)onButton:(UIButton *)btn { (void)btn; _btnCount++; }
@end

/* --- Test Cases --- */

static void testLayerClassAndHierarchy(void)
{
    @autoreleasepool {
        UIWindow *win = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 800, 600)]);
        TestSurfaceView *sv = KUI_AUTORELEASE([[TestSurfaceView alloc] initWithFrame:CGRectMake(10, 20, 400, 300)]);
        TestAliasSurfaceView *av = KUI_AUTORELEASE([[TestAliasSurfaceView alloc] initWithFrame:CGRectMake(5, 5, 100, 100)]);

        CHECK([sv.layer isKindOfClass:[CAIOSurfaceLayer class]],
              "UIView +layerClass returning CAIOSurfaceLayer instantiates CAIOSurfaceLayer");
        CHECK([av.layer isKindOfClass:kidoTestDynamicIOSurfaceLayerClass()] &&
              [av.layer isKindOfClass:[CAIOSurfaceLayer class]],
              "UIView +layerClass returning dynamic IOSurfaceLayer subclass of CAIOSurfaceLayer succeeds");
        CHECK(sv.layer.delegate == sv, "UIView sets itself as layer.delegate");

        sv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        sv.tag = 42;
        [win addSubview:sv];
        [sv addSubview:av];

        CHECK(sv.window == win && av.window == win, "Subview window propagation");
        CHECK([av isDescendantOfView:win], "isDescendantOfView walks ancestor chain");
        CHECK([win viewWithTag:42] == sv, "viewWithTag locates descendant");
        CHECK([win kidoFindIOSurfaceLayer] == (CAIOSurfaceLayer *)av.layer,
              "kidoFindIOSurfaceLayer locates frontmost CAIOSurfaceLayer");

        CGPoint inWin = [av convertPoint:CGPointMake(3, 4) toView:win];
        CHECK(fabs(inWin.x - 18.0) < 0.01 && fabs(inWin.y - 29.0) < 0.01, "convertPoint:toView: accuracy");
        CGPoint back = [av convertPoint:inWin fromView:win];
        CHECK(fabs(back.x - 3.0) < 0.01 && fabs(back.y - 4.0) < 0.01, "convertPoint:fromView: roundtrip");

        CHECK([win hitTest:CGPointMake(25, 35) withEvent:nil] == av, "hitTest finds frontmost subview");
        av.hidden = YES;
        CHECK([win hitTest:CGPointMake(25, 35) withEvent:nil] == sv, "hitTest skips hidden subview");
        av.hidden = NO;
        av.userInteractionEnabled = NO;
        CHECK([win hitTest:CGPointMake(25, 35) withEvent:nil] == sv, "hitTest skips non-interactive view");

        win.frame = CGRectMake(0, 0, 1000, 700);
        CHECK(fabs(sv.frame.size.width - 600.0) < 0.01 && fabs(sv.frame.size.height - 400.0) < 0.01,
              "autoresizingMask resizes flexible subviews");

        [av removeFromSuperview];
        CHECK(av.superview == nil && av.window == nil, "removeFromSuperview clears parent and window");
    }
}

static void testViewControllerLifecycle(void)
{
    @autoreleasepool {
        UIWindow *win = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 640, 480)]);
        TestVC *root = KUI_AUTORELEASE([[TestVC alloc] init]);
        root.preferredContentSize = CGSizeMake(640, 480);
        CHECK(!root.isViewLoaded, "UIViewController view loads lazily");

        win.rootViewController = root;
        CHECK(root.isViewLoaded && root.didLoadCount == 1, "rootViewController loads view once");
        CHECK(root.willAppearCount == 1 && root.didAppearCount == 1, "rootViewController receives appear callbacks");
        CHECK(root.view.nextResponder == root, "UIView.nextResponder points to owning UIViewController");

        TestVC *child = KUI_AUTORELEASE([[TestVC alloc] init]);
        [root addChildViewController:child];
        CHECK(child.parentViewController == root && root.childViewControllers.count == 1u, "Child VC containment");
        [child removeFromParentViewController];
        CHECK(child.parentViewController == nil && root.childViewControllers.count == 0u, "Child VC removal");

        TestVC *modal = KUI_AUTORELEASE([[TestVC alloc] init]);
        __block BOOL presDone = NO;
        [root presentViewController:modal animated:NO completion:^{ presDone = YES; }];
        CHECK(presDone && root.presentedViewController == modal && modal.presentingViewController == root,
              "Modal presentation links presenting/presented VCs");
        CHECK(modal.willAppearCount == 1 && modal.didAppearCount == 1, "Modal VC receives appear callbacks");

        __block BOOL dismDone = NO;
        [root dismissViewControllerAnimated:NO completion:^{ dismDone = YES; }];
        CHECK(dismDone && root.presentedViewController == nil && modal.willDisappearCount == 1 && modal.didDisappearCount == 1,
              "Modal dismissal clears links and fires disappear callbacks");

        /* Surviving view after VC dealloc must not hold dangling nextResponder. */
        UIView *surviving = nil;
        @autoreleasepool {
            TestVC *ephemeral = [[TestVC alloc] init];
            surviving = KUI_RETAIN(ephemeral.view);
            CHECK(surviving.nextResponder == ephemeral, "Ephemeral VC linked while alive");
            KUI_RELEASE(ephemeral);
        }
        CHECK(surviving.nextResponder == nil, "VC dealloc clears view nextResponder (no UAF)");
        KUI_RELEASE(surviving);
    }
}

static void testResponderKeyCommandsTextAndGestures(void)
{
    @autoreleasepool {
        UIWindow *win = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 500, 400)]);
        TestKeyView *kv = KUI_AUTORELEASE([[TestKeyView alloc] initWithFrame:CGRectMake(0, 0, 200, 200)]);
        UITextField *tf = KUI_AUTORELEASE([[UITextField alloc] initWithFrame:CGRectMake(210, 0, 200, 40)]);
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.frame = CGRectMake(210, 60, 120, 40);
        [btn setTitle:@"Go" forState:UIControlStateNormal];

        TestGestureTarget *gt = KUI_AUTORELEASE([[TestGestureTarget alloc] init]);
        UITapGestureRecognizer *tap = KUI_AUTORELEASE([[UITapGestureRecognizer alloc] initWithTarget:gt action:@selector(onTap:)]);
        UIPanGestureRecognizer *pan = KUI_AUTORELEASE([[UIPanGestureRecognizer alloc] initWithTarget:gt action:@selector(onPan:)]);
        UIHoverGestureRecognizer *hov = KUI_AUTORELEASE([[UIHoverGestureRecognizer alloc] initWithTarget:gt action:@selector(onHover:)]);
        [kv addGestureRecognizer:tap];
        [kv addGestureRecognizer:pan];
        [kv addGestureRecognizer:hov];
        [btn addTarget:gt action:@selector(onButton:) forControlEvents:UIControlEventTouchUpInside];

        [win addSubview:kv];
        [win addSubview:tf];
        [win addSubview:btn];
        [win makeKeyWindow];

        CHECK([kv becomeFirstResponder] && kv.isFirstResponder && win.kidoFirstResponder == kv,
              "UIResponder becomeFirstResponder updates window firstResponder");

        /* Simulate Cmd+K via Yozora input event (keycode 40 = 'k', KMTL_INPUT_MOD_META) */
        yz_input_ev_t ev;
        memset(&ev, 0, sizeof(ev));
        ev.type = KMTL_IN_EV_KEY_DOWN;
        ev.code = 40;
        ev.flags = KMTL_INPUT_MOD_META;
        [win kidoHandleYozoraInputEvent:ev];
        CHECK(kv.cmdHits == 1, "UIKeyCommand dispatches Cmd+K on responder chain");

        /* Plain key goes to pressesBegan */
        ev.flags = 0u;
        [win kidoHandleYozoraInputEvent:ev];
        CHECK(kv.pressHits == 1, "Non-command key routes to pressesBegan");

        /* UITextField typing + backspace + IME commit */
        CHECK([tf becomeFirstResponder] && !kv.isFirstResponder && tf.isFirstResponder,
              "Switching firstResponder resigns previous responder");
        ev.code = 0; /* 'a' */
        [win kidoHandleYozoraInputEvent:ev];
        ev.code = 11; /* 'b' */
        [win kidoHandleYozoraInputEvent:ev];
        [win kidoHandleYozoraIMECommit:@"!"];
        CHECK([tf.text isEqualToString:@"ab!"], "UITextField receives key and IME text");
        ev.code = 51; /* delete */
        [win kidoHandleYozoraInputEvent:ev];
        CHECK([tf.text isEqualToString:@"ab"], "UITextField deleteBackward removes last character");

        UITextInputStringTokenizer *tok = KUI_AUTORELEASE([[UITextInputStringTokenizer alloc] initWithTextInput:tf]);
        UITextPosition *p1 = [tok positionFromPosition:tf.beginningOfDocument
                                            toBoundary:UITextGranularityCharacter
                                           inDirection:UITextStorageDirectionForward];
        CHECK(p1 && p1.kidoOffset == 1, "UITextInputStringTokenizer advances text position");

        /* Gestures: hover, pan drag, tap, and button click */
        yz_input_ev_t mev;
        memset(&mev, 0, sizeof(mev));
        mev.type = KMTL_IN_EV_PTR_MOVE;
        mev.x_q16 = 50 << 16;
        mev.y_q16 = 50 << 16;
        [win kidoHandleYozoraInputEvent:mev];
        CHECK(gt.hoverCount == 1, "UIHoverGestureRecognizer fires on pointer move");

        mev.type = KMTL_IN_EV_BTN_DOWN;
        [win kidoHandleYozoraInputEvent:mev];
        mev.type = KMTL_IN_EV_PTR_MOVE;
        mev.x_q16 = 80 << 16;
        mev.y_q16 = 70 << 16;
        [win kidoHandleYozoraInputEvent:mev];
        CGPoint tr = [pan translationInView:kv];
        CHECK(fabs(tr.x - 30.0) < 0.01 && fabs(tr.y - 20.0) < 0.01, "UIPanGestureRecognizer tracks translation");
        mev.type = KMTL_IN_EV_BTN_UP;
        [win kidoHandleYozoraInputEvent:mev];
        CHECK(gt.tapCount == 1 && gt.panCount >= 2, "Tap and Pan gesture recognizers fire targets");

        /* Button click */
        mev.x_q16 = 250 << 16;
        mev.y_q16 = 80 << 16;
        mev.type = KMTL_IN_EV_BTN_DOWN;
        [win kidoHandleYozoraInputEvent:mev];
        mev.type = KMTL_IN_EV_BTN_UP;
        [win kidoHandleYozoraInputEvent:mev];
        CHECK(gt.btnCount == 1, "UIButton dispatches TouchUpInside action");
    }
}

static void testMenusPasteboardDrawingAndTraits(void)
{
    @autoreleasepool {
        /* Menus & UIMenuSystem */
        TestKeyView *kv = KUI_AUTORELEASE([[TestKeyView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)]);
        UIMenuSystem *ms = [UIMenuSystem mainSystem];
        [ms kidoRebuildForResponder:kv];
        NSMutableData *itemsBuf = [NSMutableData data];
        NSMutableArray *titles = [NSMutableArray array];
        NSMutableDictionary *idMap = [NSMutableDictionary dictionary];
        uint32_t nextID = 1u;
        [ms.kidoRootMenu kidoFlattenIntoYozoraItems:itemsBuf titles:titles idToElem:idMap parentID:0u nextID:&nextID];
        CHECK(titles.count > 0u && [titles containsObject:@"Custom Action"],
              "UIMenuSystem buildMenuWithBuilder flattens custom UIAction into Yozora menu items");

        __block int defActionFired = 0;
        UIDeferredMenuElement *defEl = [UIDeferredMenuElement elementWithProvider:^(void (^comp)(NSArray *)) {
            UIAction *a = [UIAction actionWithTitle:@"Lazy" image:nil identifier:@"lazy" handler:^(UIAction *act) {
                (void)act;
                defActionFired++;
            }];
            comp(@[ a ]);
        }];
        NSArray *resolved = [defEl kidoResolveElements];
        CHECK(resolved.count == 1u, "UIDeferredMenuElement resolves dynamic elements");
        [(UIAction *)resolved[0] performWithSender:nil target:nil];
        CHECK(defActionFired == 1, "UIAction performWithSender invokes handler");

        /* Edit/Context menus & bar button group */
        UIEditMenuConfiguration *emc = [UIEditMenuConfiguration configurationWithIdentifier:@"edit1" sourcePoint:CGPointMake(12, 34)];
        UIEditMenuInteraction *emi = KUI_AUTORELEASE([[UIEditMenuInteraction alloc] initWithDelegate:nil]);
        [kv addInteraction:emi];
        [emi presentEditMenuWithConfiguration:emc];
        CGPoint loc = [emi locationInView:kv];
        CHECK(fabs(loc.x - 12.0) < 0.01 && fabs(loc.y - 34.0) < 0.01, "UIEditMenuInteraction tracks presented point");
        [emi dismissMenu];

        UIContextMenuInteraction *cmi = KUI_AUTORELEASE([[UIContextMenuInteraction alloc] initWithDelegate:nil]);
        [kv addInteraction:cmi];
        UIPointerInteraction *pi = KUI_AUTORELEASE([[UIPointerInteraction alloc] initWithDelegate:nil]);
        [kv addInteraction:pi];
        CHECK(kv.interactions.count == 3u && pi.view == kv, "UIView interactions lifecycle");
        UIPointerShape *ps = [UIPointerShape beamWithPreferredLength:18.0 axis:UIAxisVertical];
        UIPointerStyle *pst = [UIPointerStyle styleWithShape:ps constrainedAxes:UIAxisVertical];
        CHECK(fabs(pst.kidoShape.kidoBeamLength - 18.0) < 0.01 && pst.kidoConstrainedAxes == UIAxisVertical,
              "UIPointerStyle preserves beam shape and constrained axes");

        UIBarButtonItemGroup *grp = KUI_AUTORELEASE([[UIBarButtonItemGroup alloc] initWithBarButtonItems:@[ @"A" ] representativeItem:@"R"]);
        CHECK(grp.barButtonItems.count == 1u, "UIBarButtonItemGroup stores items");

        /* UIPasteboard */
        UIPasteboard *pb = [UIPasteboard generalPasteboard];
        NSInteger c0 = pb.changeCount;
        pb.string = @"hello catalyst";
        CHECK([pb.string isEqualToString:@"hello catalyst"] && pb.hasStrings && pb.changeCount == c0 + 1,
              "UIPasteboard string read/write and changeCount");
        pb.URL = [NSURL URLWithString:@"https://example.org/test"];
        CHECK([pb.URL.absoluteString isEqualToString:@"https://example.org/test"] && pb.hasURLs,
              "UIPasteboard URL read/write");
        NSData *raw = [@"payload" dataUsingEncoding:NSUTF8StringEncoding];
        [pb setData:raw forPasteboardType:@"com.kido.custom"];
        CHECK([[pb dataForPasteboardType:@"com.kido.custom"] isEqualToData:raw],
              "UIPasteboard custom UTI data roundtrip");

        /* UITraitCollection + dynamic UIColor */
        UIColor *dyn = [UIColor systemBackgroundColor];
        UITraitCollection *light = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight];
        UITraitCollection *dark = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark];
        CHECK([light hasDifferentColorAppearanceComparedToTraitCollection:dark],
              "UITraitCollection detects light vs dark appearance delta");
        __block CGFloat lightR = 0.0, darkR = 0.0;
        [light performAsCurrentTraitCollection:^{
            [dyn getRed:&lightR green:NULL blue:NULL alpha:NULL];
        }];
        [dark performAsCurrentTraitCollection:^{
            [dyn getRed:&darkR green:NULL blue:NULL alpha:NULL];
        }];
        CHECK(lightR > 0.9 && darkR < 0.2, "Dynamic UIColor resolves differently in light vs dark trait collection");

        /* UIBezierPath */
        UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, 4, 40, 20) cornerRadius:5.0];
        CHECK(!bp.isEmpty && bp.bounds.size.width > 39.0 && bp.bounds.size.height > 19.0,
              "UIBezierPath roundedRect bounds");

        /* UIGraphicsImageRenderer + UIImagePNGRepresentation + UIRectFill */
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
        fmt.scale = 1.0;
        UIGraphicsImageRenderer *ren = KUI_AUTORELEASE([[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(16, 12) format:fmt]);
        UIImage *img = [ren imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            (void)ctx;
            [[UIColor redColor] setFill];
            UIRectFill(CGRectMake(0, 0, 16, 12));
        }];
        CHECK(img != nil && fabs(img.size.width - 16.0) < 0.01 && fabs(img.size.height - 12.0) < 0.01,
              "UIGraphicsImageRenderer creates UIImage with expected size");
        NSData *png = UIImagePNGRepresentation(img);
        const uint8_t *pbBytes = (const uint8_t *)png.bytes;
        CHECK(png != nil && png.length > 48u &&
              pbBytes[0] == 0x89u && pbBytes[1] == 'P' && pbBytes[2] == 'N' && pbBytes[3] == 'G' &&
              pbBytes[12] == 'I' && pbBytes[13] == 'H' && pbBytes[14] == 'D' && pbBytes[15] == 'R',
              "UIImagePNGRepresentation outputs valid PNG header and IHDR");
        uint32_t pngW = ((uint32_t)pbBytes[16] << 24) | ((uint32_t)pbBytes[17] << 16) | ((uint32_t)pbBytes[18] << 8) | pbBytes[19];
        uint32_t pngH = ((uint32_t)pbBytes[20] << 24) | ((uint32_t)pbBytes[21] << 16) | ((uint32_t)pbBytes[22] << 8) | pbBytes[23];
        CHECK(pngW == 16u && pngH == 12u, "PNG IHDR encodes exact 16x12 pixel dimensions");

        /* Geometry string formatters & button mask */
        CHECK([NSStringFromCGPoint(CGPointMake(3.5, 7)) isEqualToString:@"{3.5, 7}"], "NSStringFromCGPoint");
        CHECK([NSStringFromCGRect(CGRectMake(1, 2, 3, 4)) isEqualToString:@"{{1, 2}, {3, 4}}"], "NSStringFromCGRect");
        CHECK(UIEventButtonMaskForButtonNumber(1) == UIEventButtonMaskPrimary, "ButtonMask(1) == Primary");
        CHECK(UIEventButtonMaskForButtonNumber(2) == UIEventButtonMaskSecondary, "ButtonMask(2) == Secondary");
        CHECK(UIEventButtonMaskForButtonNumber(0) == 0 && UIEventButtonMaskForButtonNumber(99) == 0,
              "ButtonMask rejects out-of-range button numbers safely");

        /* Remaining UIKit classes smoke check */
        UIFontMetrics *fm = [UIFontMetrics metricsForTextStyle:UIFontTextStyleBody];
        CHECK([fm scaledValueForValue:16.0] > 0.0, "UIFontMetrics scales body size");
        UIVisualEffectView *vev = KUI_AUTORELEASE([[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]]);
        CHECK(vev.contentView != nil, "UIVisualEffectView creates contentView");
        UIActivityIndicatorView *aiv = KUI_AUTORELEASE([[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium]);
        [aiv startAnimating];
        CHECK(aiv.isAnimating && !aiv.isHidden, "UIActivityIndicatorView animates");
        [aiv stopAnimating];
        CHECK(!aiv.isAnimating && aiv.isHidden, "UIActivityIndicatorView hides when stopped");
        CHECK([UIFocusSystem focusSystemForEnvironment:kv] != nil, "UIFocusSystem returns active focus system");
        CHECK([UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomMac, "UIDevice reports Mac Catalyst idiom");
    }
}

/* --- Surface, Responder, Modifier, and Text Input Edge-Case Tests --- */

@interface MockYozoraClient : NSObject {
    int _attachCount;
    int _commitCount;
    uint32_t _lastBPR;
    uint32_t _lastFmt;
}
@property (nonatomic, readonly) int attachCount;
@property (nonatomic, readonly) int commitCount;
@property (nonatomic, readonly) uint32_t lastBPR;
@property (nonatomic, readonly) uint32_t lastFmt;
@end

@implementation MockYozoraClient
@synthesize attachCount = _attachCount;
@synthesize commitCount = _commitCount;
@synthesize lastBPR = _lastBPR;
@synthesize lastFmt = _lastFmt;

- (BOOL)attachSurface:(uint32_t)surfID
                token:(const uint8_t *)tok
                width:(uint32_t)w
               height:(uint32_t)h
          pixelFormat:(uint32_t)fmt
          bytesPerRow:(uint32_t)bpr
             scale120:(uint32_t)sc
         acquireEvent:(uint64_t)ae
         acquireValue:(uint64_t)av
         releaseEvent:(uint64_t)re
         releaseValue:(uint64_t)rv
{
    (void)surfID; (void)tok; (void)w; (void)h; (void)sc;
    (void)ae; (void)av; (void)re; (void)rv;
    _attachCount++;
    _lastFmt = fmt;
    _lastBPR = bpr;
    return YES;
}

- (BOOL)commitSurface:(uint32_t)surfID
{
    (void)surfID;
    _commitCount++;
    return YES;
}
@end

@interface MockTokenSurfaceLayer : CAIOSurfaceLayer {
    uint64_t _mockGen;
}
@property (nonatomic) uint64_t mockGen;
@end

@implementation MockTokenSurfaceLayer
@synthesize mockGen = _mockGen;

- (void)kidoCopyIOSurfaceState:(KidoCAIOSurfaceState *)outState
{
    if (!outState) return;
    memset(outState, 0, sizeof(*outState));
    outState->surface = (void *)CFRetain((CFTypeRef)@"mock-iosurf");
    outState->width = 64u;
    outState->height = 64u;
    outState->pixelFormat = 0x42475241u;
    outState->bytesPerRow = 256u;
    outState->hasToken = 1u;
    outState->token[0] = 0xABu;
    outState->surfaceGen = _mockGen;
}
@end

@interface MockTokenSurfaceView : UIView
@end

@implementation MockTokenSurfaceView
+ (Class)layerClass { return [MockTokenSurfaceLayer class]; }
@end

@interface ModVerifyView : UIView {
    UIKeyModifierFlags _lastMods;
    NSString *_lastChars;
    int _cmdTHits;
    int _twoArgHits;
    BOOL _twoArgGotSender;
}
@property (nonatomic, readonly) UIKeyModifierFlags lastMods;
@property (nonatomic, readonly, retain) NSString *lastChars;
@property (nonatomic, readonly) int cmdTHits;
@property (nonatomic, readonly) int twoArgHits;
@property (nonatomic, readonly) BOOL twoArgGotSender;
@end

@implementation ModVerifyView
@synthesize lastMods = _lastMods;
@synthesize lastChars = _lastChars;
@synthesize cmdTHits = _cmdTHits;
@synthesize twoArgHits = _twoArgHits;
@synthesize twoArgGotSender = _twoArgGotSender;

- (void)dealloc
{
    KUI_RELEASE(_lastChars);
    KUI_SUPER_DEALLOC();
}

- (BOOL)canBecomeFirstResponder { return YES; }

- (NSArray *)keyCommands
{
    return @[ [UIKeyCommand keyCommandWithInput:@"t"
                                  modifierFlags:UIKeyModifierCommand
                                         action:@selector(onCmdT:)] ];
}

- (void)onCmdT:(id)sender { (void)sender; _cmdTHits++; }

- (void)onTwoArgBtn:(id)sender withEvent:(UIEvent *)ev
{
    (void)ev;
    _twoArgHits++;
    if (sender != nil) _twoArgGotSender = YES;
}

- (void)pressesBegan:(NSSet *)presses withEvent:(UIEvent *)event
{
    UIPress *p = [presses anyObject];
    _lastMods = event ? event.modifierFlags : 0;
    NSString *next = p && p.key ? KUI_COPY(p.key.characters) : nil;
    NSString *old = _lastChars;
    _lastChars = next;
    KUI_RELEASE(old);
}
@end

static void *traitThreadWorker(void *arg)
{
    (void)arg;
    @autoreleasepool {
        UITraitCollection *tc = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight];
        [UITraitCollection setCurrentTraitCollection:tc];
        UITraitCollection *cur = [UITraitCollection currentTraitCollection];
        if (cur.userInterfaceStyle != UIUserInterfaceStyleLight)
            return (void *)(uintptr_t)0;
        /* Leave set on exit so pthread_key destructor cleans it up without leak or UAF! */
    }
    return (void *)(uintptr_t)1;
}

static void testSurfaceResponderModifierAndTextEdges(void)
{
    @autoreleasepool {
        /* CAIOSurfaceLayer with unchanged surfaceGen NEVER falls through to Path 2! */
        UIWindow *gpuWin = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 128, 128)]);
        MockTokenSurfaceView *tsv = KUI_AUTORELEASE([[MockTokenSurfaceView alloc] initWithFrame:CGRectMake(0, 0, 128, 128)]);
        ((MockTokenSurfaceLayer *)tsv.layer).mockGen = 1ULL;
        [gpuWin addSubview:tsv];
        MockYozoraClient *cli = KUI_AUTORELEASE([[MockYozoraClient alloc] init]);
        [gpuWin kidoCompositeWithClient:cli surfaceID:1u];
        [gpuWin kidoCompositeWithClient:cli surfaceID:1u];
        [gpuWin kidoCompositeWithClient:cli surfaceID:1u];
        CHECK(cli.attachCount == 1 && cli.commitCount == 1 && gpuWin.kidoSoftwareRenderCount == 0u,
              "CAIOSurfaceLayer unchanged surfaceGen does not fall through to Path 2 software render");
        ((MockTokenSurfaceLayer *)tsv.layer).mockGen = 2ULL;
        [gpuWin kidoCompositeWithClient:cli surfaceID:1u];
        CHECK(cli.attachCount == 2 && gpuWin.kidoSoftwareRenderCount == 0u,
              "CAIOSurfaceLayer new surfaceGen attaches GPU token cleanly");

        /* Path 2 software window skips idle frames until marked dirty. */
        UIWindow *swWin = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 64, 64)]);
        UIView *swChild = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(4, 4, 20, 20)]);
        swChild.backgroundColor = [UIColor blueColor];
        [swWin addSubview:swChild];
        MockYozoraClient *swCli = KUI_AUTORELEASE([[MockYozoraClient alloc] init]);
        [swWin kidoCompositeWithClient:swCli surfaceID:2u];
        [swWin kidoCompositeWithClient:swCli surfaceID:2u];
        CHECK(swWin.kidoSoftwareRenderCount == 1u,
              "Path 2 software compositing skips clean idle frames");
        [swChild setNeedsDisplay];
        [swWin kidoCompositeWithClient:swCli surfaceID:2u];
        CHECK(swWin.kidoSoftwareRenderCount == 2u,
              "Path 2 re-renders after subview setNeedsDisplay");

        /* convertPoint:fromView:nil on detached UIView and UIWindow (no stack overflow!). */
        UIView *detached = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(15, 25, 100, 100)]);
        CGPoint pDet = [detached convertPoint:CGPointMake(35, 55) fromView:nil];
        CHECK(fabs(pDet.x - 20.0) < 0.01 && fabs(pDet.y - 30.0) < 0.01,
              "convertPoint:fromView:nil works on detached UIView without stack overflow");
        CGPoint pWin = [swWin convertPoint:CGPointMake(12, 34) fromView:nil];
        CHECK(fabs(pWin.x - 12.0) < 0.01 && fabs(pWin.y - 34.0) < 0.01,
              "convertPoint:fromView:nil works on UIWindow without stack overflow");

        /* Dangling touch target / firstResponder / focusedItem / UIWindowScene / UIAction self-drop. */
        UIWindow *uafWin = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 200, 200)]);
        [uafWin makeKeyWindow];
        @autoreleasepool {
            TestKeyView *ephem = [[TestKeyView alloc] initWithFrame:CGRectMake(0, 0, 200, 200)];
            [uafWin addSubview:ephem];
            yz_input_ev_t downEv;
            memset(&downEv, 0, sizeof(downEv));
            downEv.type = KMTL_IN_EV_BTN_DOWN;
            downEv.x_q16 = 50 << 16;
            downEv.y_q16 = 50 << 16;
            [uafWin kidoHandleYozoraInputEvent:downEv];
            [[UIFocusSystem focusSystemForEnvironment:uafWin] requestFocusUpdateToEnvironment:ephem];
            CHECK(uafWin.kidoFirstResponder == ephem, "ephem became first responder");
            [ephem removeFromSuperview];
            KUI_RELEASE(ephem);
        }
        CHECK(uafWin.kidoFirstResponder == nil, "deallocated first responder cleared from window");
        CHECK([UIFocusSystem focusSystemForEnvironment:uafWin].focusedItem == nil,
              "deallocated focusedItem cleared from UIFocusSystem");
        yz_input_ev_t upEv;
        memset(&upEv, 0, sizeof(upEv));
        upEv.type = KMTL_IN_EV_BTN_UP;
        upEv.x_q16 = 50 << 16;
        upEv.y_q16 = 50 << 16;
        [uafWin kidoHandleYozoraInputEvent:upEv];
        CHECK(YES, "BTN_UP after touch target dealloc completed with zero UAF");

        /* UIWindowScene dealloc clears w.windowScene */
        UIWindow *sceneWin = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 100, 100)]);
        @autoreleasepool {
            UISceneConfiguration *scfg = [UISceneConfiguration configurationWithName:@"t"
                                                                         sessionRole:@"UIWindowSceneSessionRoleApplication"];
            UISceneSession *ss = KUI_AUTORELEASE([[UISceneSession alloc] initWithKidoRole:scfg.role configuration:scfg]);
            UIWindowScene *ws = [[UIWindowScene alloc] initWithSession:ss connectionOptions:nil];
            sceneWin.windowScene = ws;
            CHECK(sceneWin.windowScene == ws, "windowScene attached");
            KUI_RELEASE(ws);
        }
        CHECK(sceneWin.windowScene == nil, "UIWindowScene dealloc cleared windowScene pointer");

        /* UIAction handler clearing last external ref to action */
        __block UIAction *selfDropAct = nil;
        __block BOOL actRan = NO;
        selfDropAct = KUI_RETAIN([UIAction actionWithTitle:@"Drop"
                                                     image:nil
                                                identifier:@"drop"
                                                   handler:^(UIAction *a) {
            (void)a;
            actRan = YES;
            UIAction *tmp = selfDropAct;
            selfDropAct = nil;
            KUI_RELEASE(tmp);
            (void)tmp;
        }]);
        [selfDropAct performWithSender:nil target:nil];
        CHECK(actRan && selfDropAct == nil, "UIAction survives self-release inside handler");

        /* UITraitCollection TLS across pthread exit (destructor cleanup in both MRC & ARC). */
        pthread_t tid;
        void *ret = NULL;
        CHECK(pthread_create(&tid, NULL, traitThreadWorker, NULL) == 0, "pthread_create succeeded");
        pthread_join(tid, &ret);
        CHECK(ret == (void *)(uintptr_t)1, "UITraitCollection TLS works and cleans up on thread exit");

        /* Non-NSCopying identifier in UIEditMenuConfiguration & UIContextMenuConfiguration. */
        NSObject *nonCopy = KUI_AUTORELEASE([[NSObject alloc] init]);
        UIEditMenuConfiguration *ncEdit = [UIEditMenuConfiguration configurationWithIdentifier:nonCopy sourcePoint:CGPointMake(1, 2)];
        UIContextMenuConfiguration *ncCtx = [UIContextMenuConfiguration configurationWithIdentifier:nonCopy previewProvider:nil actionProvider:nil];
        CHECK(ncEdit.identifier == nonCopy && ncCtx.identifier == nonCopy,
              "non-NSCopying identifier safely retained without crash");

        /* UIDeferredMenuElement double/async completion guard. */
        __block void (^stashedComp)(NSArray *) = nil;
        void (^noopAct)(UIAction *) = ^(UIAction *a) { (void)a; };
        UIDeferredMenuElement *dblDef = [UIDeferredMenuElement elementWithProvider:^(void (^comp)(NSArray *)) {
            UIAction *a1 = [UIAction actionWithTitle:@"First" image:nil identifier:@"f1" handler:noopAct];
            UIAction *a2 = [UIAction actionWithTitle:@"Second" image:nil identifier:@"f2" handler:noopAct];
            comp(@[ a1 ]);
            comp(@[ a2 ]);
            stashedComp = KUI_COPY(comp);
        }];
        NSArray *resDef = [dblDef kidoResolveElements];
        if (stashedComp) {
            UIAction *a3 = [UIAction actionWithTitle:@"Late" image:nil identifier:@"f3" handler:noopAct];
            stashedComp(@[ a3 ]);
            KUI_RELEASE(stashedComp);
            stashedComp = nil;
        }
        CHECK(resDef.count == 1u && [((UIMenuElement *)resDef[0]).title isEqualToString:@"First"],
              "UIDeferredMenuElement ignores duplicate and late async completion calls");

        /* Exact KMTL_INPUT_MOD_* -> UIKeyModifier* bitmask mapping (Cmd+T & Shift+A). */
        CHECK(kui_map_modifiers(KMTL_INPUT_MOD_CAPS)  == UIKeyModifierAlphaShift, "CAPS -> AlphaShift");
        CHECK(kui_map_modifiers(KMTL_INPUT_MOD_SHIFT) == UIKeyModifierShift,      "SHIFT -> Shift");
        CHECK(kui_map_modifiers(KMTL_INPUT_MOD_CTRL)  == UIKeyModifierControl,    "CTRL -> Control");
        CHECK(kui_map_modifiers(KMTL_INPUT_MOD_ALT)   == UIKeyModifierAlternate,  "ALT -> Alternate");
        CHECK(kui_map_modifiers(KMTL_INPUT_MOD_META)  == UIKeyModifierCommand,    "META -> Command");

        UIWindow *modWin = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 200, 200)]);
        ModVerifyView *mv = KUI_AUTORELEASE([[ModVerifyView alloc] initWithFrame:CGRectMake(0, 0, 200, 200)]);
        [modWin addSubview:mv];
        [modWin makeKeyWindow];
        [mv becomeFirstResponder];
        yz_input_ev_t kev;
        memset(&kev, 0, sizeof(kev));
        kev.type = KMTL_IN_EV_KEY_DOWN;
        kev.code = 17; /* 't' */
        kev.flags = KMTL_INPUT_MOD_META;
        [modWin kidoHandleYozoraInputEvent:kev];
        CHECK(mv.cmdTHits == 1, "Cmd+T (KMTL_INPUT_MOD_META) dispatches UIKeyCommand");
        kev.code = 0; /* 'a' */
        kev.flags = KMTL_INPUT_MOD_SHIFT;
        [modWin kidoHandleYozoraInputEvent:kev];
        CHECK(mv.lastMods == UIKeyModifierShift && [mv.lastChars isEqualToString:@"A"],
              "Shift+A (KMTL_INPUT_MOD_SHIFT) produces UIKeyModifierShift and 'A'");

        /* UIGraphicsImageRenderer pixel budget cap & exception-safe @try/@finally cleanup. */
        UIGraphicsImageRenderer *hugeRen = KUI_AUTORELEASE([[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(16384, 16384)]);
        CHECK([hugeRen imageWithActions:^(UIGraphicsImageRendererContext *c) { (void)c; }] == nil,
              "UIGraphicsImageRenderer rejects > 64 MiB pixel budget safely");
        UIGraphicsImageRenderer *excRen = KUI_AUTORELEASE([[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 8)]);
        BOOL caught = NO;
        @try {
            (void)[excRen imageWithActions:^(UIGraphicsImageRendererContext *c) {
                (void)c;
                @throw [NSException exceptionWithName:@"KidoTestExc" reason:@"boom" userInfo:nil];
            }];
        } @catch (NSException *ex) {
            (void)ex;
            caught = YES;
        }
        CHECK(caught && UIGraphicsGetCurrentContext() == NULL,
              "UIGraphicsImageRenderer pops context and cleans up on thrown exception");

        /* VC cycle rejection, NaN frame guard, pan setTranslation:, 2-arg UIButton, gesture detach. */
        TestVC *vcA = KUI_AUTORELEASE([[TestVC alloc] init]);
        TestVC *vcB = KUI_AUTORELEASE([[TestVC alloc] init]);
        [vcA addChildViewController:vcB];
        [vcB addChildViewController:vcA];
        CHECK(vcA.parentViewController == nil && vcB.parentViewController == vcA,
              "addChildViewController rejects ancestor cycle");
        [vcA presentViewController:vcB animated:NO completion:nil];
        [vcB presentViewController:vcA animated:NO completion:nil];
        CHECK(vcB.presentedViewController == nil && vcA.presentedViewController == vcB,
              "presentViewController rejects presenting cycle");
        [vcA dismissViewControllerAnimated:NO completion:nil];

        UIView *nanV = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(10, 20, 30, 40)]);
        nanV.frame = CGRectMake(NAN, 0, 50, 50);
        CHECK(fabs(nanV.frame.origin.x - 10.0) < 0.01 && fabs(nanV.frame.size.width - 30.0) < 0.01,
              "UIView setFrame ignores NaN rects");

        UIView *g1 = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)]);
        UIView *g2 = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)]);
        UIPanGestureRecognizer *pan2 = KUI_AUTORELEASE([[UIPanGestureRecognizer alloc] initWithTarget:nil action:NULL]);
        [g1 addGestureRecognizer:pan2];
        [g2 addGestureRecognizer:pan2];
        CHECK(g1.gestureRecognizers.count == 0u && g2.gestureRecognizers.count == 1u && pan2.view == g2,
              "addGestureRecognizer detaches from previous view");

        [pan2 kidoSetLocation:CGPointMake(50, 60)];
        [pan2 setTranslation:KUI_POINT_ZERO inView:g2];
        [pan2 kidoSetLocation:CGPointMake(55, 68)];
        UIEvent *moveEv = KUI_AUTORELEASE([[UIEvent alloc] initWithKidoType:UIEventTypeTouches
                                                                  timestamp:0.0
                                                              modifierFlags:0
                                                                 buttonMask:UIEventButtonMaskPrimary
                                                                    touches:nil]);
        [pan2 touchesMoved:[NSSet set] withEvent:moveEv];
        CGPoint dtr = [pan2 translationInView:g2];
        CHECK(fabs(dtr.x - 5.0) < 0.01 && fabs(dtr.y - 8.0) < 0.01,
              "UIPanGestureRecognizer setTranslation updates start point for subsequent deltas");

        UIButton *btn2 = [UIButton buttonWithType:UIButtonTypeSystem];
        [btn2 addTarget:mv action:@selector(onTwoArgBtn:withEvent:) forControlEvents:UIControlEventTouchUpInside];
        [btn2 sendActionsForControlEvents:UIControlEventTouchUpInside];
        CHECK(mv.twoArgHits == 1 && mv.twoArgGotSender, "UIButton dispatches 2-arg (sender, event) actions safely");

        /* UITextField OOB replaceRange, overflow positionFromPosition, and setMarkedText replacement. */
        UITextField *tf2 = KUI_AUTORELEASE([[UITextField alloc] initWithFrame:CGRectMake(0, 0, 100, 30)]);
        tf2.text = @"hi";
        UITextRange *oob = [UITextRange kidoRangeWithStart:[UITextPosition kidoPositionWithOffset:999]
                                                       end:[UITextPosition kidoPositionWithOffset:1005]];
        [tf2 replaceRange:oob withText:@"!"];
        CHECK([tf2.text isEqualToString:@"hi!"], "UITextField replaceRange clamps OOB start/end safely");
        UITextPosition *ovf = [tf2 positionFromPosition:[UITextPosition kidoPositionWithOffset:2] offset:NSIntegerMax];
        CHECK(ovf == nil, "UITextField positionFromPosition rejects signed integer overflow");
        tf2.text = @"ab";
        [tf2 setMarkedText:@"ni" selectedRange:NSMakeRange(2, 0)];
        [tf2 setMarkedText:@"nihao" selectedRange:NSMakeRange(5, 0)];
        CHECK([tf2.text isEqualToString:@"abnihao"] && tf2.markedTextRange != nil,
              "UITextField setMarkedText replaces existing markedTextRange instead of duplicating");
        [tf2 setMarkedText:@"" selectedRange:NSMakeRange(0, 0)];
        CHECK([tf2.text isEqualToString:@"ab"] && tf2.markedTextRange == nil,
              "UITextField empty setMarkedText removes existing marked range");
    }
}

@protocol KidoTestLayoutConstraint <NSObject>
@property (nonatomic) CGFloat constant;
@property (nonatomic, getter=isActive) BOOL active;
@end

@protocol KidoTestLayoutAnchor
- (id<KidoTestLayoutConstraint>)constraintEqualToAnchor:(id)anchor;
- (id<KidoTestLayoutConstraint>)constraintEqualToAnchor:(id)anchor constant:(CGFloat)c;
- (id<KidoTestLayoutConstraint>)constraintEqualToConstant:(CGFloat)c;
@end

static void testAutoLayoutAndSceneAPIs(void)
{
    @autoreleasepool {
        /* 1. UIColor +colorNamed:, -initWithDynamicProvider:, and new system colors */
        UIColor *namedFallback = [UIColor colorNamed:@"AccentColor"];
        CHECK(namedFallback != nil, "UIColor colorNamed returns non-nil color");
        UIColor *dyn = KUI_AUTORELEASE([[UIColor alloc] initWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            return (tc && tc.userInterfaceStyle == UIUserInterfaceStyleDark)
                ? [UIColor colorWithRed:0.1 green:0.2 blue:0.3 alpha:1.0]
                : [UIColor colorWithRed:0.9 green:0.8 blue:0.7 alpha:1.0];
        }]);
        CGFloat r = 0, g = 0, b = 0, a = 0;
        [[dyn resolvedColorWithTraitCollection:[UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark]]
            getRed:&r green:&g blue:&b alpha:&a];
        CHECK(fabs(r - 0.1) < 0.01 && fabs(b - 0.3) < 0.01, "UIColor initWithDynamicProvider resolves dark mode");
        CHECK([UIColor placeholderTextColor] != nil && [UIColor systemGroupedBackgroundColor] != nil &&
              [UIColor systemFillColor] != nil && [UIColor quaternarySystemFillColor] != nil,
              "UIColor system grouped and fill colors are non-nil");

        /* 2. NSValue CGPoint/CGSize/CGRect bridging */
        CGRect origR = CGRectMake(12.5, 24.5, 320.0, 180.0);
        NSValue *rv = [NSValue valueWithCGRect:origR];
        CGRect gotR = [rv CGRectValue];
        CHECK(fabs(gotR.origin.x - 12.5) < 0.01 && fabs(gotR.size.width - 320.0) < 0.01 &&
              fabs(gotR.size.height - 180.0) < 0.01, "NSValue valueWithCGRect / CGRectValue roundtrip");

        /* 3. UIScreen dynamic bounds/scale sync & coordinate space */
        UIScreen *scr = [UIScreen mainScreen];
        [scr kidoUpdateWithLogicalWidth:1440.0 height:900.0 scale:2.0 maxFPS:120];
        CHECK(fabs(scr.bounds.size.width - 1440.0) < 0.01 && fabs(scr.bounds.size.height - 900.0) < 0.01 &&
              fabs(scr.scale - 2.0) < 0.01 && scr.maximumFramesPerSecond == 120,
              "UIScreen kidoUpdateWithLogicalWidth updates bounds, scale, and maxFPS");
        [scr kidoUpdateWithLogicalWidth:1280.0 height:720.0 scale:2.0 maxFPS:60];

        /* 4. UIView AutoLayout anchor solver (edges, safeAreaLayoutGuide, constant mutation, detach) */
        UIView *parent = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(0, 0, 800, 600)]);
        [parent kidoSetSafeAreaInsets:UIEdgeInsetsMake(20, 10, 30, 15)];
        UIView *child = KUI_AUTORELEASE([[UIView alloc] initWithFrame:KUI_RECT_ZERO]);
        child.translatesAutoresizingMaskIntoConstraints = NO;
        [parent addSubview:child];

        id<KidoTestLayoutConstraint> cLead = [(id<KidoTestLayoutAnchor>)child.leadingAnchor
            constraintEqualToAnchor:parent.safeAreaLayoutGuide.leadingAnchor constant:5.0];
        id<KidoTestLayoutConstraint> cTrail = [(id<KidoTestLayoutAnchor>)child.trailingAnchor
            constraintEqualToAnchor:parent.safeAreaLayoutGuide.trailingAnchor constant:-5.0];
        id<KidoTestLayoutConstraint> cTop = [(id<KidoTestLayoutAnchor>)child.topAnchor
            constraintEqualToAnchor:parent.safeAreaLayoutGuide.topAnchor constant:4.0];
        id<KidoTestLayoutConstraint> cBot = [(id<KidoTestLayoutAnchor>)child.bottomAnchor
            constraintEqualToAnchor:parent.safeAreaLayoutGuide.bottomAnchor constant:-6.0];
        cLead.active = YES;
        cTrail.active = YES;
        cTop.active = YES;
        cBot.active = YES;
        [parent layoutIfNeeded];
        CHECK(fabs(child.frame.origin.x - 15.0) < 0.01 &&
              fabs(child.frame.origin.y - 24.0) < 0.01 &&
              fabs(child.frame.size.width - 765.0) < 0.01 &&
              fabs(child.frame.size.height - 540.0) < 0.01,
              "UIView AutoLayout solves safeAreaLayoutGuide edge constraints accurately");

        /* Dynamic constant update triggers re-layout */
        cLead.constant = 25.0;
        [parent layoutIfNeeded];
        CHECK(fabs(child.frame.origin.x - 35.0) < 0.01 && fabs(child.frame.size.width - 745.0) < 0.01,
              "Mutating constraint constant triggers setNeedsLayout and updates frame");

        /* Center + fixed size constraint */
        UIView *centered = KUI_AUTORELEASE([[UIView alloc] initWithFrame:KUI_RECT_ZERO]);
        centered.translatesAutoresizingMaskIntoConstraints = NO;
        [parent addSubview:centered];
        [(id<KidoTestLayoutAnchor>)centered.centerXAnchor constraintEqualToAnchor:parent.centerXAnchor].active = YES;
        [(id<KidoTestLayoutAnchor>)centered.centerYAnchor constraintEqualToAnchor:parent.centerYAnchor].active = YES;
        [(id<KidoTestLayoutAnchor>)centered.widthAnchor constraintEqualToConstant:200.0].active = YES;
        [(id<KidoTestLayoutAnchor>)centered.heightAnchor constraintEqualToConstant:100.0].active = YES;
        [parent layoutIfNeeded];
        CHECK(fabs(centered.frame.origin.x - 300.0) < 0.01 &&
              fabs(centered.frame.origin.y - 250.0) < 0.01 &&
              fabs(centered.frame.size.width - 200.0) < 0.01 &&
              fabs(centered.frame.size.height - 100.0) < 0.01,
              "UIView AutoLayout solves centerX/centerY + fixed width/height");

        [centered removeFromSuperview];
        [child removeFromSuperview];
        CHECK(parent.constraints.count == 0u, "removeFromSuperview cleans up active layout constraints");

        /* 5. Recursive CAIOSurfaceLayer discovery through CALayer sublayers */
        UIView *hostView = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(0, 0, 640, 480)]);
        CAIOSurfaceLayer *subSurfLayer = KUI_AUTORELEASE([[CAIOSurfaceLayer alloc] init]);
        [hostView.layer addSublayer:subSurfLayer];
        CHECK([hostView kidoFindIOSurfaceLayer] == subSurfLayer,
              "kidoFindIOSurfaceLayer discovers CAIOSurfaceLayer attached via layer.addSublayer");

        /* 6. UIWindowScene titlebar, sizeRestrictions, effectiveGeometry */
        UISceneSessionRole appRole = @"UIWindowSceneSessionRoleApplication";
        UISceneConfiguration *cfg = [UISceneConfiguration configurationWithName:@"Default"
                                                                   sessionRole:appRole];
        UISceneSession *sess = KUI_AUTORELEASE([[UISceneSession alloc] initWithKidoRole:appRole
                                                                         configuration:cfg]);
        UIWindowScene *ws = KUI_AUTORELEASE([[UIWindowScene alloc] initWithSession:sess connectionOptions:nil]);
        CHECK(ws.titlebar != nil && ws.sizeRestrictions != nil,
              "UIWindowScene provides non-nil titlebar and sizeRestrictions");
        ws.sizeRestrictions.minimumSize = CGSizeMake(400, 300);
        CHECK(fabs(ws.sizeRestrictions.minimumSize.width - 400.0) < 0.01,
              "UISceneSizeRestrictions stores minimumSize");
        UIWindowSceneGeometry *geom = ws.effectiveGeometry;
        CHECK(geom != nil && geom.systemFrame.size.width > 0.0 && geom.systemFrame.size.height > 0.0,
              "UIWindowScene effectiveGeometry reports non-zero systemFrame");
    }
}

@interface KidoSelfRemovingSurfaceLayer : CAIOSurfaceLayer
@property (nonatomic) int displayCalls;
@end

@implementation KidoSelfRemovingSurfaceLayer
- (void)display
{
    _displayCalls++;
    [self removeFromSuperlayer];
}
@end

@interface KidoMockYozoraCli : NSObject
@property (nonatomic) int attachCount;
@property (nonatomic) int commitCount;
- (BOOL)attachSurface:(uint32_t)sid token:(const uint8_t *)tok width:(uint32_t)w height:(uint32_t)h
          pixelFormat:(uint32_t)fmt bytesPerRow:(uint32_t)bpr scale120:(uint32_t)sc
         acquireEvent:(uint64_t)ae acquireValue:(uint64_t)av
         releaseEvent:(uint64_t)re releaseValue:(uint64_t)rv;
- (BOOL)commitSurface:(uint32_t)sid;
@end

@implementation KidoMockYozoraCli
- (BOOL)attachSurface:(uint32_t)sid token:(const uint8_t *)tok width:(uint32_t)w height:(uint32_t)h
          pixelFormat:(uint32_t)fmt bytesPerRow:(uint32_t)bpr scale120:(uint32_t)sc
         acquireEvent:(uint64_t)ae acquireValue:(uint64_t)av
         releaseEvent:(uint64_t)re releaseValue:(uint64_t)rv
{
    (void)sid; (void)tok; (void)w; (void)h; (void)fmt; (void)bpr; (void)sc;
    (void)ae; (void)av; (void)re; (void)rv;
    _attachCount++;
    return YES;
}
- (BOOL)commitSurface:(uint32_t)sid { (void)sid; _commitCount++; return YES; }
@end

static void kui_wr_be16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)(v >> 8); p[1] = (uint8_t)v; }
static void kui_wr_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);  p[3] = (uint8_t)v;
}
static void kui_wr_le16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void kui_wr_le32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16); p[3] = (uint8_t)(v >> 24);
}

static void testAssetsCarConstraintsAndTextFieldEdges(void)
{
    @autoreleasepool {
        /* 1. Cyclic BOMStore .car DoS budget + FIFO rejection + 3-component end-of-rendition RLOC. */
        char tmpDir[] = "/tmp/kido-uikit-car.XXXXXX";
        CHECK(mkdtemp(tmpDir) != NULL, "mkdtemp created scratch dir");
        NSString *dirStr = [NSString stringWithUTF8String:tmpDir];

        /* 1a. FIFO must fail immediately via O_NONBLOCK + S_ISREG without blocking. */
        NSString *fifoPath = [dirStr stringByAppendingPathComponent:@"pipe.car"];
        CHECK(mkfifo([fifoPath fileSystemRepresentation], 0600) == 0, "mkfifo created");
        UIColor *fifoCol = KidoUILookupCarColorAtPath(@"AccentColor", fifoPath);
        CHECK(fifoCol == nil, "Assets.car FIFO rejected without blocking");
        unlink([fifoPath fileSystemRepresentation]);

        /* 1b. Cyclic internal BOM tree node (32 self-edges) bounded by nodeBudget. */
        {
            uint8_t buf[1024];
            memset(buf, 0, sizeof(buf));
            memcpy(buf, "BOMStore", 8);
            uint32_t idxOff = 512u;
            uint32_t varsOff = 700u;
            kui_wr_be32(buf + 16u, idxOff);
            kui_wr_be32(buf + 24u, varsOff);

            /* Block 1: KEYFORMAT (offset 64, len 16): attr 17 at pos 0 */
            kui_wr_le32(buf + 64u + 8u, 1u);
            kui_wr_le32(buf + 64u + 12u, 17u);
            /* Block 2: tree header (offset 96, len 20) pointing to root block 3 */
            memcpy(buf + 96u, "tree", 4);
            kui_wr_be32(buf + 96u + 8u, 3u);
            /* Block 3: cyclic internal node (offset 128, len 12 + 32*8 = 268): all 32 children -> block 3 */
            kui_wr_be16(buf + 128u + 0u, 0u); /* isLeaf = 0 */
            kui_wr_be16(buf + 128u + 2u, 32u);
            for (uint32_t i = 0u; i < 32u; i++) {
                kui_wr_be32(buf + 128u + 12u + i * 8u, 3u);
                kui_wr_be32(buf + 128u + 16u + i * 8u, 3u);
            }
            /* Block table at idxOff (4 blocks: 0..3) */
            kui_wr_be32(buf + idxOff, 4u);
            kui_wr_be32(buf + idxOff + 4u + 1u * 8u, 64u);
            kui_wr_be32(buf + idxOff + 4u + 1u * 8u + 4u, 16u);
            kui_wr_be32(buf + idxOff + 4u + 2u * 8u, 96u);
            kui_wr_be32(buf + idxOff + 4u + 2u * 8u + 4u, 20u);
            kui_wr_be32(buf + idxOff + 4u + 3u * 8u, 128u);
            kui_wr_be32(buf + idxOff + 4u + 3u * 8u + 4u, 268u);
            /* Vars table at varsOff: KEYFORMAT=1, FACETKEYS=2, RENDITIONS=2 */
            kui_wr_be32(buf + varsOff, 3u);
            size_t vp = varsOff + 4u;
            const char *vnames[3] = { "KEYFORMAT", "FACETKEYS", "RENDITIONS" };
            uint32_t vblks[3] = { 1u, 2u, 2u };
            for (int i = 0; i < 3; i++) {
                uint8_t sl = (uint8_t)strlen(vnames[i]);
                kui_wr_be32(buf + vp, vblks[i]);
                buf[vp + 4u] = sl;
                memcpy(buf + vp + 5u, vnames[i], sl);
                vp += 5u + sl;
            }
            NSString *cycPath = [dirStr stringByAppendingPathComponent:@"cyclic.car"];
            NSData *d = [NSData dataWithBytes:buf length:sizeof(buf)];
            CHECK([d writeToFile:cycPath atomically:YES], "wrote cyclic.car");
            UIColor *cycCol = KidoUILookupCarColorAtPath(@"Nope", cycPath);
            CHECK(cycCol == nil, "Cyclic BOMStore tree aborts cleanly via nodeBudget");
            unlink([cycPath fileSystemRepresentation]);
        }

        /* 1c. Valid 3-component RLOC right at end of rendition (off + 40 == vlen). */
        {
            uint8_t buf[1024];
            memset(buf, 0, sizeof(buf));
            memcpy(buf, "BOMStore", 8);
            uint32_t idxOff = 600u;
            uint32_t varsOff = 800u;
            kui_wr_be32(buf + 16u, idxOff);
            kui_wr_be32(buf + 24u, varsOff);

            /* Blk 1: KEYFORMAT (off 48, len 16): attr 17 at pos 0 */
            kui_wr_le32(buf + 48u + 8u, 1u);
            kui_wr_le32(buf + 48u + 12u, 17u);
            /* Blk 2: FACETKEYS tree (off 64, len 20) -> root blk 3 */
            memcpy(buf + 64u, "tree", 4);
            kui_wr_be32(buf + 64u + 8u, 3u);
            /* Blk 3: FACETKEYS leaf (off 84, len 20): 1 entry (vIdx=5, kIdx=4) */
            kui_wr_be16(buf + 84u + 0u, 1u);
            kui_wr_be16(buf + 84u + 2u, 1u);
            kui_wr_be32(buf + 84u + 12u, 5u);
            kui_wr_be32(buf + 84u + 16u, 4u);
            /* Blk 4: key "Tri" (off 104, len 3) */
            memcpy(buf + 104u, "Tri", 3);
            /* Blk 5: facet value (off 112, len 10): n=1, attr=17, val=42 */
            kui_wr_le16(buf + 112u + 4u, 1u);
            kui_wr_le16(buf + 112u + 6u, 17u);
            kui_wr_le16(buf + 112u + 8u, 42u);
            /* Blk 6: RENDITIONS tree (off 128, len 20) -> root blk 7 */
            memcpy(buf + 128u, "tree", 4);
            kui_wr_be32(buf + 128u + 8u, 7u);
            /* Blk 7: RENDITIONS leaf (off 148, len 20): 1 entry (vIdx=9, kIdx=8) */
            kui_wr_be16(buf + 148u + 0u, 1u);
            kui_wr_be16(buf + 148u + 2u, 1u);
            kui_wr_be32(buf + 148u + 12u, 9u);
            kui_wr_be32(buf + 148u + 16u, 8u);
            /* Blk 8: rend key nameId=42 (off 168, len 2) */
            kui_wr_le16(buf + 168u, 42u);
            /* Blk 9: rend value (off 176, len 164 + 40 = 204): "ISTC" + 3-component RLOC at exact end! */
            memcpy(buf + 176u, "ISTC", 4);
            uint32_t rlocOff = 176u + 164u;
            memcpy(buf + rlocOff, "RLOC", 4);
            kui_wr_le32(buf + rlocOff + 12u, 3u);
            double rgb[3] = { 0.25, 0.50, 0.75 };
            memcpy(buf + rlocOff + 16u, rgb, sizeof(rgb));

            kui_wr_be32(buf + idxOff, 10u);
            uint32_t boffs[10] = { 0u, 48u, 64u, 84u, 104u, 112u, 128u, 148u, 168u, 176u };
            uint32_t blens[10] = { 0u, 16u, 20u, 20u, 3u, 10u, 20u, 20u, 2u, 204u };
            for (uint32_t i = 1u; i < 10u; i++) {
                kui_wr_be32(buf + idxOff + 4u + i * 8u, boffs[i]);
                kui_wr_be32(buf + idxOff + 4u + i * 8u + 4u, blens[i]);
            }
            kui_wr_be32(buf + varsOff, 3u);
            size_t vp = varsOff + 4u;
            const char *vnames[3] = { "KEYFORMAT", "FACETKEYS", "RENDITIONS" };
            uint32_t vblks[3] = { 1u, 2u, 6u };
            for (int i = 0; i < 3; i++) {
                uint8_t sl = (uint8_t)strlen(vnames[i]);
                kui_wr_be32(buf + vp, vblks[i]);
                buf[vp + 4u] = sl;
                memcpy(buf + vp + 5u, vnames[i], sl);
                vp += 5u + sl;
            }
            NSString *triPath = [dirStr stringByAppendingPathComponent:@"tri.car"];
            NSData *d = [NSData dataWithBytes:buf length:sizeof(buf)];
            CHECK([d writeToFile:triPath atomically:YES], "wrote tri.car");
            UIColor *triCol = KidoUILookupCarColorAtPath(@"Tri", triPath);
            CGFloat cr = 0, cg = 0, cb = 0, ca = 0;
            BOOL gotTri = (triCol != nil && [triCol getRed:&cr green:&cg blue:&cb alpha:&ca]);
            CHECK(gotTri && fabs(cr - 0.25) < 0.01 && fabs(cg - 0.50) < 0.01 &&
                  fabs(cb - 0.75) < 0.01 && fabs(ca - 1.0) < 0.01,
                  "3-component RLOC at exact end of rendition parses RGB + alpha=1");
            unlink([triPath fileSystemRepresentation]);
        }
        rmdir(tmpDir);

        /* 2. UIWindow retains surfLayer across displayIfNeeded when layer removes itself inside -display. */
        {
            UIWindow *win = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 320, 240)]);
            KidoSelfRemovingSurfaceLayer *sl = KUI_AUTORELEASE([[KidoSelfRemovingSurfaceLayer alloc] init]);
            [win.layer addSublayer:sl];
            [sl setNeedsDisplay];
            KidoMockYozoraCli *cli = KUI_AUTORELEASE([[KidoMockYozoraCli alloc] init]);
            [win kidoCompositeWithClient:cli surfaceID:1u];
            CHECK(sl.displayCalls == 1 && sl.superlayer == nil,
                  "UIWindow holds surfLayer safely across self-removal in -display");
        }

        /* 3. Constraint outliving deallocated UIView/UILayoutGuide + grandparent constraint cleanup. */
        {
            id<KidoTestLayoutConstraint> dangling = nil;
            @autoreleasepool {
                UIView *p = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(0, 0, 400, 300)]);
                UIView *c = KUI_AUTORELEASE([[UIView alloc] initWithFrame:KUI_RECT_ZERO]);
                [p addSubview:c];
                dangling = KUI_RETAIN([(id<KidoTestLayoutAnchor>)c.leadingAnchor
                    constraintEqualToAnchor:p.safeAreaLayoutGuide.leadingAnchor constant:12.0]);
                dangling.active = YES;
                [p layoutIfNeeded];
            }
            /* p and c are now deallocated; mutating constant and active must NOT UAF! */
            dangling.constant = 48.0;
            dangling.active = NO;
            CHECK(!dangling.isActive, "Detached host constraint stays safe after UIView/UILayoutGuide dealloc");
            KUI_RELEASE(dangling);

            /* Grandparent-owned constraint removed on deactivation (sole strong ref in gp->_constraints) */
            UIView *gp = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(0, 0, 500, 500)]);
            UIView *mid = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(0, 0, 400, 400)]);
            UIView *gc = KUI_AUTORELEASE([[UIView alloc] initWithFrame:KUI_RECT_ZERO]);
            [gp addSubview:mid];
            [mid addSubview:gc];
            @autoreleasepool {
                id<KidoTestLayoutConstraint> gpc1 = [(id<KidoTestLayoutAnchor>)gc.leadingAnchor
                    constraintEqualToAnchor:gp.leadingAnchor constant:10.0];
                gpc1.active = YES;
            }
            CHECK(gp.constraints.count == 1u, "Grandparent owns cross-level constraint");
            /* Now gp->_constraints holds the SOLE strong reference to gpc1 under MRC! */
            @autoreleasepool {
                id<KidoTestLayoutConstraint> soleRef = gp.constraints.firstObject;
                soleRef.active = NO;
            }
            CHECK(gp.constraints.count == 0u,
                  "Deactivating sole-ref grandparent constraint has zero MRC UAF");

            id<KidoTestLayoutConstraint> gpc2 = [(id<KidoTestLayoutAnchor>)gc.topAnchor
                constraintEqualToAnchor:gp.topAnchor constant:20.0];
            gpc2.active = YES;
            CHECK(gp.constraints.count == 1u, "Grandparent owns second cross-level constraint");
            [mid removeFromSuperview];
            CHECK(gp.constraints.count == 0u, "removeFromSuperview cleans ancestor constraints referencing descendants");
        }

        /* 4. UITextField invalidates _attributedText on all plain-text edits while preserving setAttributedText:. */
        {
            UITextField *tf = KUI_AUTORELEASE([[UITextField alloc] initWithFrame:CGRectMake(0, 0, 200, 30)]);
            NSAttributedString *as = KUI_AUTORELEASE([[NSAttributedString alloc] initWithString:@"styled"]);
            tf.attributedText = as;
            CHECK([tf.attributedText.string isEqualToString:@"styled"] && [tf.text isEqualToString:@"styled"],
                  "setAttributedText preserves attributedText and updates plain text");
            [tf insertText:@"!"];
            CHECK([tf.text isEqualToString:@"styled!"] && [tf.attributedText.string isEqualToString:@"styled!"],
                  "insertText invalidates stale _attributedText");
            [tf deleteBackward];
            CHECK([tf.text isEqualToString:@"styled"] && [tf.attributedText.string isEqualToString:@"styled"],
                  "deleteBackward invalidates stale _attributedText");
            tf.attributedText = as;
            UITextRange *rng = [UITextRange kidoRangeWithStart:[UITextPosition kidoPositionWithOffset:0]
                                                           end:[UITextPosition kidoPositionWithOffset:6]];
            [tf replaceRange:rng withText:@"rep"];
            CHECK([tf.attributedText.string isEqualToString:@"rep"],
                  "replaceRange invalidates stale _attributedText");
            tf.attributedText = as;
            [tf setMarkedText:@"ime" selectedRange:NSMakeRange(3, 0)];
            CHECK([tf.attributedText.string isEqualToString:@"styledime"],
                  "setMarkedText invalidates stale _attributedText");
            tf.text = @"plain";
            CHECK([tf.attributedText.string isEqualToString:@"plain"],
                  "setText invalidates stale _attributedText");
        }
    }
}

@interface KidoSubsurfaceMockClient : NSObject
@property (nonatomic) uint32_t nextID;
@property (nonatomic) NSUInteger createSurfCount;
@property (nonatomic) NSUInteger destroySurfCount;
@property (nonatomic) uint32_t lastDestroyedSurfID;
@property (nonatomic) BOOL failNextSubWinCreate;
@property (nonatomic) NSUInteger createWinCount;
@property (nonatomic) NSUInteger updateWinCount;
@property (nonatomic) NSUInteger destroyWinCount;
@property (nonatomic) NSUInteger attachCount;
@property (nonatomic) NSUInteger commitCount;
@property (nonatomic) uint32_t lastSubWinID;
@property (nonatomic) uint32_t lastSubSurfID;
@property (nonatomic) yz_win_config_t lastSubCfg;
@property (nonatomic) uint32_t lastMainAttachedSurf;
@property (nonatomic) uint32_t lastSubAttachedSurf;
@property (nonatomic) BOOL mainHijackedByTokenAB;
@end

@implementation KidoSubsurfaceMockClient
- (instancetype)init
{
    self = [super init];
    if (self) _nextID = 10u;
    return self;
}
- (uint32_t)createSurface
{
    _createSurfCount++;
    return _nextID++;
}
- (BOOL)destroySurface:(uint32_t)sid
{
    _destroySurfCount++;
    _lastDestroyedSurfID = sid;
    return YES;
}
- (uint32_t)createWindowWithConfig:(yz_win_config_t)cfg
{
    if ((cfg.flags & YZ_WIN_FLAG_SUBSURFACE) && _failNextSubWinCreate) {
        _failNextSubWinCreate = NO;
        return 0u;
    }
    uint32_t wid = _nextID++;
    _createWinCount++;
    if (cfg.flags & YZ_WIN_FLAG_SUBSURFACE) {
        _lastSubWinID = wid;
        _lastSubSurfID = cfg.surface_id;
        _lastSubCfg = cfg;
    }
    return wid;
}
- (BOOL)updateWindowConfig:(yz_win_config_t)cfg forWindow:(uint32_t)wid
{
    _updateWinCount++;
    if (wid == _lastSubWinID && (cfg.flags & YZ_WIN_FLAG_SUBSURFACE))
        _lastSubCfg = cfg;
    return YES;
}
- (BOOL)destroyWindow:(uint32_t)wid
{
    (void)wid;
    _destroyWinCount++;
    return YES;
}
- (BOOL)attachSurface:(uint32_t)surfID
                token:(const uint8_t [YZ_TOKEN_LEN])token
                width:(uint32_t)width
               height:(uint32_t)height
          pixelFormat:(uint32_t)pixelFormat
          bytesPerRow:(uint32_t)bytesPerRow
             scale120:(uint32_t)scale120
         acquireEvent:(uint64_t)acquireEventID
         acquireValue:(uint64_t)acquireValue
         releaseEvent:(uint64_t)releaseEventID
         releaseValue:(uint64_t)releaseValue
{
    (void)token; (void)width; (void)height; (void)pixelFormat; (void)bytesPerRow;
    (void)scale120; (void)acquireEventID; (void)acquireValue; (void)releaseEventID; (void)releaseValue;
    _attachCount++;
    if (surfID == _lastSubSurfID && _lastSubSurfID != 0u) {
        _lastSubAttachedSurf = surfID;
    } else {
        _lastMainAttachedSurf = surfID;
        if (token && token[0] == 0xABu)
            _mainHijackedByTokenAB = YES;
    }
    return YES;
}
- (BOOL)commitSurface:(uint32_t)surfID
{
    (void)surfID;
    _commitCount++;
    return YES;
}
@end

@interface KidoConsumingKeyView : UIView <UITextInput>
@property (nonatomic) NSInteger lastHIDCode;
@property (nonatomic, copy) NSString *lastChars;
@property (nonatomic, copy) NSString *lastIgnChars;
@property (nonatomic) UIKeyModifierFlags lastMods;
@property (nonatomic) NSInteger pressesCount;
@property (nonatomic) NSInteger deleteBackwardCount;
@property (nonatomic) NSInteger insertTextCount;
@property (nonatomic) BOOL consumePresses;
@end

@implementation KidoConsumingKeyView
- (BOOL)canBecomeFirstResponder { return YES; }
- (void)dealloc
{
    KUI_RELEASE(_lastChars);
    KUI_RELEASE(_lastIgnChars);
    KUI_SUPER_DEALLOC();
}
- (void)pressesBegan:(NSSet *)presses withEvent:(UIEvent *)event
{
    _pressesCount++;
    UIPress *p = [presses anyObject];
    if (p && p.key) {
        _lastHIDCode = p.key.keyCode;
        self.lastChars = p.key.characters;
        self.lastIgnChars = p.key.charactersIgnoringModifiers;
        _lastMods = p.key.modifierFlags;
    }
    if (!_consumePresses)
        [super pressesBegan:presses withEvent:event];
}
- (BOOL)hasText { return YES; }
- (void)insertText:(NSString *)text { (void)text; _insertTextCount++; }
- (void)deleteBackward { _deleteBackwardCount++; }
- (NSString *)textInRange:(UITextRange *)range { (void)range; return @""; }
- (void)replaceRange:(UITextRange *)range withText:(NSString *)text { (void)range; (void)text; }
- (UITextRange *)selectedTextRange { return nil; }
- (void)setSelectedTextRange:(UITextRange *)r { (void)r; }
- (UITextRange *)markedTextRange { return nil; }
- (NSDictionary *)markedTextStyle { return nil; }
- (void)setMarkedTextStyle:(NSDictionary *)s { (void)s; }
- (void)setMarkedText:(NSString *)markedText selectedRange:(NSRange)selectedRange { (void)markedText; (void)selectedRange; }
- (void)unmarkText {}
- (UITextPosition *)beginningOfDocument { return nil; }
- (UITextPosition *)endOfDocument { return nil; }
- (UITextRange *)textRangeFromPosition:(UITextPosition *)fromPosition toPosition:(UITextPosition *)toPosition { (void)fromPosition; (void)toPosition; return nil; }
- (UITextPosition *)positionFromPosition:(UITextPosition *)position offset:(NSInteger)offset { (void)position; (void)offset; return nil; }
- (NSComparisonResult)comparePosition:(UITextPosition *)position toPosition:(UITextPosition *)other { (void)position; (void)other; return NSOrderedSame; }
- (NSInteger)offsetFromPosition:(UITextPosition *)from toPosition:(UITextPosition *)toPosition { (void)from; (void)toPosition; return 0; }
- (CGRect)firstRectForRange:(UITextRange *)range { (void)range; return KUI_RECT_ZERO; }
- (CGRect)caretRectForPosition:(UITextPosition *)position { (void)position; return KUI_RECT_ZERO; }
@end

@interface KidoSelfRemovingKeyView : UIView <UITextInput>
@property (nonatomic, assign) int *textCallsOut;
@property (nonatomic, assign) int *deallocOut;
@property (nonatomic) BOOL removeOnBegan;
@property (nonatomic) BOOL removeOnEnded;
@end

@implementation KidoSelfRemovingKeyView
- (BOOL)canBecomeFirstResponder { return YES; }
- (void)dealloc
{
    if (_deallocOut) (*_deallocOut)++;
    KUI_SUPER_DEALLOC();
}
- (void)pressesBegan:(NSSet *)presses withEvent:(UIEvent *)event
{
    if (_removeOnBegan) {
        [self resignFirstResponder];
        [self removeFromSuperview];
    }
    [super pressesBegan:presses withEvent:event];
}
- (void)pressesEnded:(NSSet *)presses withEvent:(UIEvent *)event
{
    if (_removeOnEnded) {
        [self resignFirstResponder];
        [self removeFromSuperview];
    }
    [super pressesEnded:presses withEvent:event];
}
- (BOOL)hasText { return YES; }
- (void)insertText:(NSString *)text { (void)text; if (_textCallsOut) (*_textCallsOut)++; }
- (void)deleteBackward { if (_textCallsOut) (*_textCallsOut)++; }
- (NSString *)textInRange:(UITextRange *)range { (void)range; return @""; }
- (void)replaceRange:(UITextRange *)range withText:(NSString *)text { (void)range; (void)text; }
- (UITextRange *)selectedTextRange { return nil; }
- (void)setSelectedTextRange:(UITextRange *)r { (void)r; }
- (UITextRange *)markedTextRange { return nil; }
- (NSDictionary *)markedTextStyle { return nil; }
- (void)setMarkedTextStyle:(NSDictionary *)s { (void)s; }
- (void)setMarkedText:(NSString *)markedText selectedRange:(NSRange)selectedRange { (void)markedText; (void)selectedRange; }
- (void)unmarkText {}
- (UITextPosition *)beginningOfDocument { return nil; }
- (UITextPosition *)endOfDocument { return nil; }
- (UITextRange *)textRangeFromPosition:(UITextPosition *)fromPosition toPosition:(UITextPosition *)toPosition { (void)fromPosition; (void)toPosition; return nil; }
- (UITextPosition *)positionFromPosition:(UITextPosition *)position offset:(NSInteger)offset { (void)position; (void)offset; return nil; }
- (NSComparisonResult)comparePosition:(UITextPosition *)position toPosition:(UITextPosition *)other { (void)position; (void)other; return NSOrderedSame; }
- (NSInteger)offsetFromPosition:(UITextPosition *)from toPosition:(UITextPosition *)toPosition { (void)from; (void)toPosition; return 0; }
- (CGRect)firstRectForRange:(UITextRange *)range { (void)range; return KUI_RECT_ZERO; }
- (CGRect)caretRectForPosition:(UITextPosition *)position { (void)position; return KUI_RECT_ZERO; }
@end

@interface UITouch (KidoTestPointer)
- (NSInteger)type;
- (CGPoint)preciseLocationInView:(UIView *)view;
@end

static void testTahoeChromeSubsurfaceAndHIDKeys(void)
{
    @autoreleasepool {
        /* 1. Complete Apple kVK_* -> USB HID Usage Page 0x07 (UIKeyboardHIDUsage) mapping */
        CHECK(kui_hid_usage_for_vk(51) == 0x2A, "HID: kVK_Delete (51) -> Backspace 0x2A");
        CHECK(kui_hid_usage_for_vk(36) == 0x28, "HID: kVK_Return (36) -> Return 0x28");
        CHECK(kui_hid_usage_for_vk(53) == 0x29, "HID: kVK_Escape (53) -> Escape 0x29");
        CHECK(kui_hid_usage_for_vk(48) == 0x2B, "HID: kVK_Tab (48) -> Tab 0x2B");
        CHECK(kui_hid_usage_for_vk(49) == 0x2C, "HID: kVK_Space (49) -> Space 0x2C");
        CHECK(kui_hid_usage_for_vk(117) == 0x4C, "HID: kVK_ForwardDelete (117) -> 0x4C");
        CHECK(kui_hid_usage_for_vk(123) == 0x50, "HID: kVK_LeftArrow (123) -> 0x50");
        CHECK(kui_hid_usage_for_vk(124) == 0x4F, "HID: kVK_RightArrow (124) -> 0x4F");
        CHECK(kui_hid_usage_for_vk(125) == 0x51, "HID: kVK_DownArrow (125) -> 0x51");
        CHECK(kui_hid_usage_for_vk(126) == 0x52, "HID: kVK_UpArrow (126) -> 0x52");
        CHECK(kui_hid_usage_for_vk(0) == 0x04 && kui_hid_usage_for_vk(11) == 0x05 &&
              kui_hid_usage_for_vk(8) == 0x06 && kui_hid_usage_for_vk(6) == 0x1D,
              "HID: kVK ANSI letters A/B/C/Z -> 0x04/0x05/0x06/0x1D");
        CHECK(kui_hid_usage_for_vk(18) == 0x1E && kui_hid_usage_for_vk(29) == 0x27,
              "HID: kVK ANSI digits 1/0 -> 0x1E/0x27");
        CHECK(kui_hid_usage_for_vk(55) == 0xE3 && kui_hid_usage_for_vk(59) == 0xE0,
              "HID: kVK modifiers LeftCmd/LeftCtrl -> 0xE3/0xE0");

        /* 2. Custom pressesBegan: consumer receives exact USB HID 0x2A and does NOT double-fire UITextInput */
        UIWindow *win = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 1120, 620)]);
        KidoConsumingKeyView *kv = KUI_AUTORELEASE([[KidoConsumingKeyView alloc] initWithFrame:CGRectMake(300, 0, 820, 620)]);
        kv.consumePresses = YES;
        [win addSubview:kv];
        [kv becomeFirstResponder];

        yz_input_ev_t evBs;
        memset(&evBs, 0, sizeof(evBs));
        evBs.type = KMTL_IN_EV_KEY_DOWN;
        evBs.code = 51u; /* kVK_Delete (Backspace) */
        [win kidoHandleYozoraInputEvent:evBs];
        CHECK(kv.pressesCount == 1 && kv.lastHIDCode == 0x2A &&
              [kv.lastChars isEqualToString:UIKeyInputDelete] && kv.deleteBackwardCount == 0,
              "HID: pressesBegan consumer gets Backspace HID 0x2A with zero deleteBackward double-fire");

        /* Ctrl+C sends HID 0x06, characters=\x03, ignoringMods=c, UIKeyModifierControl */
        yz_input_ev_t evCtrlC;
        memset(&evCtrlC, 0, sizeof(evCtrlC));
        evCtrlC.type = KMTL_IN_EV_KEY_DOWN;
        evCtrlC.code = 8u; /* kVK_ANSI_C */
        evCtrlC.flags = KMTL_INPUT_MOD_CTRL;
        [win kidoHandleYozoraInputEvent:evCtrlC];
        CHECK(kv.lastHIDCode == 0x06 && [kv.lastChars isEqualToString:@"\x03"] &&
              [kv.lastIgnChars isEqualToString:@"c"] && (kv.lastMods & UIKeyModifierControl) != 0,
              "HID: Ctrl+C produces HID 0x06 + ETX \\x03 + ignoringMods 'c'");

        /* Unhandled pressesBegan: (UITextField) still fires UITextInput insertText/deleteBackward once */
        UITextField *tf = KUI_AUTORELEASE([[UITextField alloc] initWithFrame:CGRectMake(12, 12, 200, 32)]);
        [win addSubview:tf];
        [tf becomeFirstResponder];
        uint16_t seq[4] = { 0u, 11u, 8u, 51u }; /* a, b, c, Backspace */
        for (int i = 0; i < 4; i++) {
            yz_input_ev_t kev;
            memset(&kev, 0, sizeof(kev));
            kev.type = KMTL_IN_EV_KEY_DOWN;
            kev.code = seq[i];
            [win kidoHandleYozoraInputEvent:kev];
        }
        CHECK([tf.text isEqualToString:@"ab"],
              "HID: UITextField typing a,b,c + Backspace(51) yields 'ab' without double-firing");

        /* 3. CALayer convertRect:toLayer: across nested view hierarchy */
        UIView *splitPane = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(300, 0, 820, 620)]);
        MockTokenSurfaceView *subPane = KUI_AUTORELEASE([[MockTokenSurfaceView alloc] initWithFrame:CGRectMake(0, 48, 820, 572)]);
        ((MockTokenSurfaceLayer *)subPane.layer).mockGen = 1ULL;
        [splitPane addSubview:subPane];
        [win addSubview:splitPane];
        CGRect conv = [subPane.layer convertRect:subPane.layer.bounds toLayer:win.layer];
        CHECK(fabs(conv.origin.x - 300.0) < 0.5 && fabs(conv.origin.y - 48.0) < 0.5 &&
              fabs(conv.size.width - 820.0) < 0.5 && fabs(conv.size.height - 572.0) < 0.5,
              "CALayer convertRect:toLayer: resolves exact nested pane rect (300,48,820,572)");

        /* 4. SF Symbol vector generation produces non-empty 32x32 @2x icons */
        NSArray *syms = @[@"sidebar.left", @"plus", @"xmark", @"gearshape", @"ellipsis"];
        BOOL allSymsNonEmpty = YES;
        for (NSString *sym in syms) {
            UIImage *im = [UIImage systemImageNamed:sym];
            uint8_t *px = NULL;
            uint32_t w = 0, h = 0;
            BOOL ok = im && [im kidoCopyRGBA8Pixels:&px width:&w height:&h];
            uint64_t nonZero = 0;
            if (ok && px) {
                for (size_t i = 0; i < (size_t)w * (size_t)h; i++) {
                    if (px[i * 4u + 3u] > 16u) nonZero++;
                }
                free(px);
            }
            if (!ok || w != 32u || h != 32u || nonZero < 20u)
                allSymsNonEmpty = NO;
        }
        CHECK(allSymsNonEmpty, "SF Symbols sidebar.left/plus/xmark/gearshape/ellipsis render crisp 32x32 @2x pixels");

        /* 5. UIButton layoutSubviews sizes titleLabel and UIImageView initWithFrame defaults userInteractionEnabled=NO */
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.frame = CGRectMake(12, 68, 276, 44);
        [btn setTitle:@"New Tab" forState:UIControlStateNormal];
        [btn layoutIfNeeded];
        CHECK(fabs(btn.titleLabel.frame.size.width - 276.0) < 0.5 &&
              fabs(btn.titleLabel.frame.size.height - 44.0) < 0.5,
              "UIButton layoutSubviews sizes _titleLabel to button bounds");

        UIView *hitHost = KUI_AUTORELEASE([[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)]);
        UIButton *iconBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        iconBtn.frame = CGRectMake(10, 10, 40, 40);
        UIImageView *iconIv = KUI_AUTORELEASE([[UIImageView alloc] initWithFrame:CGRectMake(22, 22, 16, 16)]);
        iconIv.image = [UIImage systemImageNamed:@"sidebar.left"];
        [hitHost addSubview:iconBtn];
        [hitHost addSubview:iconIv];
        UIView *hitRes = [hitHost hitTest:CGPointMake(30, 30) withEvent:nil];
        CHECK(!iconIv.userInteractionEnabled && hitRes == iconBtn,
              "UIImageView initWithFrame defaults userInteractionEnabled=NO so clicks hit underlying UIButton");

        /* 6. MRC+ARC ASan UAF test: pressesBegan: / pressesEnded: removes & deallocates firstResponder */
        int srTextCalls = 0;
        int srDeallocs = 0;
        UIWindow *srWin = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 200, 200)]);
        [srWin makeKeyWindow];
        @autoreleasepool {
            KidoSelfRemovingKeyView *sr1 = [[KidoSelfRemovingKeyView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
            sr1.textCallsOut = &srTextCalls;
            sr1.deallocOut = &srDeallocs;
            sr1.removeOnBegan = YES;
            [srWin addSubview:sr1];
            [sr1 becomeFirstResponder];
            KUI_RELEASE(sr1); /* Only superview holds it now! */
            yz_input_ev_t kd;
            memset(&kd, 0, sizeof(kd));
            kd.type = KMTL_IN_EV_KEY_DOWN;
            kd.code = 0u; /* 'a' */
            [srWin kidoHandleYozoraInputEvent:kd];
        }
        CHECK(srDeallocs == 1 && srTextCalls == 0,
              "pressesBegan self-deallocating firstResponder completes with zero UAF and skips UITextInput");

        @autoreleasepool {
            KidoSelfRemovingKeyView *sr2 = [[KidoSelfRemovingKeyView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
            sr2.textCallsOut = &srTextCalls;
            sr2.deallocOut = &srDeallocs;
            sr2.removeOnEnded = YES;
            [srWin addSubview:sr2];
            [sr2 becomeFirstResponder];
            KUI_RELEASE(sr2);
            yz_input_ev_t ku;
            memset(&ku, 0, sizeof(ku));
            ku.type = KMTL_IN_EV_KEY_UP;
            ku.code = 0u;
            [srWin kidoHandleYozoraInputEvent:ku];
        }
        CHECK(srDeallocs == 2, "pressesEnded self-deallocating firstResponder completes with zero UAF");

        /* 7. Subsurface intersection clipping, OOB teardown, and failed createWindowWithConfig cleanup */
        UIWindow *subWin = KUI_AUTORELEASE([[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 800, 600)]);
        [subWin setValue:@(100u) forKey:@"_yzWinID"];
        MockTokenSurfaceView *sv = KUI_AUTORELEASE([[MockTokenSurfaceView alloc] initWithFrame:CGRectMake(200, 50, 600, 550)]);
        ((MockTokenSurfaceLayer *)sv.layer).mockGen = 1ULL;
        [subWin addSubview:sv];
        KidoSubsurfaceMockClient *scli = KUI_AUTORELEASE([[KidoSubsurfaceMockClient alloc] init]);

        /* Failed createWindowWithConfig: must destroy leaked sub-surface immediately and not hijack main surf */
        scli.failNextSubWinCreate = YES;
        [subWin kidoCompositeWithClient:scli surfaceID:1u];
        CHECK(scli.createSurfCount == 1u && scli.destroySurfCount == 1u &&
              !scli.mainHijackedByTokenAB && scli.lastSubWinID == 0u,
              "failed createWindowWithConfig destroys sub-surface and never hijacks main surface");

        /* Retry succeeds and creates exact intersected subsurface rect */
        [subWin kidoCompositeWithClient:scli surfaceID:1u];
        CHECK(scli.createWinCount == 1u && scli.lastSubWinID != 0u &&
              scli.lastSubCfg.logical_bounds.x == 200 && scli.lastSubCfg.logical_bounds.y == 50 &&
              scli.lastSubCfg.logical_bounds.w == 600 && scli.lastSubCfg.logical_bounds.h == 550,
              "retry creates subsurface with exact bounds (200,50,600,550)");

        /* Move layer completely OOB -> empty intersection tears down subsurface cleanly */
        sv.frame = CGRectMake(2000, 2000, 100, 100);
        [subWin kidoCompositeWithClient:scli surfaceID:1u];
        CHECK(scli.destroyWinCount == 1u && scli.destroySurfCount == 2u,
              "OOB subsurface intersection tears down subsurface cleanly");

        /* 8. NaN rect safety in UIImage / UIImageView / UIButton drawing */
        UIImage *nanSym = [UIImage systemImageNamed:@"plus"];
        CGRect nanRect = CGRectMake(NAN, 0.0, NAN, 16.0);
        [nanSym kidoDrawInRect:nanRect withTintColor:[UIColor whiteColor] inContext:(CGContextRef)(uintptr_t)0x1];
        UIImageView *nanIv = KUI_AUTORELEASE([[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 20, 20)]);
        nanIv.image = nanSym;
        [nanIv drawRect:nanRect];
        UIButton *nanBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [nanBtn setImage:nanSym forState:UIControlStateNormal];
        [nanBtn drawRect:nanRect];
        CHECK(YES, "NaN rects rejected cleanly in UIImage/UIImageView/UIButton draw paths");

        /* 9. CapsLock (AlphaShift), keypad characters, and kidoTitlebarDidChange shrinking safeAreaInsets.top */
        [kv becomeFirstResponder];
        yz_input_ev_t capsEv;
        memset(&capsEv, 0, sizeof(capsEv));
        capsEv.type = KMTL_IN_EV_KEY_DOWN;
        capsEv.code = 0u; /* 'a' */
        capsEv.flags = KMTL_INPUT_MOD_CAPS;
        [win kidoHandleYozoraInputEvent:capsEv];
        CHECK([kv.lastChars isEqualToString:@"A"], "CapsLock + 'a' -> 'A'");
        capsEv.flags = KMTL_INPUT_MOD_CAPS | KMTL_INPUT_MOD_SHIFT;
        [win kidoHandleYozoraInputEvent:capsEv];
        CHECK([kv.lastChars isEqualToString:@"a"], "CapsLock + Shift + 'a' -> 'a'");
        capsEv.code = 18u; /* '1' */
        capsEv.flags = KMTL_INPUT_MOD_CAPS;
        [win kidoHandleYozoraInputEvent:capsEv];
        CHECK([kv.lastChars isEqualToString:@"1"], "CapsLock + '1' stays '1'");
        capsEv.code = 89u; /* Keypad 7 */
        capsEv.flags = 0u;
        [win kidoHandleYozoraInputEvent:capsEv];
        CHECK([kv.lastChars isEqualToString:@"7"] && kv.lastHIDCode == 0x5F,
              "Keypad 7 produces '7' and HID 0x5F");
        capsEv.code = 69u; /* Keypad + */
        [win kidoHandleYozoraInputEvent:capsEv];
        CHECK([kv.lastChars isEqualToString:@"+"] && kv.lastHIDCode == 0x57,
              "Keypad + produces '+' and HID 0x57");

        UISceneConfiguration *tbScfg = [UISceneConfiguration configurationWithName:@"tb"
                                                                       sessionRole:@"UIWindowSceneSessionRoleApplication"];
        UISceneSession *tbSess = KUI_AUTORELEASE([[UISceneSession alloc] initWithKidoRole:tbScfg.role configuration:tbScfg]);
        UIWindowScene *tbScene = KUI_AUTORELEASE([[UIWindowScene alloc] initWithSession:tbSess connectionOptions:nil]);
        UIWindow *tbWin = KUI_AUTORELEASE([[UIWindow alloc] initWithWindowScene:tbScene]);
        UITitlebar *tbObj = (UITitlebar *)tbScene.titlebar;
        tbObj.toolbar = KUI_AUTORELEASE([[NSObject alloc] init]);
        [tbWin kidoTitlebarDidChange];
        CHECK(fabs(tbWin.safeAreaInsets.top - 52.0) < 0.5,
              "attaching toolbar grows safeAreaInsets.top to 52pt");
        tbObj.toolbar = nil;
        [tbWin kidoTitlebarDidChange];
        CHECK(fabs(tbWin.safeAreaInsets.top - 0.0) < 0.5,
              "removing toolbar shrinks safeAreaInsets.top cleanly back to 0pt");

        /* 10. UITouch Catalyst pointer properties (type == UITouchTypeIndirectPointer, preciseLocationInView:) */
        UITouch *ptTouch = KUI_AUTORELEASE([[UITouch alloc] initWithKidoWindow:win
                                                                          view:kv
                                                                      location:CGPointMake(350.0, 40.0)
                                                                  prevLocation:CGPointMake(340.0, 40.0)
                                                                         phase:UITouchPhaseBegan
                                                                      tapCount:1u
                                                                     timestamp:1.0]);
        NSInteger tType = [ptTouch type];
        CGPoint precPt = [ptTouch preciseLocationInView:kv];
        CHECK(tType == 3 && fabs(precPt.x - 50.0) < 0.5 && fabs(precPt.y - 40.0) < 0.5,
              "UITouch exposes Catalyst type=UITouchTypeIndirectPointer(3) and preciseLocationInView:");
    }
}

int main(void)
{
    testLayerClassAndHierarchy();
    testViewControllerLifecycle();
    testResponderKeyCommandsTextAndGestures();
    testMenusPasteboardDrawingAndTraits();
    testSurfaceResponderModifierAndTextEdges();
    testAutoLayoutAndSceneAPIs();
    testAssetsCarConstraintsAndTextFieldEdges();
    testTahoeChromeSubsurfaceAndHIDKeys();
#if __has_feature(objc_arc)
    const char *mode = "ARC";
#else
    const char *mode = "MRC";
#endif
    printf("UIKit Catalyst host ASan+UBSan (%s): %d passed, %d failed\n", mode, gPassed, gFailed);
    return gFailed == 0 ? 0 : 1;
}
