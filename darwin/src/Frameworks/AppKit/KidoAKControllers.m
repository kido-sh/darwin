/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room NSNib, NSStoryboard, NSViewController (lazy view loading), and
 * NSWindowController implementations over KidoAKNibDecoder.
 */
#import "KidoAKNib.h"

#include <string.h>

/* --- Internal Scene Loader Owner Proxy --- */

@interface KidoAKSceneOwner : NSObject
@property (nonatomic, retain) id sceneController;
@property (nonatomic, retain) NSMenu *mainMenu;
@end

@implementation KidoAKSceneOwner
- (void)dealloc
{
    KAK_RELEASE(_sceneController);
    KAK_RELEASE(_mainMenu);
    KAK_SUPER_DEALLOC();
}
@end

/* --- NSNib --- */

@implementation NSNib {
    NSData *_nibData;
    NSString *_nibPath;
    NSBundle *_bundle;
}

- (instancetype)initWithNibData:(NSData *)nibData bundle:(NSBundle *)bundle
{
    self = [super init];
    if (self) {
        _nibData = [nibData copy];
        _bundle = KAK_RETAIN(bundle ?: [NSBundle mainBundle]);
    }
    return self;
}

- (instancetype)initWithNibNamed:(NSNibName)nibName bundle:(NSBundle *)bundle
{
    self = [super init];
    if (self) {
        _bundle = KAK_RETAIN(bundle ?: [NSBundle mainBundle]);
        NSString *path = [_bundle pathForResource:nibName ofType:@"nib"];
        if (!path && _bundle.resourcePath) {
            NSString *base = [_bundle.resourcePath stringByAppendingPathComponent:
                              [NSString stringWithFormat:@"Base.lproj/%@.nib", nibName]];
            if ([[NSFileManager defaultManager] fileExistsAtPath:base])
                path = base;
        }
        _nibPath = [path copy];
        if (_nibPath)
            _nibData = KAK_RETAIN([KidoAKNibDecoder loadNibDataAtPath:_nibPath]);
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super init];
    if (self) {
        NSData *d = [coder decodeObjectForKey:@"NSNibFileData"];
        if ([d isKindOfClass:[NSData class]])
            _nibData = [d copy];
        _bundle = KAK_RETAIN([NSBundle mainBundle]);
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    if (_nibData)
        [coder encodeObject:_nibData forKey:@"NSNibFileData"];
}

- (void)dealloc
{
    KAK_RELEASE(_nibData);
    KAK_RELEASE(_nibPath);
    KAK_RELEASE(_bundle);
    KAK_SUPER_DEALLOC();
}

- (BOOL)instantiateWithOwner:(id)owner topLevelObjects:(NSArray **)topLevelObjects
{
    if (!_nibData && _nibPath)
        _nibData = KAK_RETAIN([KidoAKNibDecoder loadNibDataAtPath:_nibPath]);
    if (!_nibData)
        return NO;
    NSError *err = nil;
    return [KidoAKNibDecoder instantiateArchiveData:_nibData
                                              owner:owner
                                    externalObjects:nil
                                    topLevelObjects:topLevelObjects
                                              error:&err];
}

@end

/* --- NSStoryboard --- */

static NSString *kak_find_storyboard_dir(NSString *name, NSBundle *bundle)
{
    if (name.length == 0u)
        return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *scName = [name hasSuffix:@".storyboardc"] ? name : [name stringByAppendingString:@".storyboardc"];

    /* Direct path check (useful for tests or explicit paths). */
    BOOL isDir = NO;
    if ([fm fileExistsAtPath:scName isDirectory:&isDir] && isDir)
        return scName;

    NSBundle *b = bundle ?: [NSBundle mainBundle];
    NSString *res = [b pathForResource:name ofType:@"storyboardc"];
    if (res.length > 0u && [fm fileExistsAtPath:res isDirectory:&isDir] && isDir)
        return res;

    NSString *resDir = [b resourcePath];
    if (resDir.length > 0u) {
        NSArray *subdirs = @[ @"", @"Base.lproj", @"en.lproj" ];
        for (NSString *sub in subdirs) {
            NSString *cand = sub.length > 0u
                                 ? [[resDir stringByAppendingPathComponent:sub] stringByAppendingPathComponent:scName]
                                 : [resDir stringByAppendingPathComponent:scName];
            if ([fm fileExistsAtPath:cand isDirectory:&isDir] && isDir)
                return cand;
        }
    }
    return nil;
}

@implementation NSStoryboard {
    NSString *_directory;
    NSBundle *_bundle;
    NSDictionary *_infoPlist;
}

- (instancetype)initWithDirectory:(NSString *)dir bundle:(NSBundle *)bundle
{
    self = [super init];
    if (self) {
        _directory = [dir copy];
        _bundle = KAK_RETAIN(bundle ?: [NSBundle mainBundle]);
        NSString *plistPath = [_directory stringByAppendingPathComponent:@"Info.plist"];
        _infoPlist = KAK_RETAIN([NSDictionary dictionaryWithContentsOfFile:plistPath] ?: @{});
    }
    return self;
}

- (void)dealloc
{
    KAK_RELEASE(_directory);
    KAK_RELEASE(_bundle);
    KAK_RELEASE(_infoPlist);
    KAK_SUPER_DEALLOC();
}

- (NSString *)kidoStoryboardDirectory { return _directory; }

+ (NSStoryboard *)storyboardWithName:(NSStoryboardName)name bundle:(NSBundle *)bundle
{
    NSString *dir = kak_find_storyboard_dir(name, bundle);
    if (!dir)
        return nil;
    return KAK_AUTORELEASE([[NSStoryboard alloc] initWithDirectory:dir bundle:bundle]);
}

- (NSString *)nibPathForName:(NSString *)nibName
{
    if (nibName.length == 0u || _directory.length == 0u)
        return nil;
    NSString *withExt = [nibName hasSuffix:@".nib"] ? nibName : [nibName stringByAppendingString:@".nib"];
    NSString *full = [_directory stringByAppendingPathComponent:withExt];
    if ([[NSFileManager defaultManager] fileExistsAtPath:full])
        return full;
    return [_directory stringByAppendingPathComponent:nibName];
}

- (BOOL)kidoInstantiateMainMenu
{
    NSString *mmNib = _infoPlist[@"NSStoryboardMainMenu"];
    if (![mmNib isKindOfClass:[NSString class]] || mmNib.length == 0u)
        return NO;
    NSData *data = [KidoAKNibDecoder loadNibDataAtPath:[self nibPathForName:mmNib]];
    if (!data)
        return NO;
    NSApplication *app = [NSApplication sharedApplication];
    NSDictionary *ext = @{ @"NSStoryboardPlaceholder": self };
    NSArray *topLevel = nil;
    NSError *err = nil;
    BOOL ok = [KidoAKNibDecoder instantiateArchiveData:data
                                                 owner:app
                                       externalObjects:ext
                                       topLevelObjects:&topLevel
                                                 error:&err];
    if (ok && topLevel.count > 0u) {
        for (id obj in topLevel) {
            if ([obj isKindOfClass:[NSMenu class]] && !app.mainMenu)
                app.mainMenu = (NSMenu *)obj;
        }
        /* Keep top-level nib objects (such as AppDelegate) alive for the app lifetime. */
        static NSMutableArray *sMainNibKeepAlive = nil;
        if (!sMainNibKeepAlive)
            sMainNibKeepAlive = [[NSMutableArray alloc] init];
        [sMainNibKeepAlive addObjectsFromArray:topLevel];
    }
    return ok;
}

- (id)instantiateInitialController
{
    NSString *entryID = _infoPlist[@"NSStoryboardDesignatedEntryPointIdentifier"];
    if ([entryID isKindOfClass:[NSString class]] && entryID.length > 0u)
        return [self instantiateControllerWithIdentifier:entryID];
    NSDictionary *map = _infoPlist[@"NSViewControllerIdentifiersToNibNames"];
    if ([map isKindOfClass:[NSDictionary class]]) {
        NSString *mm = _infoPlist[@"NSStoryboardMainMenu"];
        for (NSString *k in map) {
            if (mm && [k isEqualToString:mm])
                continue;
            return [self instantiateControllerWithIdentifier:k];
        }
    }
    return nil;
}

- (id)instantiateControllerWithIdentifier:(NSStoryboardSceneIdentifier)identifier
{
    if (identifier.length == 0u)
        return nil;
    NSDictionary *map = _infoPlist[@"NSViewControllerIdentifiersToNibNames"];
    NSString *nibName = ([map isKindOfClass:[NSDictionary class]] && [map[identifier] isKindOfClass:[NSString class]])
                            ? map[identifier]
                            : identifier;
    NSData *data = [KidoAKNibDecoder loadNibDataAtPath:[self nibPathForName:nibName]];
    if (!data)
        return nil;

    KidoAKSceneOwner *owner = [[KidoAKSceneOwner alloc] init];
    NSDictionary *ext = @{ @"NSStoryboardPlaceholder": self };
    NSArray *topLevel = nil;
    NSError *err = nil;
    BOOL ok = [KidoAKNibDecoder instantiateArchiveData:data
                                                 owner:owner
                                       externalObjects:ext
                                       topLevelObjects:&topLevel
                                                 error:&err];
    id controller = ok ? KAK_RETAIN(owner.sceneController) : nil;
    if (ok && !controller && topLevel.count > 0u) {
        for (id obj in topLevel) {
            if ([obj isKindOfClass:[NSWindowController class]] ||
                [obj isKindOfClass:[NSViewController class]]) {
                controller = KAK_RETAIN(obj);
                break;
            }
        }
    }
    KAK_RELEASE(owner);
    return KAK_AUTORELEASE(controller);
}

@end

/* --- NSViewController (Strictly Lazy View Loading) --- */

@implementation NSViewController {
    NSView *_view;
    NSNibName _nibName;
    NSBundle *_nibBundle;
    NSString *_title;
    NSStoryboard *_storyboard;
    id _representedObject;
    NSDictionary *_externalObjectsTable; /* self entries stored via internal KidoAKWeakExternalBox */
    BOOL _didLoad;
}

@synthesize nibName = _nibName;
@synthesize nibBundle = _nibBundle;
@synthesize title = _title;
@synthesize storyboard = _storyboard;
@synthesize representedObject = _representedObject;

- (instancetype)init
{
    return [self initWithNibName:nil bundle:nil];
}

- (instancetype)initWithNibName:(NSNibName)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil
{
    self = [super init];
    if (self) {
        _nibName = [nibNameOrNil copy];
        _nibBundle = KAK_RETAIN(nibBundleOrNil);
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        NSString *nn = [coder decodeObjectForKey:@"NSNibName"];
        if ([nn isKindOfClass:[NSString class]])
            _nibName = [nn copy];
        NSString *t = [coder decodeObjectForKey:@"NSTitle"];
        if ([t isKindOfClass:[NSString class]])
            _title = [t copy];
        NSDictionary *ext = [coder decodeObjectForKey:@"NSExternalObjectsTableForViewLoading"];
        if ([ext isKindOfClass:[NSDictionary class]])
            [self kidoSetExternalObjectsTable:ext];
        /* Intentionally DO NOT call loadView here so storyboard view loading stays strictly lazy! */
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    [super encodeWithCoder:coder];
    if (_nibName) [coder encodeObject:_nibName forKey:@"NSNibName"];
    if (_title) [coder encodeObject:_title forKey:@"NSTitle"];
}

- (void)dealloc
{
    KAK_RELEASE(_view);
    KAK_RELEASE(_nibName);
    KAK_RELEASE(_nibBundle);
    KAK_RELEASE(_title);
    KAK_RELEASE(_storyboard);
    KAK_RELEASE(_representedObject);
    KAK_RELEASE(_externalObjectsTable);
    KAK_SUPER_DEALLOC();
}

- (void)kidoSetNibName:(NSString *)nibName
{
    if (_nibName == nibName) return;
    KAK_RELEASE(_nibName);
    _nibName = [nibName copy];
}

- (void)kidoSetExternalObjectsTable:(NSDictionary *)table
{
    NSMutableDictionary *safe = [NSMutableDictionary dictionaryWithCapacity:table.count];
    for (id k in table) {
        if (![k conformsToProtocol:@protocol(NSCopying)] &&
            ![k respondsToSelector:@selector(copyWithZone:)])
            continue;
        id v = table[k];
        if (v == self)
            safe[k] = [KidoAKWeakExternalBox boxWithTarget:self];
        else if (v)
            safe[k] = v;
    }
    NSDictionary *next = [[NSDictionary alloc] initWithDictionary:safe];
    KAK_RELEASE(_externalObjectsTable);
    _externalObjectsTable = next;
}

- (BOOL)isViewLoaded { return _view != nil; }

- (void)setView:(NSView *)view
{
    if (_view == view) return;
    NSView *old = _view;
    _view = KAK_RETAIN(view);
    KAK_RELEASE(old);
}

- (NSView *)view
{
    if (!_view) {
        [self loadView];
        if (!_didLoad) {
            _didLoad = YES;
            [self viewDidLoad];
        }
    }
    return _view;
}

- (void)loadView
{
    if (_view) return;
    NSData *nibData = nil;
    if (_nibName.length > 0u) {
        if (_storyboard && _storyboard.kidoStoryboardDirectory.length > 0u) {
            NSString *withExt = [_nibName hasSuffix:@".nib"] ? _nibName : [_nibName stringByAppendingString:@".nib"];
            NSString *p = [_storyboard.kidoStoryboardDirectory stringByAppendingPathComponent:withExt];
            nibData = [KidoAKNibDecoder loadNibDataAtPath:p];
        }
        if (!nibData) {
            NSBundle *b = _nibBundle ?: [NSBundle mainBundle];
            NSString *p = [b pathForResource:_nibName ofType:@"nib"];
            if (p) nibData = [KidoAKNibDecoder loadNibDataAtPath:p];
        }
    }

    if (nibData) {
        NSMutableDictionary *ext = [NSMutableDictionary dictionary];
        if (_externalObjectsTable)
            [ext addEntriesFromDictionary:_externalObjectsTable];
        if (_storyboard)
            ext[@"NSStoryboardPlaceholder"] = _storyboard;
        NSArray *tops = nil;
        NSError *err = nil;
        [KidoAKNibDecoder instantiateArchiveData:nibData
                                           owner:self
                                 externalObjects:ext
                                 topLevelObjects:&tops
                                           error:&err];
    }

    if (!_view)
        _view = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 400.0, 300.0)];
}

- (void)viewDidLoad {}
- (void)viewWillAppear {}
- (void)viewDidAppear {}
- (void)viewWillDisappear {}
- (void)viewDidDisappear {}

@end

/* --- NSWindowController --- */

@implementation NSWindowController {
    NSWindow *_window;
    NSViewController *_contentViewController;
    NSStoryboard *_storyboard;
    NSNibName _windowNibName;
    BOOL _shouldCascadeWindows;
    BOOL _didLoadWindow;
}

@synthesize storyboard = _storyboard;
@synthesize windowNibName = _windowNibName;
@synthesize shouldCascadeWindows = _shouldCascadeWindows;

- (instancetype)init
{
    return [self initWithWindow:nil];
}

- (instancetype)initWithWindow:(NSWindow *)window
{
    self = [super init];
    if (self) {
        _window = KAK_RETAIN(window);
        _shouldCascadeWindows = YES;
        if (_window)
            _didLoadWindow = YES;
    }
    return self;
}

- (instancetype)initWithWindowNibName:(NSNibName)windowNibName
{
    self = [super init];
    if (self) {
        _windowNibName = [windowNibName copy];
        _shouldCascadeWindows = YES;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        _shouldCascadeWindows = YES;
        id wt = [coder decodeObjectForKey:@"IBWindowTemplate"];
        if ([wt isKindOfClass:[NSWindow class]]) {
            _window = KAK_RETAIN((NSWindow *)wt);
            _didLoadWindow = YES;
        }
        id cvc = [coder decodeObjectForKey:@"IBWindowTemplateContentViewController"];
        if ([cvc isKindOfClass:[NSViewController class]]) {
            _contentViewController = KAK_RETAIN((NSViewController *)cvc);
            if (_window)
                _window.contentViewController = _contentViewController;
        }
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    [super encodeWithCoder:coder];
    if (_windowNibName)
        [coder encodeObject:_windowNibName forKey:@"NSWindowNibName"];
}

- (void)dealloc
{
    KAK_RELEASE(_window);
    KAK_RELEASE(_contentViewController);
    KAK_RELEASE(_storyboard);
    KAK_RELEASE(_windowNibName);
    KAK_SUPER_DEALLOC();
}

- (BOOL)isWindowLoaded { return _window != nil; }

- (NSWindow *)window
{
    if (!_window && !_didLoadWindow)
        [self loadWindow];
    return _window;
}

- (void)setWindow:(NSWindow *)window
{
    if (_window == window) return;
    NSWindow *old = _window;
    _window = KAK_RETAIN(window);
    KAK_RELEASE(old);
    if (_window) {
        _didLoadWindow = YES;
        if (_contentViewController && !_window.contentViewController)
            _window.contentViewController = _contentViewController;
    }
}

- (NSViewController *)contentViewController { return _contentViewController; }

- (void)setContentViewController:(NSViewController *)contentViewController
{
    if (_contentViewController == contentViewController) return;
    NSViewController *old = _contentViewController;
    _contentViewController = KAK_RETAIN(contentViewController);
    KAK_RELEASE(old);
    if (_window)
        _window.contentViewController = _contentViewController;
}

- (void)loadWindow
{
    if (_window) return;
    _didLoadWindow = YES;
    if (_windowNibName.length > 0u) {
        NSNib *nib = [[NSNib alloc] initWithNibNamed:_windowNibName bundle:[NSBundle mainBundle]];
        NSArray *tops = nil;
        [nib instantiateWithOwner:self topLevelObjects:&tops];
        KAK_RELEASE(nib);
    }
    if (!_window) {
        _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100.0, 100.0, 480.0, 320.0)
                                              styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    }
    if (_contentViewController && !_window.contentViewController)
        _window.contentViewController = _contentViewController;
    [self windowDidLoad];
}

- (void)windowDidLoad {}

- (void)showWindow:(id)sender
{
    NSWindow *w = [self window];
    if (!w) return;
    NSViewController *vc = _contentViewController ?: w.contentViewController;
    if (vc) {
        w.contentViewController = vc;
        [w kidoAttachContentViewControllerViewIfNeeded];
        [vc viewWillAppear];
    }
    [w makeKeyAndOrderFront:sender];
    if (vc)
        [vc viewDidAppear];
}

- (void)close
{
    NSViewController *vc = KAK_RETAIN(_contentViewController ?: _window.contentViewController);
    if (vc && vc.isViewLoaded)
        [vc viewWillDisappear];
    [_window close];
    if (vc && vc.isViewLoaded)
        [vc viewDidDisappear];
    KAK_RELEASE(vc);
}

@end
