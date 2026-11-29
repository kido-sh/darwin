/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Unmodified standard macOS AppKit + CoreText + CoreGraphics + Metal demo app.
 * Imports ONLY standard Apple frameworks (ZERO Yozora/Suisei/SkyLight imports).
 * Runs natively inside Minato with HarfBuzz 15+ Slug Metal MSL EN/ZH/JA text,
 * crisp CoreGraphics vector widgets, interactive NSButton + NSTextField,
 * embedded 60Hz CAMetalLayer 3D Metal subview, and automatic Mio MCP control.
 */
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if __has_feature(objc_arc)
#define DEMO_RETAIN(x) (x)
#define DEMO_RELEASE(x) ((void)(x))
#define DEMO_SUPER_DEALLOC() do {} while (0)
#else
#define DEMO_RETAIN(x) [(x) retain]
#define DEMO_RELEASE(x) [(x) release]
#define DEMO_SUPER_DEALLOC() [super dealloc]
#endif

/* --- 3D Metal Subview Shader (Standard Metal MSL) --- */

typedef struct {
    float angle;
    float timeSec;
    float aspect;
    float turbo;
    float accent[4];
} DemoMetalUniforms;

static NSString *const kDemo3DMSL =
    @"#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "struct U {\n"
     "  float angle;\n"
     "  float timeSec;\n"
     "  float aspect;\n"
     "  float turbo;\n"
     "  float4 accent;\n"
     "};\n"
     "struct VOut {\n"
     "  float4 pos [[position]];\n"
     "  float3 nrm;\n"
     "  float3 wpos;\n"
     "  float2 uv;\n"
     "};\n"
     "vertex VOut torus_vs(uint vid [[vertex_id]], constant U &u [[buffer(0)]]) {\n"
     "  const uint segU = 40;\n"
     "  const uint segV = 24;\n"
     "  uint quad = vid / 6;\n"
     "  uint corner = vid % 6;\n"
     "  uint iu = quad / segV;\n"
     "  uint iv = quad % segV;\n"
     "  uint du[6] = { 0, 1, 1, 0, 1, 0 };\n"
     "  uint dv[6] = { 0, 0, 1, 0, 1, 1 };\n"
     "  float fu = float((iu + du[corner]) % segU) / float(segU);\n"
     "  float fv = float((iv + dv[corner]) % segV) / float(segV);\n"
     "  float a = fu * 6.2831853;\n"
     "  float b = fv * 6.2831853;\n"
     "  float R = 0.72;\n"
     "  float r = 0.27;\n"
     "  float3 p = float3((R + r * cos(b)) * cos(a),\n"
     "                    r * sin(b),\n"
     "                    (R + r * cos(b)) * sin(a));\n"
     "  float3 n = normalize(float3(cos(b) * cos(a), sin(b), cos(b) * sin(a)));\n"
     "  float ca = cos(u.angle), sa = sin(u.angle);\n"
     "  float cb = cos(u.angle * 0.65 + 0.55), sb = sin(u.angle * 0.65 + 0.55);\n"
     "  float3 p1 = float3(p.x * ca + p.z * sa, p.y, -p.x * sa + p.z * ca);\n"
     "  float3 n1 = float3(n.x * ca + n.z * sa, n.y, -n.x * sa + n.z * ca);\n"
     "  float3 p2 = float3(p1.x, p1.y * cb - p1.z * sb, p1.y * sb + p1.z * cb);\n"
     "  float3 n2 = float3(n1.x, n1.y * cb - n1.z * sb, n1.y * sb + n1.z * cb);\n"
     "  float z = p2.z + 2.35;\n"
     "  float fov = 1.65;\n"
     "  float4 clip = float4((p2.x * fov) / max(u.aspect, 0.2), p2.y * fov, (z - 0.5) / 5.0, z);\n"
     "  VOut o;\n"
     "  o.pos = clip;\n"
     "  o.nrm = normalize(n2);\n"
     "  o.wpos = p2;\n"
     "  o.uv = float2(fu, fv);\n"
     "  return o;\n"
     "}\n"
     "fragment float4 torus_fs(VOut in [[stage_in]], constant U &u [[buffer(0)]]) {\n"
     "  float3 N = normalize(in.nrm);\n"
     "  float3 L1 = normalize(float3(0.6, 0.8, 0.9));\n"
     "  float3 L2 = normalize(float3(-0.7, -0.4, 0.5));\n"
     "  float3 V = normalize(float3(0.0, 0.0, 2.35) - in.wpos);\n"
     "  float diff1 = max(dot(N, L1), 0.0);\n"
     "  float diff2 = max(dot(N, L2), 0.0);\n"
     "  float3 H = normalize(L1 + V);\n"
     "  float spec = pow(max(dot(N, H), 0.0), 42.0);\n"
     "  float rim = pow(1.0 - max(dot(N, V), 0.0), 2.8);\n"
     "  float stripe = 0.82 + 0.18 * sin(in.uv.x * 37.699 + u.timeSec * 3.0);\n"
     "  float3 baseCol = mix(u.accent.rgb, float3(0.95, 0.98, 1.0), 0.15 + 0.15 * u.turbo) * stripe;\n"
     "  float3 col = baseCol * (0.20 + 0.78 * diff1) + float3(0.18, 0.30, 0.55) * (0.35 * diff2);\n"
     "  col += float3(1.0, 0.98, 0.95) * (0.55 * spec) + u.accent.rgb * (0.55 * rim);\n"
     "  return float4(clamp(col, 0.0, 1.0), 1.0);\n"
     "}\n";

/* --- Embedded CAMetalLayer 3D Subview --- */

@interface DemoMetal3DView : NSView {
    CAMetalLayer *_metalLayer;
    id<MTLDevice> _device;
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _pso;
    id<MTLDepthStencilState> _dss;
    id<MTLTexture> _depthTex;
    NSUInteger _depthW;
    NSUInteger _depthH;
    float _angle;
    float _timeSec;
    float _turbo;
    int _themeIdx;
}
- (void)setThemeIndex:(int)idx;
- (void)pulseTurbo;
- (void)renderFrame;
@end

@implementation DemoMetal3DView

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        self.identifier = @"metal_3d_canvas";
        self.wantsLayer = YES;
        _device = MTLCreateSystemDefaultDevice();
        _metalLayer = [CAMetalLayer layer];
        _metalLayer.device = _device;
        _metalLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        _metalLayer.framebufferOnly = NO;
        self.layer = _metalLayer;

        if (_device) {
            _queue = [_device newCommandQueue];
            NSError *err = nil;
            id<MTLLibrary> lib = [_device newLibraryWithSource:kDemo3DMSL options:nil error:&err];
            if (lib) {
                id<MTLFunction> vs = [lib newFunctionWithName:@"torus_vs"];
                id<MTLFunction> fs = [lib newFunctionWithName:@"torus_fs"];
                MTLRenderPipelineDescriptor *pd = [[MTLRenderPipelineDescriptor alloc] init];
                pd.vertexFunction = vs;
                pd.fragmentFunction = fs;
                pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
                pd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
                _pso = [_device newRenderPipelineStateWithDescriptor:pd error:&err];
                DEMO_RELEASE(pd);
                DEMO_RELEASE(vs);
                DEMO_RELEASE(fs);
                DEMO_RELEASE(lib);
            }
            MTLDepthStencilDescriptor *dd = [[MTLDepthStencilDescriptor alloc] init];
            dd.depthCompareFunction = MTLCompareFunctionLess;
            dd.depthWriteEnabled = YES;
            _dss = [_device newDepthStencilStateWithDescriptor:dd];
            DEMO_RELEASE(dd);
        }
    }
    return self;
}

- (void)dealloc
{
    DEMO_RELEASE(_depthTex);
    DEMO_RELEASE(_dss);
    DEMO_RELEASE(_pso);
    DEMO_RELEASE(_queue);
    DEMO_RELEASE(_device);
    DEMO_SUPER_DEALLOC();
}

- (void)setThemeIndex:(int)idx { _themeIdx = idx; }
- (void)pulseTurbo { _turbo = 1.0f; }

- (void)renderFrame
{
    if (!_device || !_queue || !_pso || !_metalLayer) return;
    id<CAMetalDrawable> drawable = [_metalLayer nextDrawable];
    if (!drawable || !drawable.texture) return;

    NSUInteger w = drawable.texture.width;
    NSUInteger h = drawable.texture.height;
    if (w == 0 || h == 0) return;

    if (!_depthTex || _depthW != w || _depthH != h) {
        DEMO_RELEASE(_depthTex);
        MTLTextureDescriptor *dtd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
                                                                                       width:w
                                                                                      height:h
                                                                                   mipmapped:NO];
        dtd.storageMode = MTLStorageModePrivate;
        dtd.usage = MTLTextureUsageRenderTarget;
        _depthTex = [_device newTextureWithDescriptor:dtd];
        _depthW = w;
        _depthH = h;
    }

    _timeSec += 0.016f;
    _angle += 0.028f + 0.06f * _turbo;
    _turbo *= 0.94f;

    float accent[4] = { 0.24f, 0.64f, 0.99f, 1.0f };
    if (_themeIdx == 1) {
        accent[0] = 0.96f; accent[1] = 0.42f; accent[2] = 0.64f;
    } else if (_themeIdx == 2) {
        accent[0] = 0.16f; accent[1] = 0.86f; accent[2] = 0.56f;
    }

    DemoMetalUniforms u;
    u.angle = _angle;
    u.timeSec = _timeSec;
    u.aspect = (float)w / (float)h;
    u.turbo = _turbo;
    memcpy(u.accent, accent, sizeof(accent));

    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = drawable.texture;
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.055, 0.072, 0.112, 1.0);
    rpd.depthAttachment.texture = _depthTex;
    rpd.depthAttachment.loadAction = MTLLoadActionClear;
    rpd.depthAttachment.storeAction = MTLStoreActionDontCare;
    rpd.depthAttachment.clearDepth = 1.0;

    id<MTLCommandBuffer> cb = [_queue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
    [enc setRenderPipelineState:_pso];
    if (_dss) [enc setDepthStencilState:_dss];
    [enc setVertexBytes:&u length:sizeof(u) atIndex:0];
    [enc setFragmentBytes:&u length:sizeof(u) atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:(40u * 24u * 6u)];
    [enc endEncoding];
    [cb presentDrawable:drawable];
    [cb commit];
}

@end

/* --- Custom CoreGraphics + CoreText Showcase Canvas View --- */

@interface DemoContentView : NSView
@property (nonatomic) int counter;
@property (nonatomic) int themeIndex;
@end

@implementation DemoContentView

static void demo_draw_ct_line(CGContextRef ctx, NSString *text, NSString *fontName,
                              CGFloat size, CGFloat x, CGFloat y,
                              CGFloat r, CGFloat g, CGFloat b, CGFloat a)
{
    CTFontRef font = CTFontCreateWithName((__bridge CFStringRef)fontName, size, NULL);
    CGColorRef col = CGColorCreateGenericRGB(r, g, b, a);
    NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
    attrs[(id)kCTFontAttributeName] = (__bridge id)font;
    attrs[(id)kCTForegroundColorAttributeName] = (__bridge id)col;
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
    DEMO_RELEASE(as);

    CGContextSaveGState(ctx);
    CGContextSetRGBFillColor(ctx, r, g, b, a);
    CGContextSetTextPosition(ctx, x, y);
    CTLineDraw(line, ctx);
    CGContextRestoreGState(ctx);

    CFRelease(line);
    CGColorRelease(col);
    CFRelease(font);
}

static void demo_fill_rounded(CGContextRef ctx, CGRect rect, CGFloat rad,
                              CGFloat r, CGFloat g, CGFloat b, CGFloat a)
{
    CGPathRef p = CGPathCreateWithRoundedRect(rect, rad, rad, NULL);
    CGContextSetRGBFillColor(ctx, r, g, b, a);
    CGContextAddPath(ctx, p);
    CGContextFillPath(ctx);
    CGPathRelease(p);
}

static void demo_stroke_rounded(CGContextRef ctx, CGRect rect, CGFloat rad, CGFloat lw,
                                CGFloat r, CGFloat g, CGFloat b, CGFloat a)
{
    CGPathRef p = CGPathCreateWithRoundedRect(rect, rad, rad, NULL);
    CGContextSetRGBStrokeColor(ctx, r, g, b, a);
    CGContextSetLineWidth(ctx, lw);
    CGContextAddPath(ctx, p);
    CGContextStrokePath(ctx);
    CGPathRelease(p);
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    if (!ctx) return;

    CGFloat ar = 0.24, ag = 0.64, ab = 0.99;
    if (_themeIndex == 1) { ar = 0.96; ag = 0.42; ab = 0.64; }
    else if (_themeIndex == 2) { ar = 0.16; ag = 0.86; ab = 0.56; }

    /* Top Header Card (CoreGraphics vector + CoreText HarfBuzz Slug Metal MSL). */
    CGRect headerR = CGRectMake(20.0, 444.0, 840.0, 76.0);
    demo_fill_rounded(ctx, headerR, 12.0, 0.125, 0.152, 0.208, 1.0);
    demo_stroke_rounded(ctx, headerR, 12.0, 1.5, ar, ag, ab, 0.72);
    /* Accent status dot */
    CGContextSetRGBFillColor(ctx, ar, ag, ab, 1.0);
    CGContextFillEllipseInRect(ctx, CGRectMake(38.0, 474.0, 16.0, 16.0));

    demo_draw_ct_line(ctx, @"KidoDarwin AppKit + CoreText", @"Inter-Bold", 21.0,
                      66.0, 482.0, 0.96, 0.98, 1.0, 1.0);
    demo_draw_ct_line(ctx, @"HarfBuzz 15.2 Slug Metal MSL  |  Unmodified Standard macOS API  |  Auto-Suisei MCP",
                      @"Inter", 12.5, 66.0, 458.0, 0.66, 0.74, 0.86, 1.0);

    /* Left Panel: Multilingual CoreText Typography Card (EN + ZH + JA). */
    CGRect textCard = CGRectMake(20.0, 214.0, 480.0, 214.0);
    demo_fill_rounded(ctx, textCard, 12.0, 0.112, 0.136, 0.186, 1.0);
    demo_stroke_rounded(ctx, textCard, 12.0, 1.2, 0.28, 0.34, 0.46, 0.85);

    demo_draw_ct_line(ctx, @"MULTILINGUAL HARFBUZZ SLUG METAL MSL", @"JetBrainsMono-Bold", 11.0,
                      36.0, 404.0, ar, ag, ab, 1.0);
    demo_draw_ct_line(ctx, @"Hello 世界 こんにちは", @"Inter-Bold", 26.0,
                      36.0, 364.0, 0.98, 0.99, 1.0, 1.0);
    demo_draw_ct_line(ctx, @"中文测试：零 FreeType 矢量二次贝塞尔实时着色", @"NotoSansSC-Regular", 15.5,
                      36.0, 330.0, 0.88, 0.92, 0.98, 1.0);
    demo_draw_ct_line(ctx, @"日本語テスト：滑らかなアンチエイリアス文字描画", @"NotoSansJP-Regular", 15.5,
                      36.0, 300.0, 0.88, 0.92, 0.98, 1.0);
    demo_draw_ct_line(ctx, @"Mono: 0xDEADBEEF -> 60.0 FPS  [Inter + Noto CJK]", @"JetBrainsMono", 12.5,
                      36.0, 270.0, 0.68, 0.84, 0.76, 1.0);

    /* Crisp CoreGraphics Bezier wave + color swatches inside left card. */
    CGContextSaveGState(ctx);
    CGContextSetRGBStrokeColor(ctx, ar, ag, ab, 0.90);
    CGContextSetLineWidth(ctx, 2.5);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, 36.0, 236.0);
    CGContextAddCurveToPoint(ctx, 110.0, 264.0, 175.0, 212.0, 250.0, 240.0);
    CGContextAddCurveToPoint(ctx, 325.0, 266.0, 390.0, 218.0, 476.0, 244.0);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);

    /* Left Bottom Panel: Interactive AppKit Controls container card. */
    CGRect ctrlCard = CGRectMake(20.0, 20.0, 480.0, 178.0);
    demo_fill_rounded(ctx, ctrlCard, 12.0, 0.112, 0.136, 0.186, 1.0);
    demo_stroke_rounded(ctx, ctrlCard, 12.0, 1.2, 0.28, 0.34, 0.46, 0.85);
    demo_draw_ct_line(ctx, @"INTERACTIVE APPKIT CONTROLS (AUTO-SUISEI #XXXX)", @"JetBrainsMono-Bold", 11.0,
                      36.0, 174.0, ar, ag, ab, 1.0);

    /* Right Panel Frame: Embedded CAMetalLayer 3D Canvas Card. */
    CGRect metalCard = CGRectMake(516.0, 20.0, 344.0, 408.0);
    demo_fill_rounded(ctx, metalCard, 12.0, 0.088, 0.108, 0.152, 1.0);
    demo_stroke_rounded(ctx, metalCard, 12.0, 1.5, ar, ag, ab, 0.65);
    demo_draw_ct_line(ctx, @"EMBEDDED CAMETALLAYER 3D", @"JetBrainsMono-Bold", 11.5,
                      534.0, 404.0, ar, ag, ab, 1.0);
    demo_draw_ct_line(ctx, @"Live Phong Torus (60Hz Metal)", @"Inter", 13.0,
                      534.0, 382.0, 0.86, 0.90, 0.96, 1.0);
    NSString *badge = [NSString stringWithFormat:@"Counter: %d  |  Theme #%d", _counter, _themeIndex];
    demo_draw_ct_line(ctx, badge, @"JetBrainsMono", 12.0,
                      534.0, 34.0, 0.72, 0.80, 0.92, 1.0);
}

@end

/* --- Standard NSApplicationDelegate --- */

@interface DemoAppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate> {
    NSWindow *_window;
    DemoContentView *_contentView;
    DemoMetal3DView *_metalView;
    NSTextField *_statusLabel;
    NSTextField *_inputField;
    NSButton *_boostBtn;
    NSButton *_themeBtn;
    NSTimer *_timer;
    int _counter;
    int _themeIdx;
    int _maxFrames;
    int _frameCount;
}
- (instancetype)initWithMaxFrames:(int)maxFrames;
@end

@implementation DemoAppDelegate

- (instancetype)initWithMaxFrames:(int)maxFrames
{
    self = [super init];
    if (self)
        _maxFrames = maxFrames;
    return self;
}

- (void)dealloc
{
    [_timer invalidate];
    DEMO_RELEASE(_timer);
    DEMO_RELEASE(_boostBtn);
    DEMO_RELEASE(_themeBtn);
    DEMO_RELEASE(_inputField);
    DEMO_RELEASE(_statusLabel);
    DEMO_RELEASE(_metalView);
    DEMO_RELEASE(_contentView);
    DEMO_RELEASE(_window);
    DEMO_SUPER_DEALLOC();
}

- (NSString *)themeName
{
    if (_themeIdx == 1) return @"Sakura";
    if (_themeIdx == 2) return @"Emerald";
    return @"Ocean";
}

- (void)syncStatus
{
    NSString *s = [NSString stringWithFormat:@"Clicks: %d | Theme: %@", _counter, [self themeName]];
    _statusLabel.stringValue = s;
    _contentView.counter = _counter;
    _contentView.themeIndex = _themeIdx;
    [_contentView setNeedsDisplay:YES];
    [_metalView setThemeIndex:_themeIdx];
}

- (void)onBoostClick:(id)sender
{
    (void)sender;
    _counter++;
    [_metalView pulseTurbo];
    [self syncStatus];
    printf("kido-appkit-demo: boost counter=%d theme=%s\n", _counter, [self themeName].UTF8String);
    fflush(stdout);
}

- (void)onThemeClick:(id)sender
{
    (void)sender;
    _themeIdx = (_themeIdx + 1) % 3;
    NSColor *acc = (_themeIdx == 1)
                       ? [NSColor colorWithRed:0.86 green:0.28 blue:0.52 alpha:1.0]
                       : (_themeIdx == 2)
                             ? [NSColor colorWithRed:0.12 green:0.68 blue:0.44 alpha:1.0]
                             : [NSColor colorWithRed:0.18 green:0.52 blue:0.92 alpha:1.0];
    _boostBtn.bezelColor = acc;
    [self syncStatus];
    printf("kido-appkit-demo: cycle counter=%d theme=%s\n", _counter, [self themeName].UTF8String);
    fflush(stdout);
}

- (void)onTimerTick:(NSTimer *)t
{
    (void)t;
    [_metalView renderFrame];
    _frameCount++;
    if (_maxFrames > 0 && _frameCount >= _maxFrames)
        [NSApp stop:nil];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
    (void)notification;

    /* Standard macOS main menu bar. */
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *appItem = [mainMenu addItemWithTitle:@"App" action:NULL keyEquivalent:@""];
    NSMenu *appSub = [[NSMenu alloc] initWithTitle:@"KidoAppKitDemo"];
    [appSub addItemWithTitle:@"Quit KidoAppKitDemo" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appSub;
    [NSApp setMainMenu:mainMenu];
    DEMO_RELEASE(appSub);
    DEMO_RELEASE(mainMenu);

    NSRect contentRect = NSMakeRect(140.0, 110.0, 880.0, 540.0);
    NSWindowStyleMask mask = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    _window = [[NSWindow alloc] initWithContentRect:contentRect
                                          styleMask:mask
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = @"Kido AppKit - Hello 世界 こんにちは";
    _window.delegate = self;
    _window.backgroundColor = [NSColor colorWithRed:0.078 green:0.094 blue:0.130 alpha:1.0];

    _contentView = [[DemoContentView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 880.0, 540.0)];
    _window.contentView = _contentView;

    _statusLabel = DEMO_RETAIN([NSTextField labelWithString:@"Clicks: 0 | Theme: Ocean"]);
    _statusLabel.identifier = @"status_label";
    _statusLabel.frame = NSMakeRect(36.0, 134.0, 444.0, 26.0);
    _statusLabel.font = [NSFont systemFontOfSize:14.5 weight:NSFontWeightSemibold];
    _statusLabel.textColor = [NSColor whiteColor];
    [_contentView addSubview:_statusLabel];

    _inputField = DEMO_RETAIN([NSTextField textFieldWithString:@"Hello 世界 こんにちは"]);
    _inputField.identifier = @"greeting_input";
    _inputField.placeholderString = @"Type greeting...";
    _inputField.frame = NSMakeRect(36.0, 92.0, 444.0, 34.0);
    _inputField.font = [NSFont systemFontOfSize:14.5];
    _inputField.delegate = self;
    [_contentView addSubview:_inputField];

    _boostBtn = DEMO_RETAIN([NSButton buttonWithTitle:@"Boost Counter (+1)"
                                               target:self
                                               action:@selector(onBoostClick:)]);
    _boostBtn.identifier = @"boost_btn";
    _boostBtn.frame = NSMakeRect(36.0, 38.0, 214.0, 40.0);
    _boostBtn.bezelColor = [NSColor colorWithRed:0.18 green:0.52 blue:0.92 alpha:1.0];
    _boostBtn.font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightSemibold];
    [_contentView addSubview:_boostBtn];

    _themeBtn = DEMO_RETAIN([NSButton buttonWithTitle:@"Cycle Theme 切换テーマ"
                                               target:self
                                               action:@selector(onThemeClick:)]);
    _themeBtn.identifier = @"theme_btn";
    _themeBtn.frame = NSMakeRect(266.0, 38.0, 214.0, 40.0);
    _themeBtn.font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightMedium];
    [_contentView addSubview:_themeBtn];

    _metalView = [[DemoMetal3DView alloc] initWithFrame:NSMakeRect(532.0, 62.0, 312.0, 308.0)];
    [_contentView addSubview:_metalView];

    [_window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [_metalView renderFrame];
    [_window display];

    _timer = DEMO_RETAIN([NSTimer scheduledTimerWithTimeInterval:(1.0 / 60.0)
                                                          target:self
                                                        selector:@selector(onTimerTick:)
                                                        userInfo:nil
                                                         repeats:YES]);
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender
{
    (void)sender;
    return YES;
}

@end

int main(int argc, char **argv)
{
    @autoreleasepool {
        int maxFrames = 0;
        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--frames") == 0 && i + 1 < argc)
                maxFrames = atoi(argv[++i]);
        }

        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        DemoAppDelegate *del = [[DemoAppDelegate alloc] initWithMaxFrames:maxFrames];
        app.delegate = del;
        [app run];
        DEMO_RELEASE(del);
    }
    return 0;
}
