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

@interface TestAliasSurfaceView : UIView
@end

@implementation TestAliasSurfaceView
+ (Class)layerClass
{
    return [IOSurfaceLayer class];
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
        CHECK([av.layer isKindOfClass:[IOSurfaceLayer class]],
              "UIView +layerClass returning IOSurfaceLayer instantiates IOSurfaceLayer");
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

        /* Simulate Cmd+K via Yozora input event (keycode 40 = 'k') */
        yz_input_ev_t ev;
        memset(&ev, 0, sizeof(ev));
        ev.type = KMTL_IN_EV_KEY_DOWN;
        ev.code = 40;
        ev.flags = (uint32_t)UIKeyModifierCommand;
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

int main(void)
{
    testLayerClassAndHierarchy();
    testViewControllerLifecycle();
    testResponderKeyCommandsTextAndGestures();
    testMenusPasteboardDrawingAndTraits();
#if __has_feature(objc_arc)
    const char *mode = "ARC";
#else
    const char *mode = "MRC";
#endif
    printf("UIKit Catalyst host ASan+UBSan (%s): %d passed, %d failed\n", mode, gPassed, gFailed);
    return gFailed == 0 ? 0 : 1;
}
