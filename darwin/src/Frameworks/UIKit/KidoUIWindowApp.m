/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Catalyst UIWindow, UIScene, UIWindowScene, UISceneSession,
 * UISceneConfiguration, UIApplication, and UIApplicationMain wired directly
 * onto QuartzCore (CALayer / CAIOSurfaceLayer), Yozora compositor (zero-copy
 * 128-bit IOSurface token + hardened pread/seqlock SHM fallback), and Suisei
 * Semantic IR.
 */
#import "KidoUIKitInternal.h"
#include "../Yozora/yozora_shm_surface.h"

#include <objc/message.h>
#include <signal.h>

enum {
    kUiPollSliceMs    = 2,
    kUiMaxDrainIters  = 32,
    kUiBackBufCount   = 2u,
    kUiFourccBGRA     = 0x42475241u,
    kUiIoSurfLockRO   = 0x00000001u,
};

typedef struct kui_iosurf_vtable {
    int32_t (*lockFn)(void *, uint32_t, uint32_t *);
    int32_t (*unlockFn)(void *, uint32_t, uint32_t *);
    void *(*getBaseFn)(void *);
} kui_iosurf_vtable_t;

static const kui_iosurf_vtable_t *kui_iosurf(void)
{
    static kui_iosurf_vtable_t vt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *pLock = dlsym(RTLD_DEFAULT, "KidoIOSurfaceLock");
        void *pUnlock = dlsym(RTLD_DEFAULT, "KidoIOSurfaceUnlock");
        void *pBase = dlsym(RTLD_DEFAULT, "KidoIOSurfaceGetBaseAddress");
        memcpy(&vt.lockFn, &pLock, sizeof(pLock));
        memcpy(&vt.unlockFn, &pUnlock, sizeof(pUnlock));
        memcpy(&vt.getBaseFn, &pBase, sizeof(pBase));
    });
    return &vt;
}

UIKeyModifierFlags kui_map_modifiers(uint32_t rawMods)
{
    UIKeyModifierFlags out = 0;
    if (rawMods & KMTL_INPUT_MOD_CAPS)  out |= UIKeyModifierAlphaShift;
    if (rawMods & KMTL_INPUT_MOD_SHIFT) out |= UIKeyModifierShift;
    if (rawMods & KMTL_INPUT_MOD_CTRL)  out |= UIKeyModifierControl;
    if (rawMods & KMTL_INPUT_MOD_ALT)   out |= UIKeyModifierAlternate;
    if (rawMods & KMTL_INPUT_MOD_META)  out |= UIKeyModifierCommand;
    return out;
}

static volatile sig_atomic_t gUiSigStop = 0;

static void kui_on_signal(int sig)
{
    (void)sig;
    gUiSigStop = 1;
}

/* Complete Apple Carbon kVK_* -> USB HID Usage Page 0x07 (UIKeyboardHIDUsage) table. */
NSInteger kui_hid_usage_for_vk(uint16_t vk)
{
    switch (vk) {
    /* Letters A-Z (0x04..0x1D) */
    case 0:   return 0x04; /* kVK_ANSI_A */
    case 11:  return 0x05; /* kVK_ANSI_B */
    case 8:   return 0x06; /* kVK_ANSI_C */
    case 2:   return 0x07; /* kVK_ANSI_D */
    case 14:  return 0x08; /* kVK_ANSI_E */
    case 3:   return 0x09; /* kVK_ANSI_F */
    case 5:   return 0x0A; /* kVK_ANSI_G */
    case 4:   return 0x0B; /* kVK_ANSI_H */
    case 34:  return 0x0C; /* kVK_ANSI_I */
    case 38:  return 0x0D; /* kVK_ANSI_J */
    case 40:  return 0x0E; /* kVK_ANSI_K */
    case 37:  return 0x0F; /* kVK_ANSI_L */
    case 46:  return 0x10; /* kVK_ANSI_M */
    case 45:  return 0x11; /* kVK_ANSI_N */
    case 31:  return 0x12; /* kVK_ANSI_O */
    case 35:  return 0x13; /* kVK_ANSI_P */
    case 12:  return 0x14; /* kVK_ANSI_Q */
    case 15:  return 0x15; /* kVK_ANSI_R */
    case 1:   return 0x16; /* kVK_ANSI_S */
    case 17:  return 0x17; /* kVK_ANSI_T */
    case 32:  return 0x18; /* kVK_ANSI_U */
    case 9:   return 0x19; /* kVK_ANSI_V */
    case 13:  return 0x1A; /* kVK_ANSI_W */
    case 7:   return 0x1B; /* kVK_ANSI_X */
    case 16:  return 0x1C; /* kVK_ANSI_Y */
    case 6:   return 0x1D; /* kVK_ANSI_Z */
    /* Digits 1-9, 0 (0x1E..0x27) */
    case 18:  return 0x1E; /* 1 */
    case 19:  return 0x1F; /* 2 */
    case 20:  return 0x20; /* 3 */
    case 21:  return 0x21; /* 4 */
    case 23:  return 0x22; /* 5 */
    case 22:  return 0x23; /* 6 */
    case 26:  return 0x24; /* 7 */
    case 28:  return 0x25; /* 8 */
    case 25:  return 0x26; /* 9 */
    case 29:  return 0x27; /* 0 */
    /* Core editing & control (0x28..0x39) */
    case 36:  return 0x28; /* Return */
    case 53:  return 0x29; /* Escape */
    case 51:  return 0x2A; /* Delete (Backspace) */
    case 48:  return 0x2B; /* Tab */
    case 49:  return 0x2C; /* Space */
    case 27:  return 0x2D; /* - */
    case 24:  return 0x2E; /* = */
    case 33:  return 0x2F; /* [ */
    case 30:  return 0x30; /* ] */
    case 42:  return 0x31; /* \ */
    case 41:  return 0x33; /* ; */
    case 39:  return 0x34; /* ' */
    case 50:  return 0x35; /* ` */
    case 43:  return 0x36; /* , */
    case 47:  return 0x37; /* . */
    case 44:  return 0x38; /* / */
    case 57:  return 0x39; /* CapsLock */
    /* Function keys F1-F12 (0x3A..0x45) */
    case 122: return 0x3A; /* F1 */
    case 120: return 0x3B; /* F2 */
    case 99:  return 0x3C; /* F3 */
    case 118: return 0x3D; /* F4 */
    case 96:  return 0x3E; /* F5 */
    case 97:  return 0x3F; /* F6 */
    case 98:  return 0x40; /* F7 */
    case 100: return 0x41; /* F8 */
    case 101: return 0x42; /* F9 */
    case 109: return 0x43; /* F10 */
    case 103: return 0x44; /* F11 */
    case 111: return 0x45; /* F12 */
    /* Navigation & arrows (0x49..0x52) */
    case 114: return 0x49; /* Insert / Help */
    case 115: return 0x4A; /* Home */
    case 116: return 0x4B; /* PageUp */
    case 117: return 0x4C; /* Forward Delete */
    case 119: return 0x4D; /* End */
    case 121: return 0x4E; /* PageDown */
    case 124: return 0x4F; /* RightArrow */
    case 123: return 0x50; /* LeftArrow */
    case 125: return 0x51; /* DownArrow */
    case 126: return 0x52; /* UpArrow */
    /* Keypad (0x53..0x67) */
    case 71:  return 0x53; /* Keypad Clear */
    case 75:  return 0x54; /* Keypad / */
    case 67:  return 0x55; /* Keypad * */
    case 78:  return 0x56; /* Keypad - */
    case 69:  return 0x57; /* Keypad + */
    case 76:  return 0x58; /* Keypad Enter */
    case 83:  return 0x59; /* Keypad 1 */
    case 84:  return 0x5A; /* Keypad 2 */
    case 85:  return 0x5B; /* Keypad 3 */
    case 86:  return 0x5C; /* Keypad 4 */
    case 87:  return 0x5D; /* Keypad 5 */
    case 88:  return 0x5E; /* Keypad 6 */
    case 89:  return 0x5F; /* Keypad 7 */
    case 91:  return 0x60; /* Keypad 8 */
    case 92:  return 0x61; /* Keypad 9 */
    case 82:  return 0x62; /* Keypad 0 */
    case 65:  return 0x63; /* Keypad . */
    case 81:  return 0x67; /* Keypad = */
    /* Modifiers (0xE0..0xE7) */
    case 59:  return 0xE0; /* Left Control */
    case 56:  return 0xE1; /* Left Shift */
    case 58:  return 0xE2; /* Left Option */
    case 55:  return 0xE3; /* Left Command */
    case 62:  return 0xE4; /* Right Control */
    case 60:  return 0xE5; /* Right Shift */
    case 61:  return 0xE6; /* Right Option */
    case 54:  return 0xE7; /* Right Command */
    default:  return 0;
    }
}

/* US QWERTY macOS virtual keycode -> Mac Catalyst UIKey character mapping. */
static NSString *kui_chars_for_keycode(uint16_t kc, BOOL shift, BOOL caps, BOOL ctrl)
{
    BOOL upper = (shift != caps);
    NSString *base = @"";
    switch (kc) {
    case 0:  base = upper ? @"A" : @"a"; break;
    case 1:  base = upper ? @"S" : @"s"; break;
    case 2:  base = upper ? @"D" : @"d"; break;
    case 3:  base = upper ? @"F" : @"f"; break;
    case 4:  base = upper ? @"H" : @"h"; break;
    case 5:  base = upper ? @"G" : @"g"; break;
    case 6:  base = upper ? @"Z" : @"z"; break;
    case 7:  base = upper ? @"X" : @"x"; break;
    case 8:  base = upper ? @"C" : @"c"; break;
    case 9:  base = upper ? @"V" : @"v"; break;
    case 11: base = upper ? @"B" : @"b"; break;
    case 12: base = upper ? @"Q" : @"q"; break;
    case 13: base = upper ? @"W" : @"w"; break;
    case 14: base = upper ? @"E" : @"e"; break;
    case 15: base = upper ? @"R" : @"r"; break;
    case 16: base = upper ? @"Y" : @"y"; break;
    case 17: base = upper ? @"T" : @"t"; break;
    case 18: base = shift ? @"!" : @"1"; break;
    case 19: base = shift ? @"@" : @"2"; break;
    case 20: base = shift ? @"#" : @"3"; break;
    case 21: base = shift ? @"$" : @"4"; break;
    case 22: base = shift ? @"^" : @"6"; break;
    case 23: base = shift ? @"%" : @"5"; break;
    case 24: base = shift ? @"+" : @"="; break;
    case 25: base = shift ? @"(" : @"9"; break;
    case 26: base = shift ? @"&" : @"7"; break;
    case 27: base = shift ? @"_" : @"-"; break;
    case 28: base = shift ? @"*" : @"8"; break;
    case 29: base = shift ? @")" : @"0"; break;
    case 30: base = shift ? @"}" : @"]"; break;
    case 31: base = upper ? @"O" : @"o"; break;
    case 32: base = upper ? @"U" : @"u"; break;
    case 33: base = shift ? @"{" : @"["; break;
    case 34: base = upper ? @"I" : @"i"; break;
    case 35: base = upper ? @"P" : @"p"; break;
    case 36: return @"\r";
    case 37: base = upper ? @"L" : @"l"; break;
    case 38: base = upper ? @"J" : @"j"; break;
    case 39: base = shift ? @"\"" : @"'"; break;
    case 40: base = upper ? @"K" : @"k"; break;
    case 41: base = shift ? @":" : @";"; break;
    case 42: base = shift ? @"|" : @"\\"; break;
    case 43: base = shift ? @"<" : @","; break;
    case 44: base = shift ? @"?" : @"/"; break;
    case 45: base = upper ? @"N" : @"n"; break;
    case 46: base = upper ? @"M" : @"m"; break;
    case 47: base = shift ? @">" : @"."; break;
    case 48: return @"\t";
    case 49: return @" ";
    case 50: base = shift ? @"~" : @"`"; break;
    case 51: return UIKeyInputDelete;
    case 53: return UIKeyInputEscape;
    /* Keypad digits and operators */
    case 65: return @".";
    case 67: return @"*";
    case 69: return @"+";
    case 75: return @"/";
    case 76: return @"\r";
    case 78: return @"-";
    case 81: return @"=";
    case 82: return @"0";
    case 83: return @"1";
    case 84: return @"2";
    case 85: return @"3";
    case 86: return @"4";
    case 87: return @"5";
    case 88: return @"6";
    case 89: return @"7";
    case 91: return @"8";
    case 92: return @"9";
    case 117: return @""; /* Forward Delete handled via HID keyCode 0x4C */
    case 123: return UIKeyInputLeftArrow;
    case 124: return UIKeyInputRightArrow;
    case 125: return UIKeyInputDownArrow;
    case 126: return UIKeyInputUpArrow;
    default: return @"";
    }
    if (ctrl && base.length == 1u) {
        unichar ch = [base characterAtIndex:0u];
        if (ch >= 'a' && ch <= 'z') {
            unichar cc = (unichar)(ch - 'a' + 1);
            return [NSString stringWithCharacters:&cc length:1u];
        }
        if (ch >= 'A' && ch <= 'Z') {
            unichar cc = (unichar)(ch - 'A' + 1);
            return [NSString stringWithCharacters:&cc length:1u];
        }
        if (ch == '[') return @"\x1b";
        if (ch == '\\') return @"\x1c";
        if (ch == ']') return @"\x1d";
    }
    return base;
}

void kui_yozora_offer_clipboard(NSString *uti, NSData *payload)
{
    if (!uti || !payload) return;
    id cli = [[UIApplication sharedApplication] kidoYozoraClient];
    if (!cli) return;
    SEL sel = @selector(offerClipboardUTI:data:);
    if ([cli respondsToSelector:sel])
        ((BOOL (*)(id, SEL, NSString *, NSData *))objc_msgSend)(cli, sel, uti, payload);
}

/* --- Scene Types --- */

@implementation UIOpenURLContext {
    NSURL *_URL;
    id _options;
}
@synthesize URL = _URL;
@synthesize options = _options;

- (instancetype)initWithKidoURL:(NSURL *)url options:(id)options
{
    self = [super init];
    if (self) {
        _URL = KUI_COPY(url);
        _options = KUI_RETAIN(options);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_URL);
    KUI_RELEASE(_options);
    KUI_SUPER_DEALLOC();
}
@end

@implementation UISceneConnectionOptions {
    NSSet *_URLContexts;
    NSSet *_userActivities;
    NSString *_sourceApplication;
    NSString *_handoffUserActivityType;
    id _shortcutItem;
    id _notificationResponse;
}
@synthesize URLContexts = _URLContexts;
@synthesize userActivities = _userActivities;
@synthesize sourceApplication = _sourceApplication;
@synthesize handoffUserActivityType = _handoffUserActivityType;
@synthesize shortcutItem = _shortcutItem;
@synthesize notificationResponse = _notificationResponse;
- (instancetype)init
{
    self = [super init];
    if (self) {
        _URLContexts = [[NSSet alloc] init];
        _userActivities = [[NSSet alloc] init];
    }
    return self;
}
- (void)dealloc
{
    KUI_RELEASE(_URLContexts);
    KUI_RELEASE(_userActivities);
    KUI_RELEASE(_sourceApplication);
    KUI_RELEASE(_handoffUserActivityType);
    KUI_RELEASE(_shortcutItem);
    KUI_RELEASE(_notificationResponse);
    KUI_SUPER_DEALLOC();
}
@end

static Class kui_resolve_manifest_class(NSString *rawName, NSDictionary *info)
{
    if (![rawName isKindOfClass:[NSString class]] || rawName.length == 0u)
        return Nil;
    NSString *mod = [info[@"CFBundleExecutable"] isKindOfClass:[NSString class]]
                        ? info[@"CFBundleExecutable"]
                        : ([info[@"CFBundleName"] isKindOfClass:[NSString class]] ? info[@"CFBundleName"] : nil);
    NSString *expanded = rawName;
    if (mod.length > 0u && [rawName rangeOfString:@"$(PRODUCT_MODULE_NAME)"].location != NSNotFound) {
        expanded = [rawName stringByReplacingOccurrencesOfString:@"$(PRODUCT_MODULE_NAME)" withString:mod];
    }
    Class cls = NSClassFromString(expanded);
    if (!cls && mod.length > 0u && [expanded rangeOfString:@"."].location == NSNotFound) {
        cls = NSClassFromString([NSString stringWithFormat:@"%@.%@", mod, expanded]);
    }
    return cls;
}

@implementation UISceneConfiguration {
    NSString *_name;
    UISceneSessionRole _role;
    Class _sceneClass;
    Class _delegateClass;
}

@synthesize name = _name;
@synthesize role = _role;
@synthesize sceneClass = _sceneClass;
@synthesize delegateClass = _delegateClass;

+ (instancetype)configurationWithName:(NSString *)name sessionRole:(UISceneSessionRole)sessionRole
{
    return KUI_AUTORELEASE([[self alloc] initWithName:name sessionRole:sessionRole]);
}

- (instancetype)initWithName:(NSString *)name sessionRole:(UISceneSessionRole)sessionRole
{
    self = [super init];
    if (self) {
        _name = KUI_COPY(name);
        _role = KUI_COPY(sessionRole ?: @"UIWindowSceneSessionRoleApplication");
        _sceneClass = [UIWindowScene class];

        /* Populate delegateClass / sceneClass from Info.plist UIApplicationSceneManifest. */
        NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
        NSDictionary *manifest = [info[@"UIApplicationSceneManifest"] isKindOfClass:[NSDictionary class]]
                                     ? info[@"UIApplicationSceneManifest"] : nil;
        NSDictionary *cfgs = [manifest[@"UISceneConfigurations"] isKindOfClass:[NSDictionary class]]
                                 ? manifest[@"UISceneConfigurations"] : nil;
        NSArray *roleList = [cfgs[_role] isKindOfClass:[NSArray class]] ? cfgs[_role] : nil;
        NSDictionary *matched = nil;
        for (id entry in roleList) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *ed = (NSDictionary *)entry;
            NSString *en = [ed[@"UISceneConfigurationName"] isKindOfClass:[NSString class]]
                               ? ed[@"UISceneConfigurationName"] : nil;
            if (!matched) matched = ed;
            if (_name.length > 0u && [en isEqualToString:_name]) {
                matched = ed;
                break;
            }
        }
        if (matched) {
            Class dc = kui_resolve_manifest_class(matched[@"UISceneDelegateClassName"], info);
            if (dc) _delegateClass = dc;
            Class sc = kui_resolve_manifest_class(matched[@"UISceneClassName"], info);
            if (sc && [sc isSubclassOfClass:[UIScene class]]) _sceneClass = sc;
        }
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_name);
    KUI_RELEASE(_role);
    KUI_SUPER_DEALLOC();
}

- (id)copyWithZone:(NSZone *)zone
{
    UISceneConfiguration *c = [[[self class] allocWithZone:zone] initWithName:_name sessionRole:_role];
    if (c) {
        c->_sceneClass = _sceneClass;
        c->_delegateClass = _delegateClass;
    }
    return c;
}

@end

@implementation UISceneActivationRequestOptions {
    UIScene *_requestingScene;
}
@synthesize requestingScene = _requestingScene;
- (void)dealloc
{
    KUI_RELEASE(_requestingScene);
    KUI_SUPER_DEALLOC();
}
@end

@implementation UISceneSession {
    __unsafe_unretained UIScene *_scene;
    UISceneSessionRole _role;
    UISceneConfiguration *_configuration;
    NSString *_persistentIdentifier;
    NSUserActivity *_stateRestorationActivity;
    NSDictionary *_userInfo;
}

@synthesize scene = _scene;
@synthesize role = _role;
@synthesize configuration = _configuration;
@synthesize persistentIdentifier = _persistentIdentifier;
@synthesize stateRestorationActivity = _stateRestorationActivity;
@synthesize userInfo = _userInfo;

- (instancetype)initWithKidoRole:(UISceneSessionRole)role configuration:(UISceneConfiguration *)cfg
{
    self = [super init];
    if (self) {
        _role = KUI_COPY(role ?: @"UIWindowSceneSessionRoleApplication");
        _configuration = KUI_COPY(cfg ?: [UISceneConfiguration configurationWithName:@"Default" sessionRole:_role]);
        _persistentIdentifier = KUI_COPY([[NSUUID UUID] UUIDString]);
    }
    return self;
}

- (void)dealloc
{
    KUI_RELEASE(_role);
    KUI_RELEASE(_configuration);
    KUI_RELEASE(_persistentIdentifier);
    KUI_RELEASE(_stateRestorationActivity);
    KUI_RELEASE(_userInfo);
    KUI_SUPER_DEALLOC();
}

- (void)kidoSetScene:(UIScene *)scene { _scene = scene; }

@end

@implementation UIScene {
    UISceneSession *_session;
    id<UISceneDelegate> _delegate;
    UISceneActivationState _activationState;
    NSString *_title;
    NSString *_subtitle;
}

@synthesize session = _session;
@synthesize delegate = _delegate;
@synthesize activationState = _activationState;
@synthesize title = _title;
@synthesize subtitle = _subtitle;

- (instancetype)initWithSession:(UISceneSession *)session connectionOptions:(id)connectionOptions
{
    (void)connectionOptions;
    self = [super init];
    if (self) {
        _session = KUI_RETAIN(session);
        [_session kidoSetScene:self];
        _activationState = UISceneActivationStateForegroundActive;
    }
    return self;
}

- (void)dealloc
{
    [_session kidoSetScene:nil];
    KUI_RELEASE(_session);
    KUI_RELEASE(_delegate);
    KUI_RELEASE(_title);
    KUI_RELEASE(_subtitle);
    KUI_SUPER_DEALLOC();
}

- (void)kidoSetActivationState:(UISceneActivationState)state { _activationState = state; }
- (UIResponder *)nextResponder { return [UIApplication sharedApplication]; }

@end

@implementation UISceneSizeRestrictions {
    CGSize _minimumSize;
    CGSize _maximumSize;
    BOOL _allowsFullScreen;
}
@synthesize minimumSize = _minimumSize;
@synthesize maximumSize = _maximumSize;
@synthesize allowsFullScreen = _allowsFullScreen;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _minimumSize = CGSizeMake(320.0, 240.0);
        _maximumSize = CGSizeMake(4096.0, 4096.0);
        _allowsFullScreen = YES;
    }
    return self;
}
@end

@implementation UIWindowSceneGeometry {
    CGRect _systemFrame;
}
@synthesize systemFrame = _systemFrame;

- (instancetype)initWithKidoSystemFrame:(CGRect)frame
{
    self = [super init];
    if (self) _systemFrame = frame;
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    return [[[self class] allocWithZone:zone] initWithKidoSystemFrame:_systemFrame];
}
@end

@implementation UITitlebar {
    NSInteger _titleVisibility;
    id _toolbar;
    NSInteger _toolbarStyle;
    NSInteger _separatorStyle;
    __unsafe_unretained UIWindowScene *_windowScene;
}
@synthesize titleVisibility = _titleVisibility;
@synthesize toolbar = _toolbar;
@synthesize toolbarStyle = _toolbarStyle;
@synthesize separatorStyle = _separatorStyle;

- (void)dealloc
{
    _windowScene = nil;
    KUI_RELEASE(_toolbar);
    KUI_SUPER_DEALLOC();
}

- (void)kidoSetWindowScene:(UIWindowScene *)scene
{
    _windowScene = scene;
}

- (void)kuiNotifyWindows
{
    if (!_windowScene) return;
    NSArray *wins = [_windowScene windows];
    for (UIWindow *w in wins)
        [w kidoTitlebarDidChange];
}

- (void)setTitleVisibility:(NSInteger)titleVisibility
{
    _titleVisibility = titleVisibility;
    [self kuiNotifyWindows];
}

- (void)setToolbar:(id)toolbar
{
    if (_toolbar == toolbar) return;
    id r = KUI_RETAIN(toolbar);
    KUI_RELEASE(_toolbar);
    _toolbar = r;
    if (_toolbar && [_toolbar respondsToSelector:@selector(kidoPopulateFromDelegateIfNeeded)])
        ((void (*)(id, SEL))objc_msgSend)(_toolbar, @selector(kidoPopulateFromDelegateIfNeeded));
    [self kuiNotifyWindows];
}

- (void)setToolbarStyle:(NSInteger)toolbarStyle
{
    _toolbarStyle = toolbarStyle;
    [self kuiNotifyWindows];
}

@end

@implementation UIWindowScene {
    UIScreen *_screen;
    NSMutableArray *_windowRefs;
    __unsafe_unretained UIWindow *_keyWindow;
    UITraitCollection *_traitCollection;
    UITitlebar *_titlebar;
    UISceneSizeRestrictions *_sizeRestrictions;
}

@synthesize screen = _screen;
@synthesize keyWindow = _keyWindow;
@synthesize traitCollection = _traitCollection;
@synthesize sizeRestrictions = _sizeRestrictions;

- (nullable id)titlebar
{
    return _titlebar;
}

- (instancetype)initWithSession:(UISceneSession *)session connectionOptions:(id)connectionOptions
{
    self = [super initWithSession:session connectionOptions:connectionOptions];
    if (self) {
        _screen = KUI_RETAIN([UIScreen mainScreen]);
        _windowRefs = [[NSMutableArray alloc] init];
        _traitCollection = KUI_COPY([UITraitCollection currentTraitCollection]);
        _titlebar = [[UITitlebar alloc] init];
        [_titlebar kidoSetWindowScene:self];
        _sizeRestrictions = [[UISceneSizeRestrictions alloc] init];
    }
    return self;
}

- (void)dealloc
{
    [_titlebar kidoSetWindowScene:nil];
    NSArray *refs = KUI_COPY(_windowRefs);
    for (NSValue *v in refs) {
        UIWindow *w = KUI_BRIDGE_CAST(UIWindow *, [v pointerValue]);
        if (w)
            [w kidoClearWindowScene:self];
    }
    KUI_RELEASE(refs);
    KUI_RELEASE(_screen);
    KUI_RELEASE(_windowRefs);
    KUI_RELEASE(_traitCollection);
    KUI_RELEASE(_titlebar);
    KUI_RELEASE(_sizeRestrictions);
    KUI_SUPER_DEALLOC();
}

- (UIWindowSceneGeometry *)effectiveGeometry
{
    CGRect f = _keyWindow ? _keyWindow.frame : (_screen ? _screen.bounds : [UIScreen mainScreen].bounds);
    return KUI_AUTORELEASE([[UIWindowSceneGeometry alloc] initWithKidoSystemFrame:f]);
}

- (NSArray *)windows
{
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:_windowRefs.count];
    for (NSValue *v in _windowRefs) {
        UIWindow *w = KUI_BRIDGE_CAST(UIWindow *, [v pointerValue]);
        if (w) [out addObject:w];
    }
    return out;
}

- (void)kidoRegisterWindow:(UIWindow *)window
{
    if (!window) return;
    NSValue *ref = [NSValue valueWithPointer:KUI_BRIDGE_CAST(const void *, window)];
    if (![_windowRefs containsObject:ref])
        [_windowRefs addObject:ref];
}

- (void)kidoUnregisterWindow:(UIWindow *)window
{
    if (!window) return;
    if (_keyWindow == window) _keyWindow = nil;
    NSValue *ref = [NSValue valueWithPointer:KUI_BRIDGE_CAST(const void *, window)];
    [_windowRefs removeObject:ref];
}

- (void)kidoSetKeyWindow:(UIWindow *)window { _keyWindow = window; }

@end

/* --- UIWindow (Native Yozora Surface + CAIOSurfaceLayer Zero-Copy + Hardened SHM + Suisei IR) --- */

@implementation UIWindow {
    __unsafe_unretained UIWindowScene *_windowScene;
    UIScreen *_screen;
    UIViewController *_rootViewController;
    CGFloat _windowLevel;
    BOOL _keyWindow;
    __unsafe_unretained UIResponder *_firstResponder;
    __unsafe_unretained UIView *_touchTarget;
    BOOL _pointerDown;
    CGPoint _lastPointerLoc;

    /* Live Yozora + Subsurface + SHM + Suisei Compositor Integration */
    uint32_t _yzWinID;
    uint32_t _yzSurfID;
    uint32_t _yzSubWinID;
    uint32_t _yzSubSurfID;
    yz_rect_t _lastSubRect;
    BOOL _hasActiveSub;
    uint32_t _yzStyleMask;
    uint32_t _yzWinFlags;
    uint32_t _physW;
    uint32_t _physH;
    uint32_t _scale120;
    uint64_t _lastPresentedIOSurfGen;
    BOOL _lastPresentedWasToken;
    uint8_t _lastPresentedToken[16];
    BOOL _needsComposite;
    uint32_t _lastSwW;
    uint32_t _lastSwH;
    NSUInteger _swRenderCount;
    yz_shm_surf_writer_t _shmWriter[kUiBackBufCount];
    uint32_t _shmFmt[kUiBackBufCount];
    uint32_t _shmSlot;
    yz_shm_surf_writer_t _subShmWriter[kUiBackBufCount];
    uint32_t _subShmFmt[kUiBackBufCount];
    uint32_t _subShmSlot;
    id _suiseiDoc;
    uint64_t _lastPushedRev;
    NSMutableDictionary *_semToView;
}

@synthesize windowScene = _windowScene;
@synthesize screen = _screen;
@synthesize windowLevel = _windowLevel;
@synthesize keyWindow = _keyWindow;
@synthesize kidoFirstResponder = _firstResponder;

- (void)kuiCommonWindowInitWithScreen:(UIScreen *)screen
{
    UIScreen *scr = screen ?: [UIScreen mainScreen];
    _screen = KUI_RETAIN(scr);
    double sc = kui_clamp_d((double)_screen.scale, 0.25, 8.0, 2.0);
    self.contentScaleFactor = (CGFloat)sc;
    _scale120 = (uint32_t)llround(sc * (double)YZ_SCALE_BASE);
    if (_scale120 == 0u) _scale120 = YZ_SCALE_2X;
    _needsComposite = YES;
    _semToView = [[NSMutableDictionary alloc] init];
    self.backgroundColor = [UIColor systemBackgroundColor];
    [[UIApplication sharedApplication] kidoRegisterWindow:self];
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        [self kuiCommonWindowInitWithScreen:nil];
    }
    return self;
}

- (instancetype)initWithWindowScene:(UIWindowScene *)windowScene
{
    UIScreen *scr = (windowScene && windowScene.screen) ? windowScene.screen : [UIScreen mainScreen];
    CGRect sb = scr ? scr.bounds : CGRectMake(0.0, 0.0, 1280.0, 720.0);
    CGFloat ww = (CGFloat)kui_clamp_d((double)sb.size.width - 80.0, 480.0, 1120.0, 960.0);
    CGFloat wh = (CGFloat)kui_clamp_d((double)sb.size.height - 96.0, 320.0, 620.0, 580.0);
    CGFloat wx = fmax(24.0, floor((sb.size.width - ww) * 0.5));
    CGFloat wy = fmax(34.0, floor(28.0 + (sb.size.height - 28.0 - wh) * 0.5));
    CGRect bounds = CGRectMake(wx, wy, ww, wh);
    self = [super initWithFrame:bounds];
    if (self) {
        [self kuiCommonWindowInitWithScreen:scr];
        self.windowScene = windowScene;
    }
    return self;
}

- (void)dealloc
{
    [[UIApplication sharedApplication] kidoUnregisterWindow:self];
    [_windowScene kidoUnregisterWindow:self];
    _windowScene = nil;
    _touchTarget = nil;
    _firstResponder = nil;
    [self kuiTeardownYozoraSurface];
    for (uint32_t i = 0u; i < kUiBackBufCount; i++) {
        yz_shm_writer_destroy(&_shmWriter[i]);
        yz_shm_writer_destroy(&_subShmWriter[i]);
    }
    if (_rootViewController && _rootViewController.isViewLoaded && _rootViewController.view.superview == self)
        [_rootViewController.view removeFromSuperview];
    UIViewController *oldRoot = _rootViewController;
    UIScreen *oldScreen = _screen;
    id oldDoc = _suiseiDoc;
    NSMutableDictionary *oldSem = _semToView;
    _rootViewController = nil;
    _screen = nil;
    _suiseiDoc = nil;
    _semToView = nil;
    KUI_RELEASE(oldRoot);
    KUI_RELEASE(oldScreen);
    KUI_RELEASE(oldDoc);
    KUI_RELEASE(oldSem);
    KUI_SUPER_DEALLOC();
}

- (UIWindow *)window { return self; }
- (UIResponder *)nextResponder { return _windowScene ?: (UIResponder *)[UIApplication sharedApplication]; }

- (void)setWindowScene:(UIWindowScene *)windowScene
{
    if (_windowScene == windowScene) return;
    [_windowScene kidoUnregisterWindow:self];
    _windowScene = windowScene;
    [_windowScene kidoRegisterWindow:self];
    [self kidoTitlebarDidChange];
}

- (UIViewController *)rootViewController { return _rootViewController; }

- (void)setRootViewController:(UIViewController *)rootViewController
{
    if (_rootViewController == rootViewController) return;
    UIViewController *old = _rootViewController;
    if (old && old.isViewLoaded && old.view.superview == self) {
        [old viewWillDisappear:NO];
        [old.view removeFromSuperview];
        [old viewDidDisappear:NO];
    }
    _rootViewController = KUI_RETAIN(rootViewController);
    KUI_RELEASE(old);

    if (_rootViewController) {
        UIView *rv = _rootViewController.view;
        [_rootViewController viewWillAppear:NO];
        rv.frame = self.bounds;
        rv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:rv];
        [rv layoutIfNeeded];
        [_rootViewController viewDidAppear:NO];
        if (!_firstResponder && [rv canBecomeFirstResponder])
            [rv becomeFirstResponder];
    }
}

- (void)kidoSetFirstResponder:(UIResponder *)responder
{
    _firstResponder = responder;
    [[UIMenuSystem mainSystem] setNeedsRebuild];
    [self kidoSyncMenusToYozora];
}

- (void)kidoClearFirstResponderIfMatches:(UIResponder *)responder
{
    if (_firstResponder == responder)
        _firstResponder = nil;
}

- (void)kidoViewWillDetach:(UIView *)view
{
    if (!view) return;
    if (_touchTarget == view) {
        _touchTarget = nil;
        _pointerDown = NO;
    }
    if (_firstResponder == view)
        _firstResponder = nil;
    if (_semToView.count > 0u) {
        NSMutableArray *dead = [NSMutableArray array];
        const void *vp = KUI_BRIDGE_CAST(const void *, view);
        for (id key in _semToView) {
            NSValue *entry = _semToView[key];
            if ([entry isKindOfClass:[NSValue class]] && [entry pointerValue] == vp)
                [dead addObject:key];
        }
        for (id key in dead)
            [_semToView removeObjectForKey:key];
    }
    _needsComposite = YES;
}

- (void)kidoClearWindowScene:(UIWindowScene *)scene
{
    if (_windowScene == scene)
        _windowScene = nil;
}

- (void)kidoMarkNeedsComposite { _needsComposite = YES; }
- (BOOL)kidoNeedsComposite { return _needsComposite; }
- (NSUInteger)kidoSoftwareRenderCount { return _swRenderCount; }

- (uint32_t)kidoYozoraWindowID { return _yzWinID; }
- (uint32_t)kidoSubsurfaceWindowID { return _yzSubWinID; }

- (BOOL)kuiWantsFullContentStyle
{
    UITitlebar *tb = _windowScene ? (UITitlebar *)_windowScene.titlebar : nil;
    if (!tb) return NO;
    return (tb.titleVisibility == 1 || tb.toolbar != nil || tb.toolbarStyle != 0);
}

- (CGFloat)kuiDesiredSafeAreaTop
{
    UITitlebar *tb = _windowScene ? (UITitlebar *)_windowScene.titlebar : nil;
    if (!tb) return 0.0;
    if (tb.toolbar != nil)
        return 52.0;
    if (tb.titleVisibility == 1 || tb.toolbarStyle != 0)
        return 28.0;
    return 0.0;
}

- (yz_win_config_t)kuiBuildWindowConfig
{
    CGRect f = self.frame;
    double rw = kui_clamp_d((double)f.size.width, 64.0, (double)YZ_SHM_MAX_DIM, 960.0);
    double rh = kui_clamp_d((double)f.size.height, 64.0, (double)YZ_SHM_MAX_DIM, 640.0);
    BOOL fullContent = [self kuiWantsFullContentStyle];

    yz_win_config_t cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.role = YZ_WIN_NORMAL;
    cfg.style_mask = YZ_STYLE_TITLED | YZ_STYLE_CLOSABLE | YZ_STYLE_MINIATURIZE | YZ_STYLE_RESIZABLE;
    if (fullContent)
        cfg.style_mask |= YZ_STYLE_FULL_CONTENT;
    cfg.flags = _hasActiveSub ? YZ_WIN_FLAG_TRANSPARENT : 0u;
    cfg.surface_id = _yzSurfID;
    CGRect sb = [UIScreen mainScreen].bounds;
    int32_t wx = kui_clamp_i32((double)f.origin.x, 40.0);
    int32_t wy = kui_clamp_i32((double)f.origin.y, 36.0);
    if (f.origin.x <= 1.0 && f.origin.y <= 1.0 && sb.size.width > rw + 32.0 && sb.size.height > rh + 48.0) {
        wx = (int32_t)llround((sb.size.width - rw) * 0.5);
        wy = (int32_t)llround(28.0 + (sb.size.height - 28.0 - rh) * 0.5);
    }
    if (wy < 28) wy = 32;
    cfg.logical_bounds.x = wx;
    cfg.logical_bounds.y = wy;
    cfg.logical_bounds.w = (int32_t)rw;
    cfg.logical_bounds.h = fullContent ? (int32_t)rh : ((int32_t)rh + 28);
    cfg.safe_insets.top = (int32_t)llround([self kuiDesiredSafeAreaTop]);
    cfg.scale_120 = _scale120;
    cfg.phys_w = yz_scale_phys((uint32_t)rw, _scale120);
    cfg.phys_h = yz_scale_phys((uint32_t)rh, _scale120);
    return cfg;
}

- (void)kuiSyncMainWindowConfigWithClient:(id)cli
{
    if (!cli || _yzWinID == 0u) return;
    yz_win_config_t cfg = [self kuiBuildWindowConfig];
    if (cfg.style_mask == _yzStyleMask && cfg.flags == _yzWinFlags)
        return;
    SEL updSel = @selector(updateWindowConfig:forWindow:);
    if ([cli respondsToSelector:updSel]) {
        ((BOOL (*)(id, SEL, yz_win_config_t, uint32_t))objc_msgSend)(cli, updSel, cfg, _yzWinID);
        _yzStyleMask = cfg.style_mask;
        _yzWinFlags = cfg.flags;
    }
}

- (void)kidoTitlebarDidChange
{
    CGFloat topSa = [self kuiDesiredSafeAreaTop];
    UIEdgeInsets curSa = self.safeAreaInsets;
    if (fabs((double)(curSa.top - topSa)) > 0.5) {
        curSa.top = topSa;
        [self kidoSetSafeAreaInsets:curSa];
    }
    if (_yzWinID == 0u) return;
    id cli = [[UIApplication sharedApplication] kidoYozoraClient];
    [self kuiSyncMainWindowConfigWithClient:cli];
    _needsComposite = YES;
}

- (void)kuiEnsureYozoraWindow
{
    if (_yzWinID != 0u) return;
    UIApplication *app = [UIApplication sharedApplication];
    [app kidoEnsureYozoraConnected];
    id cli = [app kidoYozoraClient];
    if (!cli) return;

    SEL createSurfSel = @selector(createSurface);
    SEL createWinSel = @selector(createWindowWithConfig:);
    if (![cli respondsToSelector:createSurfSel] || ![cli respondsToSelector:createWinSel])
        return;

    _yzSurfID = ((uint32_t (*)(id, SEL))objc_msgSend)(cli, createSurfSel);
    if (_yzSurfID == 0u) return;

    double sc = kui_clamp_d((double)self.contentScaleFactor, 0.25, 8.0, 2.0);
    _scale120 = (uint32_t)llround(sc * (double)YZ_SCALE_BASE);
    if (_scale120 == 0u) _scale120 = YZ_SCALE_2X;

    yz_win_config_t cfg = [self kuiBuildWindowConfig];
    _yzWinID = ((uint32_t (*)(id, SEL, yz_win_config_t))objc_msgSend)(cli, createWinSel, cfg);
    if (_yzWinID != 0u) {
        _yzStyleMask = cfg.style_mask;
        _yzWinFlags = cfg.flags;
        CGFloat topSa = [self kuiDesiredSafeAreaTop];
        if (topSa > 0.0) {
            UIEdgeInsets curSa = self.safeAreaInsets;
            if (curSa.top < topSa) {
                curSa.top = topSa;
                [self kidoSetSafeAreaInsets:curSa];
            }
        }
        NSString *title = _windowScene.title ?: _rootViewController.title ?: [[NSProcessInfo processInfo] processName] ?: @"Window";
        SEL titleSel = @selector(setWindowTitle:forWindow:);
        if ([cli respondsToSelector:titleSel])
            ((BOOL (*)(id, SEL, NSString *, uint32_t))objc_msgSend)(cli, titleSel, title, _yzWinID);
        [self kidoSyncMenusToYozora];
    } else {
        SEL destroySurf = @selector(destroySurface:);
        if ([cli respondsToSelector:destroySurf])
            ((BOOL (*)(id, SEL, uint32_t))objc_msgSend)(cli, destroySurf, _yzSurfID);
        _yzSurfID = 0u;
    }
}

- (void)kuiTeardownSubsurfaceWithClient:(id)cli
{
    if (_yzSubWinID == 0u && _yzSubSurfID == 0u && !_hasActiveSub)
        return;
    if (cli) {
        SEL destroyWin = @selector(destroyWindow:);
        SEL destroySurf = @selector(destroySurface:);
        if (_yzSubWinID != 0u && [cli respondsToSelector:destroyWin])
            ((BOOL (*)(id, SEL, uint32_t))objc_msgSend)(cli, destroyWin, _yzSubWinID);
        if (_yzSubSurfID != 0u && [cli respondsToSelector:destroySurf])
            ((BOOL (*)(id, SEL, uint32_t))objc_msgSend)(cli, destroySurf, _yzSubSurfID);
    }
    _yzSubWinID = 0u;
    _yzSubSurfID = 0u;
    _hasActiveSub = NO;
    _lastPresentedIOSurfGen = 0ULL;
    _lastPresentedWasToken = NO;
    memset(_lastPresentedToken, 0, sizeof(_lastPresentedToken));
    memset(&_lastSubRect, 0, sizeof(_lastSubRect));
}

- (void)kuiTeardownYozoraSurface
{
    if (_yzWinID == 0u && _yzSurfID == 0u && _yzSubWinID == 0u && _yzSubSurfID == 0u) return;
    id cli = [[UIApplication sharedApplication] kidoYozoraClient];
    [self kuiTeardownSubsurfaceWithClient:cli];
    if (cli) {
        SEL destroyWin = @selector(destroyWindow:);
        SEL destroySurf = @selector(destroySurface:);
        if (_yzWinID != 0u && [cli respondsToSelector:destroyWin])
            ((BOOL (*)(id, SEL, uint32_t))objc_msgSend)(cli, destroyWin, _yzWinID);
        if (_yzSurfID != 0u && [cli respondsToSelector:destroySurf])
            ((BOOL (*)(id, SEL, uint32_t))objc_msgSend)(cli, destroySurf, _yzSurfID);
    }
    _yzWinID = 0u;
    _yzSurfID = 0u;
    _yzStyleMask = 0u;
    _yzWinFlags = 0u;
}

- (void)makeKeyWindow
{
    [[UIApplication sharedApplication] kidoSetKeyWindow:self];
    [_windowScene kidoSetKeyWindow:self];
    if (!_keyWindow) {
        _keyWindow = YES;
        [self becomeKeyWindow];
        [[NSNotificationCenter defaultCenter] postNotificationName:UIWindowDidBecomeKeyNotification object:self];
    }
}

- (void)makeKeyAndVisible
{
    self.hidden = NO;
    [self makeKeyWindow];
    [self kuiEnsureYozoraWindow];
    [self layoutIfNeeded];
    [self kidoCompositeIfNeeded];
}

- (void)becomeKeyWindow {}
- (void)resignKeyWindow { _keyWindow = NO; }

- (void)kidoSyncMenusToYozora
{
    if (_yzWinID == 0u) return;
    id cli = [[UIApplication sharedApplication] kidoYozoraClient];
    if (cli)
        [[UIMenuSystem mainSystem] kidoSyncToYozoraClient:cli windowID:_yzWinID];
}

- (void)kuiSyncSuiseiTreeToClient:(id)cli
{
    if (!cli || _yzWinID == 0u) return;
    Class docCls = NSClassFromString(@"SuiseiDocument");
    if (!docCls) return;
    if (!_suiseiDoc) {
        NSString *appID = [[NSProcessInfo processInfo] processName] ?: @"catalyst";
        _suiseiDoc = [[docCls alloc] initWithAppID:appID windowID:_yzWinID];
    }
    if (!_suiseiDoc) return;

    NSSet *prevSemIDs = [NSSet setWithArray:[_semToView allKeys]];
    [_semToView removeAllObjects];
    CGRect wb = self.bounds;
    suisei_rect_t wr = { 0, 0, kui_clamp_i32((double)wb.size.width, 0.0), kui_clamp_i32((double)wb.size.height, 0.0) };
    NSString *title = _windowScene.title ?: _rootViewController.title ?: @"Window";
    uint64_t rootSem = [(SuiseiDocument *)_suiseiDoc upsertNodeWithParent:0ULL
                                                                     role:SUISEI_ROLE_WINDOW
                                                               identifier:self.accessibilityIdentifier
                                                                    label:title
                                                                    value:nil
                                                                      key:nil
                                                                   states:SUISEI_ST_READY
                                                                  actions:SUISEI_ACT_FOCUS
                                                                   bounds:wr];
    [self kuiExportView:self parentSem:rootSem depth:0u];
    for (NSNumber *oldKey in prevSemIDs) {
        if (!_semToView[oldKey]) {
            uint64_t deadID = [oldKey unsignedLongLongValue];
            if (deadID != rootSem)
                [(SuiseiDocument *)_suiseiDoc removeNode:deadID];
        }
    }
    SuiseiDiff *diff = [(SuiseiDocument *)_suiseiDoc commitRevision];
    if (diff && diff.ops.count > 0u) {
        SuiseiDiff *sendDiff = [(SuiseiDocument *)_suiseiDoc diffSinceRev:_lastPushedRev];
        SEL pushSel = @selector(pushSemanticDiff:);
        if (sendDiff && sendDiff.ops.count > 0u && [cli respondsToSelector:pushSel]) {
            if (((BOOL (*)(id, SEL, SuiseiDiff *))objc_msgSend)(cli, pushSel, sendDiff))
                _lastPushedRev = [(SuiseiDocument *)_suiseiDoc rev];
        }
    }
}

- (void)kuiExportView:(UIView *)view parentSem:(uint64_t)parentSem depth:(uint32_t)depth
{
    if (!view || depth >= kUiMaxTreeDepth) return;
    for (UIView *sv in view.subviews) {
        if (sv.isHidden) continue;
        suisei_role_t role = SUISEI_ROLE_UNKNOWN;
        NSString *label = sv.accessibilityLabel;
        NSString *val = nil;
        uint32_t acts = 0u;
        if ([sv isKindOfClass:[UIButton class]]) {
            role = SUISEI_ROLE_BUTTON;
            label = label ?: [(UIButton *)sv titleForState:UIControlStateNormal] ?: @"Button";
            acts = SUISEI_ACT_PRESS | SUISEI_ACT_FOCUS;
        } else if ([sv isKindOfClass:[UITextField class]]) {
            role = SUISEI_ROLE_TEXT_FIELD;
            label = label ?: [(UITextField *)sv placeholder] ?: @"TextField";
            val = [(UITextField *)sv text];
            acts = SUISEI_ACT_SET_VALUE | SUISEI_ACT_FOCUS;
        } else if ([sv isKindOfClass:[UILabel class]]) {
            role = SUISEI_ROLE_LABEL;
            label = label ?: [(UILabel *)sv text];
        } else if ([sv.layer isKindOfClass:[CAIOSurfaceLayer class]]) {
            role = SUISEI_ROLE_CANVAS;
            label = label ?: @"Surface";
            acts = SUISEI_ACT_FOCUS;
        }
        uint64_t nextParent = parentSem;
        if (role != SUISEI_ROLE_UNKNOWN) {
            CGRect r = [sv convertRect:sv.bounds toView:self];
            suisei_rect_t sr = { kui_clamp_i32((double)r.origin.x, 0.0),
                                 kui_clamp_i32((double)r.origin.y, 0.0),
                                 kui_clamp_i32((double)r.size.width, 0.0),
                                 kui_clamp_i32((double)r.size.height, 0.0) };
            uint32_t st = SUISEI_ST_READY;
            if (_firstResponder == sv) st |= SUISEI_ST_FOCUSED;
            nextParent = [(SuiseiDocument *)_suiseiDoc upsertNodeWithParent:parentSem
                                                                       role:role
                                                                 identifier:sv.accessibilityIdentifier
                                                                      label:label
                                                                      value:val
                                                                        key:nil
                                                                     states:st
                                                                    actions:acts
                                                                     bounds:sr];
            _semToView[@(nextParent)] = [NSValue valueWithPointer:KUI_BRIDGE_CAST(const void *, sv)];
        }
        [self kuiExportView:sv parentSem:nextParent depth:depth + 1u];
    }
}

- (void)kidoCompositeWithClient:(id)cli surfaceID:(uint32_t)surfID
{
    [self layoutIfNeeded];
    if (!cli || surfID == 0u) return;

    SEL attachSel = @selector(attachSurface:token:width:height:pixelFormat:bytesPerRow:scale120:acquireEvent:acquireValue:releaseEvent:releaseValue:);
    SEL commitSel = @selector(commitSurface:);
    if (![cli respondsToSelector:attachSel] || ![cli respondsToSelector:commitSel]) return;

    BOOL canSubsurface = (_yzWinID != 0u &&
                          [cli respondsToSelector:@selector(createSurface)] &&
                          [cli respondsToSelector:@selector(createWindowWithConfig:)] &&
                          [cli respondsToSelector:@selector(updateWindowConfig:forWindow:)]);

    /* Pass 1 (GPU subsurface): Zero-copy 128-bit VirtioMetal IOSurface from embedded CAIOSurfaceLayer.
     * In multi-layer subsurface mode (live Yozora/Minato), bind the GPU IOSurface to a
     * hit-transparent child subsurface at the layer's exact window-space frame AND continue
     * to Pass 2 so the full UIView/SwiftUI UI chrome (sidebar, glass toolbar, overlays)
     * renders cleanly at 2.0x Retina with a transparent alpha cutout over the subsurface. */
    CAIOSurfaceLayer *surfLayer = [self kidoFindIOSurfaceLayer];
    BOOL subActiveThisPass = NO;
    if (surfLayer) {
        KUI_HOLD_LOCAL(holdLayer, surfLayer);
        BOOL didDisplay = [surfLayer needsDisplay];
        if (didDisplay)
            [surfLayer displayIfNeeded];
        KidoCAIOSurfaceState st;
        memset(&st, 0, sizeof(st));
        [surfLayer kidoCopyIOSurfaceState:&st];
        if (st.surface && st.width > 0u && st.height > 0u) {
            uint32_t fmt = st.pixelFormat ? st.pixelFormat : kUiFourccBGRA;
            uint64_t minBpr = (uint64_t)st.width * 4ULL;
            uint32_t bpr = st.bytesPerRow ? st.bytesPerRow
                                          : (minBpr <= (uint64_t)UINT32_MAX ? (uint32_t)minBpr : 0u);
            uint32_t targetSurfID = surfID;
            BOOL skipPresent = NO;

            if (canSubsurface) {
                CGRect wb = self.bounds;
                CGRect sr = [surfLayer convertRect:surfLayer.bounds toLayer:self.layer];
                BOOL validRects = isfinite((double)wb.origin.x) && isfinite((double)wb.origin.y) &&
                                  isfinite((double)wb.size.width) && isfinite((double)wb.size.height) &&
                                  isfinite((double)sr.origin.x) && isfinite((double)sr.origin.y) &&
                                  isfinite((double)sr.size.width) && isfinite((double)sr.size.height) &&
                                  (wb.size.width > 0.0) && (wb.size.height > 0.0) &&
                                  (sr.size.width > 0.0) && (sr.size.height > 0.0);
                double ix0 = validRects ? fmax((double)sr.origin.x, (double)wb.origin.x) : 0.0;
                double iy0 = validRects ? fmax((double)sr.origin.y, (double)wb.origin.y) : 0.0;
                double ix1 = validRects ? fmin((double)(sr.origin.x + sr.size.width),
                                               (double)(wb.origin.x + wb.size.width)) : 0.0;
                double iy1 = validRects ? fmin((double)(sr.origin.y + sr.size.height),
                                               (double)(wb.origin.y + wb.size.height)) : 0.0;
                double iw = ix1 - ix0;
                double ih = iy1 - iy0;
                if (!validRects || !(iw >= 1.0) || !(ih >= 1.0)) {
                    skipPresent = YES;
                } else {
                    yz_rect_t subRect = {
                        (int32_t)llround(ix0 - (double)wb.origin.x),
                        (int32_t)llround(iy0 - (double)wb.origin.y),
                        (int32_t)llround(iw),
                        (int32_t)llround(ih)
                    };
                    if (subRect.w < 1) subRect.w = 1;
                    if (subRect.h < 1) subRect.h = 1;

                    yz_win_config_t scfg;
                    memset(&scfg, 0, sizeof(scfg));
                    scfg.role = YZ_WIN_NORMAL;
                    scfg.style_mask = YZ_STYLE_BORDERLESS;
                    scfg.flags = YZ_WIN_FLAG_NO_SHADOW | YZ_WIN_FLAG_SUBSURFACE;
                    scfg.parent_win_id = _yzWinID;
                    scfg.logical_bounds = subRect;
                    scfg.scale_120 = _scale120;
                    scfg.phys_w = st.width;
                    scfg.phys_h = st.height;

                    if (_yzSubSurfID == 0u)
                        _yzSubSurfID = ((uint32_t (*)(id, SEL))objc_msgSend)(cli, @selector(createSurface));
                    scfg.surface_id = _yzSubSurfID;
                    if (_yzSubSurfID != 0u && _yzSubWinID == 0u) {
                        _yzSubWinID = ((uint32_t (*)(id, SEL, yz_win_config_t))objc_msgSend)(
                            cli, @selector(createWindowWithConfig:), scfg);
                        if (_yzSubWinID != 0u) {
                            _lastSubRect = subRect;
                            _needsComposite = YES;
                        } else {
                            SEL destroySurf = @selector(destroySurface:);
                            if ([cli respondsToSelector:destroySurf])
                                ((BOOL (*)(id, SEL, uint32_t))objc_msgSend)(cli, destroySurf, _yzSubSurfID);
                            _yzSubSurfID = 0u;
                        }
                    } else if (_yzSubWinID != 0u &&
                               (subRect.x != _lastSubRect.x || subRect.y != _lastSubRect.y ||
                                subRect.w != _lastSubRect.w || subRect.h != _lastSubRect.h)) {
                        ((BOOL (*)(id, SEL, yz_win_config_t, uint32_t))objc_msgSend)(
                            cli, @selector(updateWindowConfig:forWindow:), scfg, _yzSubWinID);
                        _lastSubRect = subRect;
                        _needsComposite = YES;
                    }
                    if (_yzSubWinID != 0u && _yzSubSurfID != 0u) {
                        targetSurfID = _yzSubSurfID;
                        subActiveThisPass = YES;
                        if (!_hasActiveSub) {
                            _hasActiveSub = YES;
                            _needsComposite = YES;
                            [self kuiSyncMainWindowConfigWithClient:cli];
                        }
                    } else {
                        skipPresent = YES;
                    }
                }
            }

            if (skipPresent) {
                KidoCAIOSurfaceStateRelease(&st);
                KUI_DROP_LOCAL(holdLayer);
            } else if (st.hasToken) {
                BOOL tokenChanged = (!_lastPresentedWasToken ||
                                     st.surfaceGen != _lastPresentedIOSurfGen ||
                                     memcmp(st.token, _lastPresentedToken, 16u) != 0);
                if (tokenChanged && (uint64_t)bpr >= minBpr) {
                    _lastPresentedIOSurfGen = st.surfaceGen;
                    _lastPresentedWasToken = YES;
                    memcpy(_lastPresentedToken, st.token, 16u);
                    ((BOOL (*)(id, SEL, uint32_t, const uint8_t *, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint64_t, uint64_t, uint64_t, uint64_t))objc_msgSend)(
                        cli, attachSel, targetSurfID, st.token, st.width, st.height, fmt, bpr,
                        _scale120, 0ULL, 0ULL, 0ULL, 0ULL);
                    ((BOOL (*)(id, SEL, uint32_t))objc_msgSend)(cli, commitSel, targetSurfID);
                    if (!subActiveThisPass)
                        [self kuiSyncSuiseiTreeToClient:cli];
                } else if (_lastPresentedWasToken && (didDisplay || [surfLayer needsDisplay] || (!subActiveThisPass && _needsComposite))) {
                    ((BOOL (*)(id, SEL, uint32_t))objc_msgSend)(cli, commitSel, targetSurfID);
                }
                KidoCAIOSurfaceStateRelease(&st);
                KUI_DROP_LOCAL(holdLayer);
                if (!subActiveThisPass) {
                    _needsComposite = NO;
                    return;
                }
            } else {
                /* Hardened SHM fallback when KMTL_FEAT_IOSURFACE == 0: lock, publish, unlock. */
                const kui_iosurf_vtable_t *ios = kui_iosurf();
                if (ios->getBaseFn && st.surfaceGen != _lastPresentedIOSurfGen &&
                    st.width <= YZ_SHM_MAX_DIM && st.height <= YZ_SHM_MAX_DIM &&
                    (uint64_t)bpr >= minBpr) {
                    int32_t lockRc = ios->lockFn ? ios->lockFn(st.surface, kUiIoSurfLockRO, NULL) : 0;
                    if (lockRc == 0) {
                        void *base = ios->getBaseFn(st.surface);
                        yz_shm_surf_writer_t *writers = subActiveThisPass ? _subShmWriter : _shmWriter;
                        uint32_t *fmts = subActiveThisPass ? _subShmFmt : _shmFmt;
                        uint32_t *slotPtr = subActiveThisPass ? &_subShmSlot : &_shmSlot;
                        uint32_t slot = (*slotPtr) % kUiBackBufCount;
                        BOOL published = NO;
                        if (base) {
                            (*slotPtr)++;
                            if (!writers[slot].active ||
                                writers[slot].width != st.width ||
                                writers[slot].height != st.height ||
                                writers[slot].bytes_per_row != bpr ||
                                fmts[slot] != fmt) {
                                yz_shm_writer_destroy(&writers[slot]);
                                fmts[slot] = 0u;
                                if (yz_shm_writer_create(&writers[slot], st.width, st.height, bpr, fmt))
                                    fmts[slot] = fmt;
                            }
                            if (writers[slot].active) {
                                yz_shm_writer_publish(&writers[slot], base, bpr);
                                published = YES;
                            }
                        }
                        if (ios->unlockFn)
                            ios->unlockFn(st.surface, kUiIoSurfLockRO, NULL);
                        if (published) {
                            _lastPresentedIOSurfGen = st.surfaceGen;
                            _lastPresentedWasToken = NO;
                            memset(_lastPresentedToken, 0, sizeof(_lastPresentedToken));
                            ((BOOL (*)(id, SEL, uint32_t, const uint8_t *, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint64_t, uint64_t, uint64_t, uint64_t))objc_msgSend)(
                                cli, attachSel, targetSurfID, writers[slot].token, st.width, st.height,
                                fmt, writers[slot].bytes_per_row, _scale120, 0ULL, 0ULL, 0ULL, 0ULL);
                            ((BOOL (*)(id, SEL, uint32_t))objc_msgSend)(cli, commitSel, targetSurfID);
                            if (!subActiveThisPass)
                                [self kuiSyncSuiseiTreeToClient:cli];
                        }
                    }
                }
                KidoCAIOSurfaceStateRelease(&st);
                KUI_DROP_LOCAL(holdLayer);
                if (!subActiveThisPass) {
                    _needsComposite = NO;
                    return;
                }
            }
        } else {
            KidoCAIOSurfaceStateRelease(&st);
            KUI_DROP_LOCAL(holdLayer);
        }
    }

    if (!subActiveThisPass && (_hasActiveSub || _yzSubWinID != 0u || _yzSubSurfID != 0u)) {
        [self kuiTeardownSubsurfaceWithClient:cli];
        [self kuiSyncMainWindowConfigWithClient:cli];
        _needsComposite = YES;
    }

    /* Pass 2 (software chrome): CoreGraphics UIView hierarchy composited into hardened SHM writer (dirty-tracked). */
    const kido_ui_cg_vtable_t *cg = kui_cg();
    if (cg->createDeviceRGB && cg->createBitmapCtx && cg->bitmapGetData && cg->releaseContext && cg->releaseColorSpace) {
        CGRect b = self.bounds;
        double lw = kui_clamp_d((double)b.size.width, 1.0, (double)YZ_SHM_MAX_DIM, 1.0);
        double lh = kui_clamp_d((double)b.size.height, 1.0, (double)YZ_SHM_MAX_DIM, 1.0);
        uint32_t pw = yz_scale_phys((uint32_t)lw, _scale120);
        uint32_t ph = yz_scale_phys((uint32_t)lh, _scale120);
        if (pw == 0u) pw = 1u;
        if (ph == 0u) ph = 1u;
        if (pw > YZ_SHM_MAX_DIM) pw = YZ_SHM_MAX_DIM;
        if (ph > YZ_SHM_MAX_DIM) ph = YZ_SHM_MAX_DIM;
        if (!_needsComposite && pw == _lastSwW && ph == _lastSwH)
            return;
        _needsComposite = NO;
        _lastSwW = pw;
        _lastSwH = ph;
        uint32_t bpr = pw * 4u;
        if ((uint64_t)bpr * (uint64_t)ph <= (uint64_t)(YZ_SHM_MAX_BYTES - sizeof(yz_shm_surf_hdr_t))) {
            uint32_t slot = _shmSlot % kUiBackBufCount;
            _shmSlot++;
            if (!_shmWriter[slot].active ||
                _shmWriter[slot].width != pw ||
                _shmWriter[slot].height != ph ||
                _shmWriter[slot].bytes_per_row != bpr ||
                _shmFmt[slot] != kUiFourccBGRA) {
                yz_shm_writer_destroy(&_shmWriter[slot]);
                _shmFmt[slot] = 0u;
                if (yz_shm_writer_create(&_shmWriter[slot], pw, ph, bpr, kUiFourccBGRA))
                    _shmFmt[slot] = kUiFourccBGRA;
            }
            if (_shmWriter[slot].active) {
                CGColorSpaceRef cs = cg->createDeviceRGB();
                uint32_t binfo = 0x2002u; /* kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst */
                CGContextRef ctx = cs ? cg->createBitmapCtx(NULL, pw, ph, 8u, bpr, cs, binfo) : NULL;
                if (cs) cg->releaseColorSpace(cs);
                if (ctx) {
                    CGFloat sc = (CGFloat)_scale120 / (CGFloat)YZ_SCALE_BASE;
                    if (sc > 0.0 && cg->ctxTranslateCTM && cg->ctxScaleCTM) {
                        cg->ctxTranslateCTM(ctx, 0.0, (CGFloat)ph);
                        cg->ctxScaleCTM(ctx, sc, -sc);
                    }
                    [self kidoRenderIntoCGContext:ctx];
                    void *px = cg->bitmapGetData(ctx);
                    if (px) {
                        yz_shm_writer_publish(&_shmWriter[slot], px, bpr);
                        if (!subActiveThisPass) {
                            _lastPresentedWasToken = NO;
                            memset(_lastPresentedToken, 0, sizeof(_lastPresentedToken));
                        }
                        _swRenderCount++;
                        ((BOOL (*)(id, SEL, uint32_t, const uint8_t *, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint64_t, uint64_t, uint64_t, uint64_t))objc_msgSend)(
                            cli, attachSel, surfID, _shmWriter[slot].token, pw, ph,
                            kUiFourccBGRA, _shmWriter[slot].bytes_per_row, _scale120, 0ULL, 0ULL, 0ULL, 0ULL);
                        ((BOOL (*)(id, SEL, uint32_t))objc_msgSend)(cli, commitSel, surfID);
                    }
                    cg->releaseContext(ctx);
                }
            }
        }
    }
    [self kuiSyncSuiseiTreeToClient:cli];
}

- (void)kidoCompositeIfNeeded
{
    id cli = [[UIApplication sharedApplication] kidoYozoraClient];
    if (!cli || _yzWinID == 0u || _yzSurfID == 0u) return;
    [self kidoCompositeWithClient:cli surfaceID:_yzSurfID];
}

- (void)sendEvent:(UIEvent *)event
{
    if (!event) return;
    NSSet *touches = event.allTouches;
    UITouch *t = [touches anyObject];
    if (!t) return;
    UIView *target = t.view ?: self;
    NSArray *grs = target.gestureRecognizers;
    switch (t.phase) {
    case UITouchPhaseBegan:
        for (UIGestureRecognizer *gr in grs) [gr touchesBegan:touches withEvent:event];
        [target touchesBegan:touches withEvent:event];
        break;
    case UITouchPhaseMoved:
        for (UIGestureRecognizer *gr in grs) [gr touchesMoved:touches withEvent:event];
        [target touchesMoved:touches withEvent:event];
        break;
    case UITouchPhaseEnded:
        for (UIGestureRecognizer *gr in grs) [gr touchesEnded:touches withEvent:event];
        [target touchesEnded:touches withEvent:event];
        break;
    case UITouchPhaseCancelled:
        for (UIGestureRecognizer *gr in grs) [gr touchesCancelled:touches withEvent:event];
        [target touchesCancelled:touches withEvent:event];
        break;
    default:
        break;
    }
}

- (BOOL)kuiDispatchKeyCommandInput:(NSString *)input mods:(UIKeyModifierFlags)mods
{
    if (input.length == 0u) return NO;
    UIResponder *cur = _firstResponder ?: self;
    uint32_t depth = 0u;
    while (cur && depth < kUiMaxTreeDepth) {
        NSArray *cmds = cur.keyCommands;
        for (UIKeyCommand *kc in cmds) {
            if ([kc isKindOfClass:[UIKeyCommand class]] &&
                kc.modifierFlags == mods &&
                kc.input && [kc.input isEqualToString:input] &&
                kc.action) {
                id tgt = [cur targetForAction:kc.action withSender:kc];
                if (tgt && [tgt respondsToSelector:kc.action]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(tgt, kc.action, kc);
                    return YES;
                }
            }
        }
        cur = cur.nextResponder;
        depth++;
    }
    return NO;
}

- (void)pressesBegan:(NSSet *)presses withEvent:(UIEvent *)event
{
    for (UIPress *p in presses) {
        if ([p isKindOfClass:[UIPress class]])
            p.kidoReachedWindow = YES;
    }
    [super pressesBegan:presses withEvent:event];
}

- (void)kidoHandleYozoraInputEvent:(yz_input_ev_t)ev
{
    NSTimeInterval ts = (double)ev.timestamp_ns * 1e-9;
    CGPoint pt = CGPointMake((CGFloat)ev.x_q16 / 65536.0, (CGFloat)ev.y_q16 / 65536.0);
    UIKeyModifierFlags mods = kui_map_modifiers(ev.flags);
    UIEventButtonMask btnMask = UIEventButtonMaskForButtonNumber((NSInteger)ev.code + 1);

    switch ((enum kmtl_input_ev_type)ev.type) {
    case KMTL_IN_EV_BTN_DOWN: {
        _pointerDown = YES;
        UIView *hit = [self hitTest:pt withEvent:nil] ?: self;
        _touchTarget = hit;
        if ([hit canBecomeFirstResponder])
            [hit becomeFirstResponder];
        UITouch *touch = KUI_AUTORELEASE([[UITouch alloc] initWithKidoWindow:self
                                                                        view:hit
                                                                    location:pt
                                                                prevLocation:_lastPointerLoc
                                                                       phase:UITouchPhaseBegan
                                                                    tapCount:1u
                                                                   timestamp:ts]);
        _lastPointerLoc = pt;
        UIEvent *ue = KUI_AUTORELEASE([[UIEvent alloc] initWithKidoType:UIEventTypeTouches
                                                              timestamp:ts
                                                          modifierFlags:mods
                                                             buttonMask:btnMask
                                                                touches:[NSSet setWithObject:touch]]);
        [self sendEvent:ue];
        break;
    }
    case KMTL_IN_EV_PTR_MOVE: {
        UIView *target = _pointerDown ? (_touchTarget ?: self) : ([self hitTest:pt withEvent:nil] ?: self);
        if (_pointerDown) {
            UITouch *touch = KUI_AUTORELEASE([[UITouch alloc] initWithKidoWindow:self
                                                                            view:target
                                                                        location:pt
                                                                    prevLocation:_lastPointerLoc
                                                                           phase:UITouchPhaseMoved
                                                                        tapCount:1u
                                                                       timestamp:ts]);
            UIEvent *ue = KUI_AUTORELEASE([[UIEvent alloc] initWithKidoType:UIEventTypeTouches
                                                                  timestamp:ts
                                                              modifierFlags:mods
                                                                 buttonMask:UIEventButtonMaskPrimary
                                                                    touches:[NSSet setWithObject:touch]]);
            [self sendEvent:ue];
        } else {
            for (UIGestureRecognizer *gr in target.gestureRecognizers) {
                if ([gr isKindOfClass:[UIHoverGestureRecognizer class]]) {
                    [gr kidoSetLocation:[self convertPoint:pt toView:target]];
                    gr.state = UIGestureRecognizerStateChanged;
                    [gr kidoInvokeTargets];
                }
            }
        }
        _lastPointerLoc = pt;
        break;
    }
    case KMTL_IN_EV_BTN_UP: {
        _pointerDown = NO;
        UIView *target = _touchTarget ?: [self hitTest:pt withEvent:nil] ?: self;
        _touchTarget = nil;
        UITouch *touch = KUI_AUTORELEASE([[UITouch alloc] initWithKidoWindow:self
                                                                        view:target
                                                                    location:pt
                                                                prevLocation:_lastPointerLoc
                                                                       phase:UITouchPhaseEnded
                                                                    tapCount:1u
                                                                   timestamp:ts]);
        _lastPointerLoc = pt;
        UIEvent *ue = KUI_AUTORELEASE([[UIEvent alloc] initWithKidoType:UIEventTypeTouches
                                                              timestamp:ts
                                                          modifierFlags:mods
                                                             buttonMask:btnMask
                                                                touches:[NSSet setWithObject:touch]]);
        [self sendEvent:ue];
        break;
    }
    case KMTL_IN_EV_KEY_DOWN: {
        BOOL shift = (mods & UIKeyModifierShift) != 0;
        BOOL caps = (mods & UIKeyModifierAlphaShift) != 0;
        BOOL ctrl = (mods & UIKeyModifierControl) != 0;
        NSString *chars = kui_chars_for_keycode(ev.code, shift, caps, ctrl);
        NSString *ign = kui_chars_for_keycode(ev.code, NO, NO, NO);
        NSInteger hidCode = kui_hid_usage_for_vk(ev.code);
        UIResponder *resp = _firstResponder ?: self;
        KUI_HOLD_LOCAL(holdResp, resp);
        UIKey *key = KUI_AUTORELEASE([[UIKey alloc] initWithKidoCharacters:chars
                                                          ignoringModChars:ign
                                                             modifierFlags:mods
                                                                   keyCode:hidCode]);
        UIPress *press = KUI_AUTORELEASE([[UIPress alloc] initWithKidoWindow:self
                                                                   responder:resp
                                                                         key:key
                                                                       phase:UIPressPhaseBegan
                                                                   timestamp:ts]);
        UIEvent *ue = KUI_AUTORELEASE([[UIEvent alloc] initWithKidoType:UIEventTypePresses
                                                              timestamp:ts
                                                          modifierFlags:mods
                                                             buttonMask:0
                                                                touches:nil]);
        if (![self kuiDispatchKeyCommandInput:ign mods:mods]) {
            [resp pressesBegan:[NSSet setWithObject:press] withEvent:ue];
            /* Only deliver UITextInput fallback if pressesBegan: bubbled unhandled to UIWindow
             * and resp is still the active responder, preventing UAF and double-firing. */
            if (press.kidoReachedWindow &&
                (_firstResponder == resp || resp == self) &&
                [resp conformsToProtocol:@protocol(UITextInput)] &&
                (mods & (UIKeyModifierCommand | UIKeyModifierControl)) == 0) {
                id<UITextInput> ti = (id<UITextInput>)resp;
                if ([chars isEqualToString:UIKeyInputDelete]) {
                    if ([ti respondsToSelector:@selector(deleteBackward)])
                        [ti deleteBackward];
                } else if (chars.length > 0u && ![chars hasPrefix:@"UIKeyInput"]) {
                    if ([ti respondsToSelector:@selector(insertText:)])
                        [ti insertText:chars];
                }
            }
        }
        KUI_DROP_LOCAL(holdResp);
        break;
    }
    case KMTL_IN_EV_KEY_UP: {
        BOOL shift = (mods & UIKeyModifierShift) != 0;
        BOOL caps = (mods & UIKeyModifierAlphaShift) != 0;
        BOOL ctrl = (mods & UIKeyModifierControl) != 0;
        NSString *chars = kui_chars_for_keycode(ev.code, shift, caps, ctrl);
        NSString *ign = kui_chars_for_keycode(ev.code, NO, NO, NO);
        NSInteger hidCode = kui_hid_usage_for_vk(ev.code);
        UIResponder *resp = _firstResponder ?: self;
        KUI_HOLD_LOCAL(holdResp, resp);
        UIKey *key = KUI_AUTORELEASE([[UIKey alloc] initWithKidoCharacters:chars
                                                          ignoringModChars:ign
                                                             modifierFlags:mods
                                                                   keyCode:hidCode]);
        UIPress *press = KUI_AUTORELEASE([[UIPress alloc] initWithKidoWindow:self
                                                                   responder:resp
                                                                         key:key
                                                                       phase:UIPressPhaseEnded
                                                                   timestamp:ts]);
        UIEvent *ue = KUI_AUTORELEASE([[UIEvent alloc] initWithKidoType:UIEventTypePresses
                                                              timestamp:ts
                                                          modifierFlags:mods
                                                             buttonMask:0
                                                                touches:nil]);
        [resp pressesEnded:[NSSet setWithObject:press] withEvent:ue];
        KUI_DROP_LOCAL(holdResp);
        break;
    }
    default:
        break;
    }
}

- (void)kidoHandleYozoraWindowConfig:(yz_win_config_t)cfg
{
    if (cfg.scale_120 > 0u) {
        _scale120 = cfg.scale_120;
        self.contentScaleFactor = (CGFloat)_scale120 / (CGFloat)YZ_SCALE_BASE;
    }
    if (cfg.logical_bounds.w > 0 && cfg.logical_bounds.h > 0) {
        int32_t contentH = cfg.logical_bounds.h;
        if ((cfg.style_mask & YZ_STYLE_TITLED) != 0u &&
            (cfg.style_mask & YZ_STYLE_FULL_CONTENT) == 0u &&
            contentH > 48)
            contentH -= 28;
        self.frame = CGRectMake((CGFloat)cfg.logical_bounds.x, (CGFloat)cfg.logical_bounds.y,
                                (CGFloat)cfg.logical_bounds.w, (CGFloat)contentH);
    }
    CGFloat desiredTop = [self kuiDesiredSafeAreaTop];
    CGFloat cfgTop = (CGFloat)cfg.safe_insets.top;
    UIEdgeInsets insets = UIEdgeInsetsMake(fmax(cfgTop, desiredTop),
                                           (CGFloat)cfg.safe_insets.left,
                                           (CGFloat)cfg.safe_insets.bottom,
                                           (CGFloat)cfg.safe_insets.right);
    [self kidoSetSafeAreaInsets:insets];
    [self layoutIfNeeded];
    [self kidoCompositeIfNeeded];
}

- (void)kidoHandleYozoraIMECommit:(NSString *)text
{
    if (text.length == 0u) return;
    UIResponder *resp = _firstResponder;
    if (resp && [resp conformsToProtocol:@protocol(UITextInput)] && [resp respondsToSelector:@selector(insertText:)])
        [(id<UITextInput>)resp insertText:text];
}

- (void)kidoHandleYozoraMenuInvoke:(uint32_t)itemID
{
    [[UIMenuSystem mainSystem] kidoInvokeItemID:itemID sender:self];
}

- (void)kidoHandleSuiseiAction:(yz_sem_action_t)act value:(NSString *)value
{
    NSValue *entry = _semToView[@(act.sem_id)];
    UIView *v = [entry isKindOfClass:[NSValue class]] ? KUI_BRIDGE_CAST(UIView *, [entry pointerValue]) : nil;
    int32_t st = SUISEI_ERR_NOENT;
    if (v && (v == self || [v isDescendantOfView:self])) {
        st = SUISEI_OK;
        if (act.action == SUISEI_ACT_PRESS && [v isKindOfClass:[UIButton class]]) {
            [(UIButton *)v sendActionsForControlEvents:UIControlEventTouchUpInside];
        } else if (act.action == SUISEI_ACT_SET_VALUE && [v isKindOfClass:[UITextField class]]) {
            [(UITextField *)v setText:value];
        } else if (act.action == SUISEI_ACT_FOCUS && [v canBecomeFirstResponder]) {
            [v becomeFirstResponder];
        }
    }
    id cli = [[UIApplication sharedApplication] kidoYozoraClient];
    SEL replySel = @selector(replySemanticResult:);
    if (cli && [cli respondsToSelector:replySel]) {
        yz_sem_result_t res;
        memset(&res, 0, sizeof(res));
        res.status = st;
        res.window_id = _yzWinID;
        res.sem_id = act.sem_id;
        res.current_rev = _suiseiDoc ? [(SuiseiDocument *)_suiseiDoc rev] : 0ULL;
        ((BOOL (*)(id, SEL, yz_sem_result_t))objc_msgSend)(cli, replySel, res);
    }
}

@end

/* --- UIApplication & UIApplicationMain --- */

static UIApplication *gUiSharedApp = nil;

@implementation UIApplication {
    pthread_mutex_t _lock;
    __unsafe_unretained id<UIApplicationDelegate> _delegate;
    NSMutableArray *_windowRefs;
    __unsafe_unretained UIWindow *_keyWindow;
    NSMutableSet *_connectedScenes;
    NSMutableSet *_openSessions;
    UIApplicationState _applicationState;
    NSUInteger _nextBgTask;
    id _yozoraClient;
    BOOL _yozoraTried;
    BOOL _running;
}

@synthesize delegate = _delegate;
@synthesize applicationState = _applicationState;

+ (UIApplication *)sharedApplication
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gUiSharedApp = [[self alloc] init];
    });
    return gUiSharedApp;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        pthread_mutex_init(&_lock, NULL);
        _windowRefs = [[NSMutableArray alloc] init];
        _connectedScenes = [[NSMutableSet alloc] init];
        _openSessions = [[NSMutableSet alloc] init];
        _applicationState = UIApplicationStateActive;
        _nextBgTask = 1u;
    }
    return self;
}

- (void)dealloc
{
    id cli = _yozoraClient;
    _yozoraClient = nil;
    if (cli) {
        if ([cli respondsToSelector:@selector(setOnInputEvent:)])
            ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnInputEvent:), nil);
        if ([cli respondsToSelector:@selector(setOnWindowConfig:)])
            ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnWindowConfig:), nil);
        if ([cli respondsToSelector:@selector(setOnIMECommit:)])
            ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnIMECommit:), nil);
        if ([cli respondsToSelector:@selector(setOnMenuInvoke:)])
            ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnMenuInvoke:), nil);
        if ([cli respondsToSelector:@selector(setOnSemanticAction:)])
            ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnSemanticAction:), nil);
        if ([cli respondsToSelector:@selector(setOnAppearance:)])
            ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnAppearance:), nil);
        if ([cli respondsToSelector:@selector(setOnOutputInfo:)])
            ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnOutputInfo:), nil);
        if ([cli respondsToSelector:@selector(disconnect)])
            ((void (*)(id, SEL))objc_msgSend)(cli, @selector(disconnect));
        KUI_RELEASE(cli);
    }
    KUI_RELEASE(_windowRefs);
    KUI_RELEASE(_connectedScenes);
    KUI_RELEASE(_openSessions);
    pthread_mutex_destroy(&_lock);
    KUI_SUPER_DEALLOC();
}

- (UIWindow *)keyWindow
{
    pthread_mutex_lock(&_lock);
    UIWindow *w = _keyWindow;
    pthread_mutex_unlock(&_lock);
    return w;
}

- (BOOL)supportsMultipleScenes { return YES; }

- (UIContentSizeCategory)preferredContentSizeCategory
{
    return [UITraitCollection currentTraitCollection].preferredContentSizeCategory;
}

- (NSArray *)windows
{
    pthread_mutex_lock(&_lock);
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:_windowRefs.count];
    for (NSValue *v in _windowRefs) {
        UIWindow *w = KUI_BRIDGE_CAST(UIWindow *, [v pointerValue]);
        if (w) [out addObject:w];
    }
    pthread_mutex_unlock(&_lock);
    return out;
}

- (NSSet *)connectedScenes
{
    pthread_mutex_lock(&_lock);
    NSSet *snap = KUI_COPY(_connectedScenes);
    pthread_mutex_unlock(&_lock);
    return KUI_AUTORELEASE(snap);
}

- (NSSet *)openSessions
{
    pthread_mutex_lock(&_lock);
    NSSet *snap = KUI_COPY(_openSessions);
    pthread_mutex_unlock(&_lock);
    return KUI_AUTORELEASE(snap);
}

- (void)kidoRegisterWindow:(UIWindow *)window
{
    if (!window) return;
    pthread_mutex_lock(&_lock);
    NSValue *ref = [NSValue valueWithPointer:KUI_BRIDGE_CAST(const void *, window)];
    if (![_windowRefs containsObject:ref])
        [_windowRefs addObject:ref];
    pthread_mutex_unlock(&_lock);
}

- (void)kidoUnregisterWindow:(UIWindow *)window
{
    if (!window) return;
    pthread_mutex_lock(&_lock);
    if (_keyWindow == window) _keyWindow = nil;
    NSValue *ref = [NSValue valueWithPointer:KUI_BRIDGE_CAST(const void *, window)];
    [_windowRefs removeObject:ref];
    pthread_mutex_unlock(&_lock);
}

- (void)kidoSetKeyWindow:(UIWindow *)window
{
    pthread_mutex_lock(&_lock);
    if (_keyWindow == window) {
        pthread_mutex_unlock(&_lock);
        return;
    }
    UIWindow *prev = _keyWindow;
    _keyWindow = window;
    pthread_mutex_unlock(&_lock);
    [prev resignKeyWindow];
}

- (void)kidoClearResponderIfMatches:(UIResponder *)responder
{
    if (!responder) return;
    NSArray *wins = [self windows];
    for (UIWindow *w in wins)
        [w kidoClearFirstResponderIfMatches:responder];
}

- (void)kidoRegisterScene:(UIScene *)scene
{
    if (!scene) return;
    pthread_mutex_lock(&_lock);
    [_connectedScenes addObject:scene];
    if (scene.session)
        [_openSessions addObject:scene.session];
    pthread_mutex_unlock(&_lock);
}

- (UIWindow *)kuiWindowForYozoraID:(uint32_t)winID
{
    NSArray *wins = [self windows];
    for (UIWindow *w in wins) {
        if ([w kidoYozoraWindowID] == winID)
            return w;
    }
    UIWindow *kw = self.keyWindow;
    return kw ?: (wins.count > 0u ? wins[0] : nil);
}

- (id)kidoYozoraClient
{
    pthread_mutex_lock(&_lock);
    id cli = _yozoraClient ? KUI_RETAIN(_yozoraClient) : nil;
    pthread_mutex_unlock(&_lock);
    return KUI_AUTORELEASE(cli);
}

- (void)kidoEnsureYozoraConnected
{
    pthread_mutex_lock(&_lock);
    if (_yozoraTried) {
        pthread_mutex_unlock(&_lock);
        return;
    }
    _yozoraTried = YES;
    pthread_mutex_unlock(&_lock);

    const char *env = getenv(YZ_ENV_DISPLAY);
    if (!env || env[0] == '\0') return;
#ifdef __PUREDARWIN__
    static dispatch_once_t dlOnce;
    dispatch_once(&dlOnce, ^{
        if (!NSClassFromString(@"YozoraClient")) {
            (void)dlopen("/System/Library/Frameworks/Suisei.framework/Versions/A/Suisei", RTLD_LAZY | RTLD_GLOBAL);
            (void)dlopen("/System/Library/Frameworks/IOSurface.framework/Versions/A/IOSurface", RTLD_LAZY | RTLD_GLOBAL);
            (void)dlopen("/System/Library/Frameworks/Yozora.framework/Versions/A/Yozora", RTLD_LAZY | RTLD_GLOBAL);
        }
    });
#endif
    Class yzCls = NSClassFromString(@"YozoraClient");
    if (!yzCls) return;

    NSString *appID = [[NSProcessInfo processInfo] processName] ?: @"catalyst";
    SEL initSel = @selector(initWithAppID:);
    SEL connSel = @selector(connectFromEnvironment:);
    id cli = ((id (*)(id, SEL, NSString *))objc_msgSend)([yzCls alloc], initSel, appID);
    if (!cli) return;
    NSError *err = nil;
    BOOL ok = ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(cli, connSel, &err);
    if (!ok) {
        KUI_RELEASE(cli);
        return;
    }
    pthread_mutex_lock(&_lock);
    id oldCli = _yozoraClient;
    _yozoraClient = cli;
    pthread_mutex_unlock(&_lock);
    KUI_RELEASE(oldCli);

    __unsafe_unretained UIApplication *weakApp = self;
    void (^onIn)(yz_input_ev_t) = ^(yz_input_ev_t ev) {
        UIWindow *w = [weakApp kuiWindowForYozoraID:ev.window_id];
        if (w) [w kidoHandleYozoraInputEvent:ev];
    };
    void (^onCfg)(uint32_t, yz_win_config_t) = ^(uint32_t winID, yz_win_config_t cfg) {
        UIWindow *w = [weakApp kuiWindowForYozoraID:winID];
        if (w) [w kidoHandleYozoraWindowConfig:cfg];
    };
    void (^onIME)(uint32_t, NSString *) = ^(uint32_t winID, NSString *text) {
        UIWindow *w = [weakApp kuiWindowForYozoraID:winID];
        if (w) [w kidoHandleYozoraIMECommit:text];
    };
    void (^onMenu)(uint32_t, uint32_t) = ^(uint32_t winID, uint32_t itemID) {
        UIWindow *w = [weakApp kuiWindowForYozoraID:winID];
        if (w) [w kidoHandleYozoraMenuInvoke:itemID];
    };
    void (^onSem)(yz_sem_action_t, NSString *) = ^(yz_sem_action_t act, NSString *val) {
        UIWindow *w = [weakApp kuiWindowForYozoraID:act.window_id];
        if (w) [w kidoHandleSuiseiAction:act value:val];
    };
    void (^onAppear)(yz_appear_t) = ^(yz_appear_t appTheme) {
        UIUserInterfaceStyle style = (appTheme.color_scheme == YZ_SCHEME_LIGHT)
                                         ? UIUserInterfaceStyleLight
                                         : UIUserInterfaceStyleDark;
        UITraitCollection *tc = [UITraitCollection traitCollectionWithUserInterfaceStyle:style];
        [UITraitCollection setCurrentTraitCollection:tc];
        for (UIWindow *w in [weakApp windows])
            [w kidoSetTraitCollection:tc];
    };
    void (^onOutput)(yz_output_info_t) = ^(yz_output_info_t info) {
        CGFloat sc = (info.scale_120 > 0u) ? ((CGFloat)info.scale_120 / (CGFloat)YZ_SCALE_BASE) : 2.0;
        CGFloat lw = (info.logical_w > 0u) ? (CGFloat)info.logical_w : ((sc > 0.0 && info.phys_w > 0u) ? ((CGFloat)info.phys_w / sc) : 0.0);
        CGFloat lh = (info.logical_h > 0u) ? (CGFloat)info.logical_h : ((sc > 0.0 && info.phys_h > 0u) ? ((CGFloat)info.phys_h / sc) : 0.0);
        NSInteger fps = 60;
        if (info.min_frame_interval_ns >= 1000000ULL && info.min_frame_interval_ns <= 1000000000ULL)
            fps = (NSInteger)llround(1e9 / (double)info.min_frame_interval_ns);
        if (lw >= 64.0 && lh >= 64.0)
            [[UIScreen mainScreen] kidoUpdateWithLogicalWidth:lw height:lh scale:sc maxFPS:fps];
    };

    if ([cli respondsToSelector:@selector(setOnInputEvent:)])
        ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnInputEvent:), onIn);
    if ([cli respondsToSelector:@selector(setOnWindowConfig:)])
        ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnWindowConfig:), onCfg);
    if ([cli respondsToSelector:@selector(setOnIMECommit:)])
        ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnIMECommit:), onIME);
    if ([cli respondsToSelector:@selector(setOnMenuInvoke:)])
        ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnMenuInvoke:), onMenu);
    if ([cli respondsToSelector:@selector(setOnSemanticAction:)])
        ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnSemanticAction:), onSem);
    if ([cli respondsToSelector:@selector(setOnAppearance:)])
        ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnAppearance:), onAppear);
    if ([cli respondsToSelector:@selector(setOnOutputInfo:)])
        ((void (*)(id, SEL, id))objc_msgSend)(cli, @selector(setOnOutputInfo:), onOutput);

    /* Pump initial HELLO/OUTPUT_INFO handshake so UIScreen.mainScreen reflects live display metrics immediately. */
    SEL pollSel = @selector(pollEventsTimeoutMs:);
    if ([cli respondsToSelector:pollSel]) {
        for (int i = 0; i < 3; i++) {
            if (((NSUInteger (*)(id, SEL, int))objc_msgSend)(cli, pollSel, 15) == 0u)
                break;
        }
    }
    if ([cli respondsToSelector:@selector(outputInfo)]) {
        yz_output_info_t info = ((yz_output_info_t (*)(id, SEL))objc_msgSend)(cli, @selector(outputInfo));
        onOutput(info);
    }
}

- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender forEvent:(UIEvent *)event
{
    (void)event;
    if (!action) return NO;
    id tgt = target;
    if (!tgt) {
        UIWindow *kw = self.keyWindow;
        UIResponder *cur = kw.kidoFirstResponder ?: (UIResponder *)kw ?: self;
        tgt = [cur targetForAction:action withSender:sender];
    }
    if (tgt && [tgt respondsToSelector:action]) {
        ((void (*)(id, SEL, id))objc_msgSend)(tgt, action, sender);
        return YES;
    }
    return NO;
}

- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithName:(NSString *)taskName expirationHandler:(void (^)(void))handler
{
    (void)taskName;
    (void)handler;
    pthread_mutex_lock(&_lock);
    UIBackgroundTaskIdentifier tid = _nextBgTask++;
    pthread_mutex_unlock(&_lock);
    return tid;
}

- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithExpirationHandler:(void (^)(void))handler
{
    return [self beginBackgroundTaskWithName:nil expirationHandler:handler];
}

- (void)endBackgroundTask:(UIBackgroundTaskIdentifier)identifier
{
    (void)identifier;
}

- (void)openURL:(NSURL *)url options:(NSDictionary *)options completionHandler:(void (^)(BOOL))completion
{
    (void)url;
    (void)options;
    if (completion) completion(NO);
}

- (BOOL)canOpenURL:(NSURL *)url
{
    return url != nil && url.scheme.length > 0u;
}

- (void)requestSceneSessionActivation:(UISceneSession *)sceneSession
                         userActivity:(NSUserActivity *)userActivity
                              options:(UISceneActivationRequestOptions *)options
                         errorHandler:(void (^)(NSError *))errorHandler
{
    (void)sceneSession; (void)userActivity; (void)options; (void)errorHandler;
}

- (void)requestSceneSessionDestruction:(UISceneSession *)sceneSession
                               options:(id)options
                          errorHandler:(void (^)(NSError *))errorHandler
{
    (void)options; (void)errorHandler;
    if (sceneSession) {
        pthread_mutex_lock(&_lock);
        UIScene *sc = sceneSession.scene ? KUI_RETAIN(sceneSession.scene) : nil;
        if (sc) [_connectedScenes removeObject:sc];
        [_openSessions removeObject:sceneSession];
        pthread_mutex_unlock(&_lock);
        KUI_RELEASE(sc);
    }
}

- (void)kidoStopMainLoop { _running = NO; }

- (void)kidoRunMainLoop
{
    signal(SIGINT, kui_on_signal);
    signal(SIGTERM, kui_on_signal);
    signal(SIGPIPE, SIG_IGN);

    _running = YES;
    gUiSigStop = 0;

    SEL pollSel = @selector(pollEventsTimeoutMs:);
    while (_running && !gUiSigStop) {
        @autoreleasepool {
            id cli = [self kidoYozoraClient];
            if (cli && [cli respondsToSelector:pollSel]) {
                ((NSUInteger (*)(id, SEL, int))objc_msgSend)(cli, pollSel, kUiPollSliceMs);
                CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.0, true);
            } else {
                CFRunLoopRunInMode(kCFRunLoopDefaultMode, (double)kUiPollSliceMs * 0.001, true);
            }
            for (int i = 0; i < kUiMaxDrainIters; i++) {
                if (CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.0, true) != kCFRunLoopRunHandledSource)
                    break;
            }
            for (UIWindow *w in [self windows])
                [w kidoCompositeIfNeeded];
        }
    }

    if (_delegate && [_delegate respondsToSelector:@selector(applicationWillTerminate:)])
        [_delegate applicationWillTerminate:self];
}

@end

int UIApplicationMain(int argc, char *argv[],
                      NSString *principalClassName,
                      NSString *delegateClassName)
{
    (void)argc;
    (void)argv;
    @autoreleasepool {
        Class appCls = principalClassName.length > 0u ? NSClassFromString(principalClassName) : nil;
        if (!appCls || ![appCls isSubclassOfClass:[UIApplication class]])
            appCls = [UIApplication class];
        UIApplication *app = [appCls sharedApplication];
        [app kidoEnsureYozoraConnected];

        id<UIApplicationDelegate> delegate = nil;
        if (delegateClassName.length > 0u) {
            Class delCls = NSClassFromString(delegateClassName);
            if (delCls) {
                delegate = [[delCls alloc] init];
                app.delegate = delegate;
            }
        }

        if (delegate && [delegate respondsToSelector:@selector(application:didFinishLaunchingWithOptions:)])
            [delegate application:app didFinishLaunchingWithOptions:nil];

        /* Create default UIWindowScene + session and invoke scene delegate if configured. */
        UISceneConnectionOptions *connOpts = KUI_AUTORELEASE([[UISceneConnectionOptions alloc] init]);
        UISceneConfiguration *cfg = [UISceneConfiguration configurationWithName:@"Default Configuration"
                                                                   sessionRole:@"UIWindowSceneSessionRoleApplication"];
        UISceneSession *session = KUI_AUTORELEASE([[UISceneSession alloc] initWithKidoRole:cfg.role configuration:cfg]);
        if (delegate && [delegate respondsToSelector:@selector(application:configurationForConnectingSceneSession:options:)]) {
            UISceneConfiguration *customCfg = [delegate application:app
                              configurationForConnectingSceneSession:session
                                                             options:connOpts];
            if (customCfg) cfg = customCfg;
        }
        Class sceneCls = (cfg.sceneClass && [cfg.sceneClass isSubclassOfClass:[UIScene class]])
                             ? cfg.sceneClass
                             : [UIWindowScene class];
        UIScene *scene = KUI_AUTORELEASE([[sceneCls alloc] initWithSession:session connectionOptions:connOpts]);
        if (cfg.delegateClass) {
            id<UISceneDelegate> sdel = KUI_AUTORELEASE([[cfg.delegateClass alloc] init]);
            scene.delegate = sdel;
        }
        [app kidoRegisterScene:scene];
        if (scene.delegate && [scene.delegate respondsToSelector:@selector(scene:willConnectToSession:options:)])
            [scene.delegate scene:scene willConnectToSession:session options:connOpts];

        [[NSNotificationCenter defaultCenter] postNotificationName:UISceneWillEnterForegroundNotification object:scene];
        if (scene.delegate && [scene.delegate respondsToSelector:@selector(sceneWillEnterForeground:)])
            [scene.delegate sceneWillEnterForeground:scene];
        [[NSNotificationCenter defaultCenter] postNotificationName:UISceneDidActivateNotification object:scene];
        if (scene.delegate && [scene.delegate respondsToSelector:@selector(sceneDidBecomeActive:)])
            [scene.delegate sceneDidBecomeActive:scene];

        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidBecomeActiveNotification object:app];
        if (delegate && [delegate respondsToSelector:@selector(applicationDidBecomeActive:)])
            [delegate applicationDidBecomeActive:app];

        [[UIMenuSystem mainSystem] kidoRebuildForResponder:app.keyWindow.kidoFirstResponder];
        for (UIWindow *w in [app windows])
            [w kidoSyncMenusToYozora];

        [app kidoRunMainLoop];
        app.delegate = nil;
        KUI_RELEASE(delegate);
    }
    return 0;
}
