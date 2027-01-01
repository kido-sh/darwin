/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: MIT
 */
#import "KidoVirtioMetalTestCommon.h"
#import "KidoVirtioMTLGLIR.h"
#include <dlfcn.h>
#include <pthread.h>

/* --- Live OpenGL GLIR capture helpers (host test only, dynamic dlopen) --- */

typedef struct KvmCapturedGLIR {
    NSData *rawIR;
    NSUInteger fnType;
    uint32_t tag;
} KvmCapturedGLIR;

static IMP gOrigGLIRCaptureIMP = NULL;
static KvmCapturedGLIR gCapturedBlobs[16];
static size_t gCapturedCount = 0u;

static id
KvmCaptureGLIRTrampoline(id self, SEL _cmd, const void *ir, id inputsDesc, NSUInteger fnType)
{
    if (ir && gCapturedCount < 16u) {
        uint32_t byteLen = 0u;
        memcpy(&byteLen, ir, sizeof(byteLen));
        if (byteLen >= 4u && byteLen <= KVM_GLIR_MAX_BYTES) {
            uint32_t tag = 0u;
            memcpy(&tag, (const uint8_t *)ir + 4u, sizeof(tag));
            NSData *copy = [[NSData alloc] initWithBytes:ir length:(size_t)byteLen + 4u];
            gCapturedBlobs[gCapturedCount].rawIR = copy;
            gCapturedBlobs[gCapturedCount].fnType = fnType;
            gCapturedBlobs[gCapturedCount].tag = tag;
            gCapturedCount++;
        }
    }
    return ((id (*)(id, SEL, const void *, id, NSUInteger))gOrigGLIRCaptureIMP)(
        self, _cmd, ir, inputsDesc, fnType);
}

static void
KvmClearCapturedBlobs(void)
{
    for (size_t i = 0u; i < gCapturedCount; i++) {
        KVM_RELEASE(gCapturedBlobs[i].rawIR);
        gCapturedBlobs[i].rawIR = nil;
        gCapturedBlobs[i].fnType = 0u;
        gCapturedBlobs[i].tag = 0u;
    }
    gCapturedCount = 0u;
}

static BOOL
KvmCaptureLiveOpenGLGLIR(void)
{
    void *glLib = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_LAZY | RTLD_LOCAL);
    void *mtlLib = dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_LAZY | RTLD_LOCAL);
    if (!glLib || !mtlLib)
        return NO;

    Class baseMtlDev = objc_getClass("_MTLDevice");
    if (!baseMtlDev)
        return NO;
    SEL glirSel = sel_registerName("newFunctionWithGLCoreIR:inputsDescription:functionType:");
    Method glirMethod = class_getInstanceMethod(baseMtlDev, glirSel);
    if (!glirMethod)
        return NO;

    typedef int (*CGLChoosePFn)(const int *, void **, int *);
    typedef int (*CGLCreateCtxFn)(void *, void *, void **);
    typedef int (*CGLDestroyPFFn)(void *);
    typedef int (*CGLSetCtxFn)(void *);
    typedef int (*CGLDestroyCtxFn)(void *);
    typedef void (*GLGenFn)(int, unsigned int *);
    typedef void (*GLBindFn)(unsigned int, unsigned int);
    typedef void (*GLTexImage2DFn)(unsigned int, int, int, int, int, int, unsigned int, unsigned int, const void *);
    typedef void (*GLTexParamiFn)(unsigned int, unsigned int, int);
    typedef void (*GLFbTex2DFn)(unsigned int, unsigned int, unsigned int, unsigned int, int);
    typedef void (*GLDrawBufsFn)(int, const unsigned int *);
    typedef void (*GLViewportFn)(int, int, int, int);
    typedef void (*GLEnableFn)(unsigned int);
    typedef void (*GLBeginFn)(unsigned int);
    typedef void (*GLEndFn)(void);
    typedef void (*GLColor3fFn)(float, float, float);
    typedef void (*GLNormal3fFn)(float, float, float);
    typedef void (*GLTexCoord2fFn)(float, float);
    typedef void (*GLVertex3fFn)(float, float, float);
    typedef void (*GLFinishFn)(void);
    typedef unsigned int (*GLCreateShaderFn)(unsigned int);
    typedef void (*GLShaderSourceFn)(unsigned int, int, const char *const *, const int *);
    typedef void (*GLCompileShaderFn)(unsigned int);
    typedef unsigned int (*GLCreateProgramFn)(void);
    typedef void (*GLAttachShaderFn)(unsigned int, unsigned int);
    typedef void (*GLLinkProgramFn)(unsigned int);
    typedef void (*GLUseProgramFn)(unsigned int);
    typedef unsigned int (*GLGetUBOIdxFn)(unsigned int, const char *);
    typedef void (*GLUBOBindFn)(unsigned int, unsigned int, unsigned int);
    typedef void (*GLBindBufBaseFn)(unsigned int, unsigned int, unsigned int);
    typedef void (*GLBufDataFn)(unsigned int, ptrdiff_t, const void *, unsigned int);
    typedef int (*GLGetUniLocFn)(unsigned int, const char *);
    typedef void (*GLUni1iFn)(int, int);
    typedef void (*GLActiveTexFn)(unsigned int);
    typedef void (*GLGenVAOFn)(int, unsigned int *);
    typedef void (*GLBindVAOFn)(unsigned int);
    typedef void (*GLEnableVAAFn)(unsigned int);
    typedef void (*GLVAPtrFn)(unsigned int, int, unsigned int, unsigned char, int, const void *);
    typedef void (*GLDrawArraysInstFn)(unsigned int, int, int, int);

    CGLChoosePFn pChoosePF = (CGLChoosePFn)dlsym(glLib, "CGLChoosePixelFormat");
    CGLCreateCtxFn pCreateCtx = (CGLCreateCtxFn)dlsym(glLib, "CGLCreateContext");
    CGLDestroyPFFn pDestroyPF = (CGLDestroyPFFn)dlsym(glLib, "CGLDestroyPixelFormat");
    CGLSetCtxFn pSetCtx = (CGLSetCtxFn)dlsym(glLib, "CGLSetCurrentContext");
    CGLDestroyCtxFn pDestroyCtx = (CGLDestroyCtxFn)dlsym(glLib, "CGLDestroyContext");
    GLGenFn pGenFB = (GLGenFn)dlsym(glLib, "glGenFramebuffers");
    GLBindFn pBindFB = (GLBindFn)dlsym(glLib, "glBindFramebuffer");
    GLGenFn pGenTex = (GLGenFn)dlsym(glLib, "glGenTextures");
    GLBindFn pBindTex = (GLBindFn)dlsym(glLib, "glBindTexture");
    GLTexImage2DFn pTexImg2D = (GLTexImage2DFn)dlsym(glLib, "glTexImage2D");
    GLTexParamiFn pTexParami = (GLTexParamiFn)dlsym(glLib, "glTexParameteri");
    GLFbTex2DFn pFbTex2D = (GLFbTex2DFn)dlsym(glLib, "glFramebufferTexture2D");
    GLDrawBufsFn pDrawBufs = (GLDrawBufsFn)dlsym(glLib, "glDrawBuffers");
    GLViewportFn pViewport = (GLViewportFn)dlsym(glLib, "glViewport");
    GLEnableFn pEnable = (GLEnableFn)dlsym(glLib, "glEnable");
    GLBeginFn pBegin = (GLBeginFn)dlsym(glLib, "glBegin");
    GLEndFn pEnd = (GLEndFn)dlsym(glLib, "glEnd");
    GLColor3fFn pColor3f = (GLColor3fFn)dlsym(glLib, "glColor3f");
    GLNormal3fFn pNormal3f = (GLNormal3fFn)dlsym(glLib, "glNormal3f");
    GLTexCoord2fFn pTexCoord2f = (GLTexCoord2fFn)dlsym(glLib, "glTexCoord2f");
    GLVertex3fFn pVertex3f = (GLVertex3fFn)dlsym(glLib, "glVertex3f");
    GLFinishFn pFinish = (GLFinishFn)dlsym(glLib, "glFinish");
    GLCreateShaderFn pCreateShader = (GLCreateShaderFn)dlsym(glLib, "glCreateShader");
    GLShaderSourceFn pShaderSrc = (GLShaderSourceFn)dlsym(glLib, "glShaderSource");
    GLCompileShaderFn pCompileShader = (GLCompileShaderFn)dlsym(glLib, "glCompileShader");
    GLCreateProgramFn pCreateProg = (GLCreateProgramFn)dlsym(glLib, "glCreateProgram");
    GLAttachShaderFn pAttachShader = (GLAttachShaderFn)dlsym(glLib, "glAttachShader");
    GLLinkProgramFn pLinkProg = (GLLinkProgramFn)dlsym(glLib, "glLinkProgram");
    GLUseProgramFn pUseProg = (GLUseProgramFn)dlsym(glLib, "glUseProgram");
    GLGetUBOIdxFn pGetUBOIdx = (GLGetUBOIdxFn)dlsym(glLib, "glGetUniformBlockIndex");
    GLUBOBindFn pUBOBind = (GLUBOBindFn)dlsym(glLib, "glUniformBlockBinding");
    GLGenFn pGenBuf = (GLGenFn)dlsym(glLib, "glGenBuffers");
    GLBindFn pBindBuf = (GLBindFn)dlsym(glLib, "glBindBuffer");
    GLBindBufBaseFn pBindBufBase = (GLBindBufBaseFn)dlsym(glLib, "glBindBufferBase");
    GLBufDataFn pBufData = (GLBufDataFn)dlsym(glLib, "glBufferData");
    GLGetUniLocFn pGetUniLoc = (GLGetUniLocFn)dlsym(glLib, "glGetUniformLocation");
    GLUni1iFn pUni1i = (GLUni1iFn)dlsym(glLib, "glUniform1i");
    GLActiveTexFn pActiveTex = (GLActiveTexFn)dlsym(glLib, "glActiveTexture");
    GLGenVAOFn pGenVAO = (GLGenVAOFn)dlsym(glLib, "glGenVertexArrays");
    GLBindVAOFn pBindVAO = (GLBindVAOFn)dlsym(glLib, "glBindVertexArray");
    GLEnableVAAFn pEnableVAA = (GLEnableVAAFn)dlsym(glLib, "glEnableVertexAttribArray");
    GLVAPtrFn pVAPtr = (GLVAPtrFn)dlsym(glLib, "glVertexAttribPointer");
    GLDrawArraysInstFn pDrawInst = (GLDrawArraysInstFn)dlsym(glLib, "glDrawArraysInstanced");

    if (!pChoosePF || !pCreateCtx || !pDestroyPF || !pSetCtx || !pDestroyCtx ||
        !pGenFB || !pBindFB || !pGenTex || !pBindTex || !pTexImg2D || !pFbTex2D ||
        !pViewport || !pEnable || !pBegin || !pEnd || !pVertex3f || !pFinish ||
        !pCreateShader || !pShaderSrc || !pCompileShader || !pCreateProg ||
        !pAttachShader || !pLinkProg || !pUseProg || !pGetUBOIdx || !pUBOBind ||
        !pGenBuf || !pBindBuf || !pBindBufBase || !pBufData || !pGetUniLoc ||
        !pUni1i || !pActiveTex || !pGenVAO || !pBindVAO || !pEnableVAA || !pVAPtr ||
        !pDrawInst || !pTexParami || !pDrawBufs) {
        return NO;
    }

    KvmClearCapturedBlobs();
    gOrigGLIRCaptureIMP = method_setImplementation(glirMethod, (IMP)KvmCaptureGLIRTrampoline);

    /* 1. GL 2.1 Fixed-Function lit + textured triangle (tag=1 VS, tag=2 FS). */
    const int attrs21[] = { 73 /* kCGLPFAAccelerated */, 8 /* ColorSize */, 32, 12 /* DepthSize */, 24, 0 };
    void *pf = NULL;
    int npix = 0;
    if (pChoosePF(attrs21, &pf, &npix) == 0 && pf) {
        void *ctx = NULL;
        if (pCreateCtx(pf, NULL, &ctx) == 0 && ctx) {
            pSetCtx(ctx);
            unsigned int fbo = 0, tex = 0;
            pGenFB(1, &fbo);
            pBindFB(0x8D40u /* GL_FRAMEBUFFER */, fbo);
            pGenTex(1, &tex);
            pBindTex(0x0DE1u /* GL_TEXTURE_2D */, tex);
            pTexImg2D(0x0DE1u, 0, 0x8058 /* GL_RGBA8 */, 32, 32, 0, 0x1908u /* GL_RGBA */, 0x1401u /* GL_UNSIGNED_BYTE */, NULL);
            pFbTex2D(0x8D40u, 0x8CE0u /* GL_COLOR_ATTACHMENT0 */, 0x0DE1u, tex, 0);
            pViewport(0, 0, 32, 32);
            pEnable(0x0B50u /* GL_LIGHTING */);
            pEnable(0x4000u /* GL_LIGHT0 */);
            pEnable(0x0DE1u /* GL_TEXTURE_2D */);
            pBegin(0x0004u /* GL_TRIANGLES */);
            if (pColor3f) pColor3f(1.0f, 0.5f, 0.25f);
            if (pNormal3f) pNormal3f(0.0f, 0.0f, 1.0f);
            if (pTexCoord2f) pTexCoord2f(0.0f, 0.0f);
            pVertex3f(-0.5f, -0.5f, 0.0f);
            if (pTexCoord2f) pTexCoord2f(1.0f, 0.0f);
            pVertex3f(0.5f, -0.5f, 0.0f);
            if (pTexCoord2f) pTexCoord2f(0.5f, 1.0f);
            pVertex3f(0.0f, 0.5f, 0.0f);
            pEnd();
            pFinish();
            pSetCtx(NULL);
            pDestroyCtx(ctx);
        }
        pDestroyPF(pf);
    }

    /* 2. GL 4.1 Core UBO + MRT + sampler2D + samplerCube + sampler2DShadow + flat int (tag=3). */
    const int attrs41[] = {
        73 /* kCGLPFAAccelerated */,
        99 /* kCGLPFAOpenGLProfile */, 0x4100 /* kCGLOGLPVersion_GL4_Core */,
        8 /* ColorSize */, 32, 0
    };
    pf = NULL;
    npix = 0;
    if (pChoosePF(attrs41, &pf, &npix) == 0 && pf) {
        void *ctx = NULL;
        if (pCreateCtx(pf, NULL, &ctx) == 0 && ctx) {
            pSetCtx(ctx);
            unsigned int fbo = 0, tex0 = 0, tex1 = 0, depthTex = 0, cubeTex = 0;
            pGenFB(1, &fbo);
            pBindFB(0x8D40u, fbo);
            pGenTex(1, &tex0);
            pBindTex(0x0DE1u, tex0);
            pTexImg2D(0x0DE1u, 0, 0x8058, 32, 32, 0, 0x1908u, 0x1401u, NULL);
            pGenTex(1, &tex1);
            pBindTex(0x0DE1u, tex1);
            pTexImg2D(0x0DE1u, 0, 0x8058, 32, 32, 0, 0x1908u, 0x1401u, NULL);
            pFbTex2D(0x8D40u, 0x8CE0u, 0x0DE1u, tex0, 0);
            pFbTex2D(0x8D40u, 0x8CE1u, 0x0DE1u, tex1, 0);
            const unsigned int bufs[2] = { 0x8CE0u, 0x8CE1u };
            pDrawBufs(2, bufs);

            pGenTex(1, &depthTex);
            pBindTex(0x0DE1u, depthTex);
            pTexImg2D(0x0DE1u, 0, 0x81A6 /* GL_DEPTH_COMPONENT24 */, 16, 16, 0, 0x1902u, 0x1405u, NULL);
            pTexParami(0x0DE1u, 0x884Cu /* GL_TEXTURE_COMPARE_MODE */, 0x884E /* GL_COMPARE_REF_TO_TEXTURE */);

            pGenTex(1, &cubeTex);
            pBindTex(0x8513u /* GL_TEXTURE_CUBE_MAP */, cubeTex);
            for (unsigned int f = 0; f < 6u; f++) {
                pTexImg2D(0x8515u + f, 0, 0x8058, 8, 8, 0, 0x1908u, 0x1401u, NULL);
            }

            const char *vsSrc =
                "#version 410 core\n"
                "layout(location = 0) in vec3 a_pos;\n"
                "layout(location = 1) in vec2 a_uv;\n"
                "layout(std140) uniform SceneUBO { mat4 mvp; vec4 color; };\n"
                "uniform vec4 u_bias;\n"
                "out vec2 v_uv;\n"
                "out vec3 v_dir;\n"
                "flat out int v_id;\n"
                "void main() {\n"
                "  v_uv = a_uv;\n"
                "  v_dir = a_pos;\n"
                "  v_id = gl_VertexID - 2;\n"
                "  gl_Position = mvp * vec4(a_pos, 1.0) + u_bias;\n"
                "}\n";
            const char *fsSrc =
                "#version 410 core\n"
                "layout(std140) uniform SceneUBO { mat4 mvp; vec4 color; };\n"
                "uniform vec4 u_scale;\n"
                "uniform sampler2D u_albedo;\n"
                "uniform samplerCube u_env;\n"
                "uniform sampler2DShadow u_shadow;\n"
                "in vec2 v_uv;\n"
                "in vec3 v_dir;\n"
                "flat in int v_id;\n"
                "layout(location = 0) out vec4 o_col0;\n"
                "layout(location = 1) out vec4 o_col1;\n"
                "void main() {\n"
                "  if (v_uv.x < 0.0) discard;\n"
                "  vec4 a = texture(u_albedo, v_uv);\n"
                "  vec4 e = texture(u_env, v_dir);\n"
                "  float sh = texture(u_shadow, vec3(v_uv, 0.5));\n"
                "  o_col0 = (a + e) * color * u_scale * sh;\n"
                "  o_col1 = vec4(float(v_id), 0.0, 0.0, 1.0);\n"
                "}\n";

            unsigned int vs = pCreateShader(0x8B31u /* GL_VERTEX_SHADER */);
            pShaderSrc(vs, 1, &vsSrc, NULL);
            pCompileShader(vs);
            unsigned int fs = pCreateShader(0x8B30u /* GL_FRAGMENT_SHADER */);
            pShaderSrc(fs, 1, &fsSrc, NULL);
            pCompileShader(fs);
            unsigned int prog = pCreateProg();
            pAttachShader(prog, vs);
            pAttachShader(prog, fs);
            pLinkProg(prog);
            pUseProg(prog);

            unsigned int blk = pGetUBOIdx(prog, "SceneUBO");
            pUBOBind(prog, blk, 0u);
            unsigned int ubo = 0, vao = 0, vbo = 0;
            pGenBuf(1, &ubo);
            pBindBufBase(0x8A11u /* GL_UNIFORM_BUFFER */, 0u, ubo);
            float uboData[20] = { 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1, 1,1,1,1 };
            pBufData(0x8A11u, (ptrdiff_t)sizeof(uboData), uboData, 0x88E4u /* GL_STATIC_DRAW */);
            pUni1i(pGetUniLoc(prog, "u_albedo"), 0);
            pUni1i(pGetUniLoc(prog, "u_env"), 1);
            pUni1i(pGetUniLoc(prog, "u_shadow"), 2);
            pActiveTex(0x84C0u); pBindTex(0x0DE1u, tex0);
            pActiveTex(0x84C1u); pBindTex(0x8513u, cubeTex);
            pActiveTex(0x84C2u); pBindTex(0x0DE1u, depthTex);

            pGenVAO(1, &vao);
            pBindVAO(vao);
            pGenBuf(1, &vbo);
            pBindBuf(0x8892u /* GL_ARRAY_BUFFER */, vbo);
            float verts[15] = { -0.5f,-0.5f,0, 0,0,  0.5f,-0.5f,0, 1,0,  0,0.5f,0, 0.5f,1 };
            pBufData(0x8892u, (ptrdiff_t)sizeof(verts), verts, 0x88E4u);
            pEnableVAA(0u);
            pVAPtr(0u, 3, 0x1406u /* GL_FLOAT */, 0, 20, (const void *)0);
            pEnableVAA(1u);
            pVAPtr(1u, 2, 0x1406u, 0, 20, (const void *)12);
            pDrawInst(0x0004u, 0, 3, 2);
            pFinish();
            pSetCtx(NULL);
            pDestroyCtx(ctx);
        }
        pDestroyPF(pf);
    }

    method_setImplementation(glirMethod, gOrigGLIRCaptureIMP);
    gOrigGLIRCaptureIMP = NULL;
    return gCapturedCount >= 4u;
}

static KidoVirtioMTLArgument *
KvmFindArgByName(NSArray *args, const char *name)
{
    NSString *target = [NSString stringWithUTF8String:name];
    NSUInteger count = args ? [args count] : 0u;
    for (NSUInteger i = 0u; i < count; i++) {
        KidoVirtioMTLArgument *a = (KidoVirtioMTLArgument *)[args objectAtIndex:i];
        if ([[a name] isEqualToString:target])
            return a;
    }
    return nil;
}

/* --- Multi-threaded concurrent GLIR lowering worker --- */

typedef struct KvmGLIRThreadCtx {
    KVM_UNSAFE KidoVirtioMTLDevice *device;
    const void *irBytes;
    NSUInteger fnType;
    BOOL ok;
} KvmGLIRThreadCtx;

static void *
KvmGLIRConcurrentWorker(void *arg)
{
    KvmGLIRThreadCtx *tc = (KvmGLIRThreadCtx *)arg;
    @autoreleasepool {
        tc->ok = YES;
        for (int iter = 0; iter < 4; iter++) {
            KidoVirtioMTLGLIRFunction *fn =
                [tc->device newFunctionWithGLCoreIR:tc->irBytes
                                  inputsDescription:nil
                                       functionType:tc->fnType];
            if (!fn || ![[fn name] isEqualToString:@"#main"] ||
                [fn functionType] != tc->fnType ||
                [[fn bitcodeData] length] < 88u) {
                tc->ok = NO;
            }
            KVM_RELEASE(fn);
        }
    }
    return NULL;
}

/* --- Unit Tests --- */

static void
testGLIRMetadataReflectionSynthesis(void)
{
    @autoreleasepool {
        const char *vsIR =
            "!12 = !{i32 4, !\"air.buffer\", !\"air.buffer_size\", i32 48, !\"air.location_index\", i32 0, i32 1, !\"air.read\"}\n"
            "!13 = !{i32 5, !\"air.buffer\", !\"air.buffer_size\", i32 80, !\"air.location_index\", i32 18, i32 1, !\"air.read\"}\n"
            "!14 = !{i32 6, !\"air.buffer\", !\"air.location_index\", i32 21, i32 1, !\"air.read_write\"}\n"
            "!15 = !{i32 7, !\"air.buffer\", !\"air.location_index\", i32 4, i32 1, !\"air.arg_name\", !\"explicitBuf\", !\"air.arg_unused\"}\n";
        NSArray *vsArgs = KidoVirtioMTLParseAIRTextReflection(vsIR, KVM_FN_TYPE_VERTEX);
        assert([vsArgs count] == 4u);

        KidoVirtioMTLArgument *u = KvmFindArgByName(vsArgs, "vs_uniform_buffer");
        assert(u != nil && [u type] == KVM_MTL_ARG_TYPE_BUFFER && [u index] == 0u);
        assert([u bufferDataSize] == 48u && [u isActive] == YES && [u access] == KVM_MTL_ACCESS_READ_ONLY);

        KidoVirtioMTLArgument *ubo0 = KvmFindArgByName(vsArgs, "vs_ubo_0");
        assert(ubo0 != nil && [ubo0 type] == KVM_MTL_ARG_TYPE_BUFFER && [ubo0 index] == 18u);
        assert([ubo0 bufferDataSize] == 80u);

        KidoVirtioMTLArgument *ubo3 = KvmFindArgByName(vsArgs, "vs_ubo_3");
        assert(ubo3 != nil && [ubo3 index] == 21u && [ubo3 access] == KVM_MTL_ACCESS_READ_WRITE);

        KidoVirtioMTLArgument *exp = KvmFindArgByName(vsArgs, "explicitBuf");
        assert(exp != nil && [exp index] == 4u && [exp isActive] == NO);
        KVM_RELEASE(vsArgs);

        const char *fsIR =
            "!9 = !{i32 4, !\"air.buffer\", !\"air.buffer_size\", i32 48, !\"air.location_index\", i32 0, i32 1, !\"air.read\"}\n"
            "!10 = !{i32 5, !\"air.buffer\", !\"air.buffer_size\", i32 80, !\"air.location_index\", i32 2, i32 1, !\"air.read\"}\n"
            "!11 = !{i32 6, !\"air.texture\", !\"air.location_index\", i32 0, i32 1, !\"air.sample\", !\"air.arg_type_name\", !\"texture2d<float, sample>\"}\n"
            "!12 = !{i32 7, !\"air.texture\", !\"air.location_index\", i32 1, i32 1, !\"air.sample\", !\"air.arg_type_name\", !\"texturecube<half, sample>\"}\n"
            "!13 = !{i32 8, !\"air.texture\", !\"air.location_index\", i32 2, i32 1, !\"air.sample\", !\"air.arg_type_name\", !\"depth2d<float, sample>\"}\n"
            "!14 = !{i32 9, !\"air.texture\", !\"air.location_index\", i32 3, i32 1, !\"air.read\", !\"air.arg_type_name\", !\"texture2d_array<int, read>\"}\n"
            "!15 = !{i32 10, !\"air.texture\", !\"air.location_index\", i32 4, i32 1, !\"air.write\", !\"air.arg_type_name\", !\"texture3d<uint, write>\"}\n"
            "!16 = !{i32 11, !\"air.sampler\", !\"air.location_index\", i32 0, i32 1}\n"
            "!17 = !{i32 12, !\"air.sampler\", !\"air.location_index\", i32 2, i32 1}\n";
        NSArray *fsArgs = KidoVirtioMTLParseAIRTextReflection(fsIR, KVM_FN_TYPE_FRAGMENT);
        assert([fsArgs count] == 9u);

        KidoVirtioMTLArgument *fu = KvmFindArgByName(fsArgs, "fs_uniform_buffer");
        assert(fu != nil && [fu index] == 0u);
        KidoVirtioMTLArgument *fubo = KvmFindArgByName(fsArgs, "fs_ubo_0");
        assert(fubo != nil && [fubo index] == 2u);

        KidoVirtioMTLArgument *t0 = KvmFindArgByName(fsArgs, "fs_tex_0");
        assert(t0 != nil && [t0 type] == KVM_MTL_ARG_TYPE_TEXTURE && [t0 index] == 0u);
        assert([t0 textureType] == (NSUInteger)MTLTextureType2D && [t0 textureDataType] == KVM_MTL_DATA_TYPE_FLOAT && ![t0 isDepthTexture]);

        KidoVirtioMTLArgument *t1 = KvmFindArgByName(fsArgs, "fs_tex_1");
        assert(t1 != nil && [t1 index] == 1u && [t1 textureType] == (NSUInteger)MTLTextureTypeCube);
        assert([t1 textureDataType] == KVM_MTL_DATA_TYPE_HALF && ![t1 isDepthTexture]);

        KidoVirtioMTLArgument *t2 = KvmFindArgByName(fsArgs, "fs_tex_2");
        assert(t2 != nil && [t2 index] == 2u && [t2 isDepthTexture] == YES && [t2 textureDataType] == KVM_MTL_DATA_TYPE_FLOAT);

        KidoVirtioMTLArgument *t3 = KvmFindArgByName(fsArgs, "fs_tex_3");
        assert(t3 != nil && [t3 index] == 3u && [t3 textureType] == (NSUInteger)MTLTextureType2DArray && [t3 textureDataType] == KVM_MTL_DATA_TYPE_INT);

        KidoVirtioMTLArgument *t4 = KvmFindArgByName(fsArgs, "fs_tex_4");
        assert(t4 != nil && [t4 index] == 4u && [t4 textureType] == (NSUInteger)MTLTextureType3D && [t4 textureDataType] == KVM_MTL_DATA_TYPE_UINT && [t4 access] == KVM_MTL_ACCESS_WRITE_ONLY);

        KidoVirtioMTLArgument *s0 = KvmFindArgByName(fsArgs, "fs_smp_0");
        assert(s0 != nil && [s0 type] == KVM_MTL_ARG_TYPE_SAMPLER && [s0 index] == 0u);
        KidoVirtioMTLArgument *s2 = KvmFindArgByName(fsArgs, "fs_smp_2");
        assert(s2 != nil && [s2 type] == KVM_MTL_ARG_TYPE_SAMPLER && [s2 index] == 2u);
        KVM_RELEASE(fsArgs);

        /* Malformed / NULL IR text returns empty array cleanly. */
        NSArray *empty1 = KidoVirtioMTLParseAIRTextReflection(NULL, KVM_FN_TYPE_VERTEX);
        assert(empty1 != nil && [empty1 count] == 0u);
        KVM_RELEASE(empty1);

        NSArray *empty2 = KidoVirtioMTLParseAIRTextReflection("!bad = !{broken\n", KVM_FN_TYPE_FRAGMENT);
        assert(empty2 != nil && [empty2 count] == 0u);
        KVM_RELEASE(empty2);
    }
}

static void
testGLIRValidationAndFailClosedFallback(void)
{
    @autoreleasepool {
        MockBackend b;
        memset(&b, 0, sizeof(b));
        b.nextHandle = 100u;
        KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&b, NO);
        KidoVirtioMTLSetTransportOps(&ops);

        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:1u];
        assert(dev != nil);

        /* NULL and invalid lengths/tags/functionTypes must fail closed. */
        assert([dev newFunctionWithGLCoreIR:NULL inputsDescription:nil functionType:KVM_FN_TYPE_VERTEX] == nil);

        uint32_t badShort[2] = { 2u, 1u };
        assert([dev newFunctionWithGLCoreIR:badShort inputsDescription:nil functionType:KVM_FN_TYPE_VERTEX] == nil);

        uint32_t badHuge[2] = { KVM_GLIR_MAX_BYTES + 1u, 1u };
        assert([dev newFunctionWithGLCoreIR:badHuge inputsDescription:nil functionType:KVM_FN_TYPE_VERTEX] == nil);

        uint32_t badTag[4] = { 12u, 99u, 0u, 0u };
        assert([dev newFunctionWithGLCoreIR:badTag inputsDescription:nil functionType:KVM_FN_TYPE_VERTEX] == nil);

        uint32_t badCompact[4] = { 12u, KVM_GLIR_TAG_COMPACT_IR, 0u, 0u };
        assert([dev newFunctionWithGLCoreIR:badCompact inputsDescription:nil functionType:KVM_FN_TYPE_VERTEX] == nil);

        uint32_t badFnType[8] = { 28u, KVM_GLIR_TAG_COMPACT_IR, 0u, 0u, 0u, 0u, 0u, 0u };
        assert([dev newFunctionWithGLCoreIR:badFnType inputsDescription:nil functionType:0u] == nil);
        assert([dev newFunctionWithGLCoreIR:badFnType inputsDescription:nil functionType:99u] == nil);

        /* Explicit fail-closed fallback when dynamic GLIR compiler is unavailable. */
        KidoVirtioMTLGLIRSetDisabledForTesting(YES);
        assert(KidoVirtioMTLGLIRIsAvailable() == NO);
        assert([dev newFunctionWithGLCoreIR:badFnType inputsDescription:nil functionType:KVM_FN_TYPE_VERTEX] == nil);
        KidoVirtioMTLGLIRSetDisabledForTesting(NO);

        KVM_RELEASE(dev);
        KidoVirtioMTLSetTransportOps(NULL);
    }
}

static void
testRenderPipelineReflectionGatingAndLazyLoader(void)
{
    @autoreleasepool {
        /* None of the earlier non-GLIR tests may trigger dynamic libGLVMPlugin loading. */
        assert(KidoVirtioMTLGLIRGetLoaderInitAttemptCountForTesting() == 0u);

        MockBackend b;
        memset(&b, 0, sizeof(b));
        b.nextHandle = 150u;
        b.allowFlexibleRenderPipeline = YES;
        KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&b, NO);
        KidoVirtioMTLSetTransportOps(&ops);

        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:1u];
        assert(dev != nil);

        static const uint8_t kRawBC[16] = {
            'B', 'C', 0xC0u, 0xDEu, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u
        };
        static const uint8_t kMTLB[16] = {
            'M', 'T', 'L', 'B', 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u
        };
        NSData *rawBCData = [NSData dataWithBytes:kRawBC length:sizeof(kRawBC)];
        NSData *mtlbData = [NSData dataWithBytes:kMTLB length:sizeof(kMTLB)];

        MockMTLFunction *vsRaw = [[MockMTLFunction alloc] initWithName:@"vs_raw"
                                                               bitcode:rawBCData
                                                          functionType:KVM_FN_TYPE_VERTEX];
        MockMTLFunction *fsRaw = [[MockMTLFunction alloc] initWithName:@"fs_raw"
                                                               bitcode:rawBCData
                                                          functionType:KVM_FN_TYPE_FRAGMENT];
        MockMTLFunction *vsMTLB = [[MockMTLFunction alloc] initWithName:@"vs_mtlb"
                                                                bitcode:mtlbData
                                                           functionType:KVM_FN_TYPE_VERTEX];
        MockMTLFunction *fsMTLB = [[MockMTLFunction alloc] initWithName:@"fs_mtlb"
                                                                bitcode:mtlbData
                                                           functionType:KVM_FN_TYPE_FRAGMENT];

        MockVertexDesc *vd = [[MockVertexDesc alloc] init];
        ((MockVertexLayoutDesc *)vd.layouts[1]).stride = 24u;

        MockRenderPipelineDesc *rawDesc = [[MockRenderPipelineDesc alloc] init];
        rawDesc.vertexFunction = vsRaw;
        rawDesc.fragmentFunction = fsRaw;
        rawDesc.vertexDescriptor = vd;
        ((MockColorAttachDesc *)rawDesc.colorAttachments[0]).pixelFormat = 80u;

        /* 1. Non-GLIR render pipeline with options == 0 skips reflection and loader init (sync + async). */
        id refl = nil;
        NSError *err = nil;
        id pso0 = [dev newRenderPipelineStateWithDescriptor:rawDesc
                                                    options:0u
                                                 reflection:&refl
                                                      error:&err];
        assert(pso0 != nil && err == nil && refl == nil);
        assert(KidoVirtioMTLGLIRGetLoaderInitAttemptCountForTesting() == 0u);
        KVM_RELEASE(pso0);

        __block BOOL asyncCalled = NO;
        [dev newRenderPipelineStateWithDescriptor:rawDesc
                                          options:0u
                                completionHandler:^(id pso, id cbRefl, NSError *cbErr) {
                                    asyncCalled = YES;
                                    assert(pso != nil && cbErr == nil && cbRefl == nil);
                                }];
        assert(asyncCalled == YES);
        assert(KidoVirtioMTLGLIRGetLoaderInitAttemptCountForTesting() == 0u);

        /* 2. Non-GLIR MTLB render pipeline with options != 0 builds reflection without loading GLVM/LLVM. */
        MockRenderPipelineDesc *mtlbDesc = [[MockRenderPipelineDesc alloc] init];
        mtlbDesc.vertexFunction = vsMTLB;
        mtlbDesc.fragmentFunction = fsMTLB;
        mtlbDesc.vertexDescriptor = vd;
        ((MockColorAttachDesc *)mtlbDesc.colorAttachments[0]).pixelFormat = 80u;

        id mtlbRefl = nil;
        id psoOpt = [dev newRenderPipelineStateWithDescriptor:mtlbDesc
                                                      options:0x3u
                                                   reflection:&mtlbRefl
                                                        error:&err];
        assert(psoOpt != nil && err == nil && mtlbRefl != nil);
        assert(KidoVirtioMTLGLIRGetLoaderInitAttemptCountForTesting() == 0u);
        NSArray *mtlbVArgs = [(KidoVirtioMTLRenderPipelineReflection *)mtlbRefl vertexArguments];
        KidoVirtioMTLArgument *mtlbVB0 = KvmFindArgByName(mtlbVArgs, "vertexBuffer.0");
        assert(mtlbVB0 != nil && [mtlbVB0 index] == 1u && [mtlbVB0 bufferDataSize] == 24u);
        KVM_RELEASE(psoOpt);

        /* 3. GLIR function builds cached reflection even when options == 0 (sync + async). */
        KidoVirtioMTLArgument *cachedVArg = [[KidoVirtioMTLArgument alloc]
            initWithName:@"vs_uniform_buffer"
                    type:KVM_MTL_ARG_TYPE_BUFFER
                  access:KVM_MTL_ACCESS_READ_ONLY
                   index:0u];
        KidoVirtioMTLArgument *cachedFArg = [[KidoVirtioMTLArgument alloc]
            initWithName:@"fs_uniform_buffer"
                    type:KVM_MTL_ARG_TYPE_BUFFER
                  access:KVM_MTL_ACCESS_READ_ONLY
                   index:0u];
        KidoVirtioMTLGLIRFunction *glirVS = [[KidoVirtioMTLGLIRFunction alloc]
                initWithDevice:dev
                  functionType:KVM_FN_TYPE_VERTEX
                          name:@"#main"
                      mtlbData:mtlbData
                 rawAIRBitcode:rawBCData
            reflectedArguments:[NSArray arrayWithObject:cachedVArg]];
        KidoVirtioMTLGLIRFunction *glirFS = [[KidoVirtioMTLGLIRFunction alloc]
                initWithDevice:dev
                  functionType:KVM_FN_TYPE_FRAGMENT
                          name:@"#main"
                      mtlbData:mtlbData
                 rawAIRBitcode:rawBCData
            reflectedArguments:[NSArray arrayWithObject:cachedFArg]];

        MockRenderPipelineDesc *glirDesc = [[MockRenderPipelineDesc alloc] init];
        glirDesc.vertexFunction = glirVS;
        glirDesc.fragmentFunction = glirFS;
        glirDesc.vertexDescriptor = vd;
        ((MockColorAttachDesc *)glirDesc.colorAttachments[0]).pixelFormat = 80u;

        id glirRefl = nil;
        id glirPso = [dev newRenderPipelineStateWithDescriptor:glirDesc
                                                       options:0u
                                                    reflection:&glirRefl
                                                         error:&err];
        assert(glirPso != nil && err == nil && glirRefl != nil);
        assert(KidoVirtioMTLGLIRGetLoaderInitAttemptCountForTesting() == 0u);
        NSArray *glirVArgs = [(KidoVirtioMTLRenderPipelineReflection *)glirRefl vertexArguments];
        NSArray *glirFArgs = [(KidoVirtioMTLRenderPipelineReflection *)glirRefl fragmentArguments];
        assert(KvmFindArgByName(glirVArgs, "vertexBuffer.0") != nil);
        assert(KvmFindArgByName(glirVArgs, "vs_uniform_buffer") != nil);
        assert(KvmFindArgByName(glirFArgs, "fs_uniform_buffer") != nil);
        KVM_RELEASE(glirPso);

        __block BOOL glirAsyncCalled = NO;
        [dev newRenderPipelineStateWithDescriptor:glirDesc
                                          options:0u
                                completionHandler:^(id pso, id cbRefl, NSError *cbErr) {
                                    glirAsyncCalled = YES;
                                    assert(pso != nil && cbErr == nil && cbRefl != nil);
                                    NSArray *vA = [(KidoVirtioMTLRenderPipelineReflection *)cbRefl vertexArguments];
                                    assert(KvmFindArgByName(vA, "vs_uniform_buffer") != nil);
                                }];
        assert(glirAsyncCalled == YES);
        assert(KidoVirtioMTLGLIRGetLoaderInitAttemptCountForTesting() == 0u);

        KVM_RELEASE(glirDesc);
        KVM_RELEASE(glirFS);
        KVM_RELEASE(glirVS);
        KVM_RELEASE(cachedFArg);
        KVM_RELEASE(cachedVArg);
        KVM_RELEASE(mtlbDesc);
        KVM_RELEASE(rawDesc);
        KVM_RELEASE(vd);
        KVM_RELEASE(fsMTLB);
        KVM_RELEASE(vsMTLB);
        KVM_RELEASE(fsRaw);
        KVM_RELEASE(vsRaw);
        KVM_RELEASE(dev);
        KidoVirtioMTLSetTransportOps(NULL);
    }
}

static void
testLiveOpenGLGLIRLoweringAndPipelineReflection(void)
{
    @autoreleasepool {
        if (!KidoVirtioMTLGLIRIsAvailable()) {
            printf("KidoVirtioMetalGLIRTests: live GLVMPlugin unavailable on host, skipping live capture\n");
            return;
        }
        if (!KvmCaptureLiveOpenGLGLIR()) {
            printf("KidoVirtioMetalGLIRTests: live OpenGL GLIR capture unavailable, skipping\n");
            return;
        }

        MockBackend b;
        memset(&b, 0, sizeof(b));
        b.nextHandle = 200u;
        b.allowFlexibleRenderPipeline = YES;
        KidoVirtioMTLTransportOps ops = KvmTestMakeTransportOps(&b, NO);
        KidoVirtioMTLSetTransportOps(&ops);

        KidoVirtioMTLDevice *dev = [[KidoVirtioMTLDevice alloc] initWithAcceleratorPort:1u];
        assert(dev != nil);

        KidoVirtioMTLGLIRFunction *ffVS = nil;
        KidoVirtioMTLGLIRFunction *ffFS = nil;
        KidoVirtioMTLGLIRFunction *coreVS = nil;
        KidoVirtioMTLGLIRFunction *coreFS = nil;

        for (size_t i = 0u; i < gCapturedCount; i++) {
            KidoVirtioMTLGLIRFunction *fn =
                [dev newFunctionWithGLCoreIR:[gCapturedBlobs[i].rawIR bytes]
                           inputsDescription:nil
                                functionType:gCapturedBlobs[i].fnType];
            assert(fn != nil);
            assert([[fn name] isEqualToString:@"#main"]);
            assert([fn functionType] == gCapturedBlobs[i].fnType);
            assert([fn device] == dev);
            [fn setLabel:@"glir_test_fn"];
            assert([[fn label] isEqualToString:@"glir_test_fn"]);

            /* Wrapped MTLB container magic check. */
            NSData *mtlb = [fn bitcodeData];
            assert(mtlb != nil && [mtlb length] > 88u);
            const uint8_t *mp = (const uint8_t *)[mtlb bytes];
            assert(mp[0] == 'M' && mp[1] == 'T' && mp[2] == 'L' && mp[3] == 'B');

            /* Raw LLVM AIR bitcode magic check ('BC\xC0\xDE' or 0x0B17C0DE wrapper). */
            NSData *rawAIR = [fn kidoRawAIRBitcodeData];
            assert(rawAIR != nil && [rawAIR length] >= 64u);
            const uint8_t *ap = (const uint8_t *)[rawAIR bytes];
            BOOL validBC = (ap[0] == 'B' && ap[1] == 'C' && ap[2] == 0xC0u && ap[3] == 0xDEu) ||
                           (ap[0] == 0xDEu && ap[1] == 0xC0u && ap[2] == 0x17u && ap[3] == 0x0Bu);
            assert(validBC);

            if (gCapturedBlobs[i].tag == KVM_GLIR_TAG_FF_VERTEX && !ffVS) {
                ffVS = fn;
            } else if (gCapturedBlobs[i].tag == KVM_GLIR_TAG_FF_FRAGMENT && !ffFS) {
                ffFS = fn;
            } else if (gCapturedBlobs[i].tag == KVM_GLIR_TAG_COMPACT_IR &&
                       gCapturedBlobs[i].fnType == KVM_FN_TYPE_VERTEX && !coreVS) {
                coreVS = fn;
            } else if (gCapturedBlobs[i].tag == KVM_GLIR_TAG_COMPACT_IR &&
                       gCapturedBlobs[i].fnType == KVM_FN_TYPE_FRAGMENT && !coreFS) {
                coreFS = fn;
            } else {
                KVM_RELEASE(fn);
            }
        }

        assert(ffVS != nil && ffFS != nil);
        assert(coreVS != nil && coreFS != nil);

        /* 1. Render pipeline + synthesized reflection for GL 2.1 Fixed-Function pair. */
        MockRenderPipelineDesc *ffDesc = [[MockRenderPipelineDesc alloc] init];
        ffDesc.vertexFunction = ffVS;
        ffDesc.fragmentFunction = ffFS;
        ffDesc.rasterSampleCount = 1u;
        ffDesc.rasterizationEnabled = YES;
        MockVertexDesc *ffVD = [[MockVertexDesc alloc] init];
        ((MockVertexLayoutDesc *)ffVD.layouts[2]).stride = 32u;
        ffDesc.vertexDescriptor = ffVD;
        ((MockColorAttachDesc *)ffDesc.colorAttachments[0]).pixelFormat = 80u;

        id ffRefl = nil;
        NSError *ffErr = nil;
        id ffPso = [dev newRenderPipelineStateWithDescriptor:ffDesc
                                                     options:0x40003u
                                                  reflection:&ffRefl
                                                       error:&ffErr];
        assert(ffPso != nil && ffErr == nil && ffRefl != nil);
        NSArray *ffVArgs = [(KidoVirtioMTLRenderPipelineReflection *)ffRefl vertexArguments];
        NSArray *ffFArgs = [(KidoVirtioMTLRenderPipelineReflection *)ffRefl fragmentArguments];
        KidoVirtioMTLArgument *ffVB0 = KvmFindArgByName(ffVArgs, "vertexBuffer.0");
        assert(ffVB0 != nil && [ffVB0 index] == 2u && [ffVB0 bufferDataSize] == 32u);
        KidoVirtioMTLArgument *ffVUni = KvmFindArgByName(ffVArgs, "vs_uniform_buffer");
        assert(ffVUni != nil && [ffVUni index] == 0u && [ffVUni type] == KVM_MTL_ARG_TYPE_BUFFER);
        KidoVirtioMTLArgument *ffFUni = KvmFindArgByName(ffFArgs, "fs_uniform_buffer");
        assert(ffFUni != nil && [ffFUni index] == 0u && [ffFUni type] == KVM_MTL_ARG_TYPE_BUFFER);
        KVM_RELEASE(ffPso);
        KVM_RELEASE(ffVD);
        KVM_RELEASE(ffDesc);

        /* 2. Render pipeline + synthesized reflection for GL 4.1 Core UBO/MRT/2D/Cube/Shadow pair. */
        MockRenderPipelineDesc *coreDesc = [[MockRenderPipelineDesc alloc] init];
        coreDesc.vertexFunction = coreVS;
        coreDesc.fragmentFunction = coreFS;
        coreDesc.rasterSampleCount = 1u;
        coreDesc.rasterizationEnabled = YES;
        MockVertexDesc *coreVD = [[MockVertexDesc alloc] init];
        ((MockVertexLayoutDesc *)coreVD.layouts[2]).stride = 20u;
        ((MockVertexLayoutDesc *)coreVD.layouts[3]).stride = 20u;
        coreDesc.vertexDescriptor = coreVD;
        ((MockColorAttachDesc *)coreDesc.colorAttachments[0]).pixelFormat = 80u;
        ((MockColorAttachDesc *)coreDesc.colorAttachments[1]).pixelFormat = 80u;

        id coreRefl = nil;
        NSError *coreErr = nil;
        id corePso = [dev newRenderPipelineStateWithDescriptor:coreDesc
                                                       options:0x40003u
                                                    reflection:&coreRefl
                                                         error:&coreErr];
        assert(corePso != nil && coreErr == nil && coreRefl != nil);

        NSArray *cVArgs = [(KidoVirtioMTLRenderPipelineReflection *)coreRefl vertexArguments];
        NSArray *cFArgs = [(KidoVirtioMTLRenderPipelineReflection *)coreRefl fragmentArguments];
        assert(KvmFindArgByName(cVArgs, "vertexBuffer.0") != nil);
        assert([KvmFindArgByName(cVArgs, "vertexBuffer.0") index] == 2u);
        assert(KvmFindArgByName(cVArgs, "vertexBuffer.1") != nil);
        assert([KvmFindArgByName(cVArgs, "vertexBuffer.1") index] == 3u);
        assert([KvmFindArgByName(cVArgs, "vs_uniform_buffer") index] == 0u);
        assert([KvmFindArgByName(cVArgs, "vs_ubo_0") index] == 18u);

        assert([KvmFindArgByName(cFArgs, "fs_uniform_buffer") index] == 0u);
        assert([KvmFindArgByName(cFArgs, "fs_ubo_0") index] == 2u);

        KidoVirtioMTLArgument *tex2d = KvmFindArgByName(cFArgs, "fs_tex_0");
        assert(tex2d != nil && [tex2d index] == 0u && [tex2d textureType] == (NSUInteger)MTLTextureType2D &&
               [tex2d textureDataType] == KVM_MTL_DATA_TYPE_FLOAT && ![tex2d isDepthTexture]);
        KidoVirtioMTLArgument *texCube = KvmFindArgByName(cFArgs, "fs_tex_1");
        assert(texCube != nil && [texCube index] == 1u && [texCube textureType] == (NSUInteger)MTLTextureTypeCube &&
               [texCube textureDataType] == KVM_MTL_DATA_TYPE_FLOAT && ![texCube isDepthTexture]);
        KidoVirtioMTLArgument *texDepth = KvmFindArgByName(cFArgs, "fs_tex_2");
        assert(texDepth != nil && [texDepth index] == 2u && [texDepth isDepthTexture] == YES &&
               [texDepth textureDataType] == KVM_MTL_DATA_TYPE_FLOAT);

        assert([KvmFindArgByName(cFArgs, "fs_smp_0") index] == 0u);
        assert([KvmFindArgByName(cFArgs, "fs_smp_1") index] == 1u);
        assert([KvmFindArgByName(cFArgs, "fs_smp_2") index] == 2u);
        KVM_RELEASE(corePso);
        KVM_RELEASE(coreVD);
        KVM_RELEASE(coreDesc);

        /* 3. Multi-threaded concurrent GLIR lowering across 4 pthreads (zero races, zero leaks). */
        pthread_t threads[4];
        KvmGLIRThreadCtx tctx[4];
        for (int t = 0; t < 4; t++) {
            size_t idx = (size_t)t % gCapturedCount;
            tctx[t].device = dev;
            tctx[t].irBytes = [gCapturedBlobs[idx].rawIR bytes];
            tctx[t].fnType = gCapturedBlobs[idx].fnType;
            tctx[t].ok = NO;
            int rc = pthread_create(&threads[t], NULL, KvmGLIRConcurrentWorker, &tctx[t]);
            assert(rc == 0);
        }
        for (int t = 0; t < 4; t++) {
            pthread_join(threads[t], NULL);
            assert(tctx[t].ok == YES);
        }

        KVM_RELEASE(ffVS);
        KVM_RELEASE(ffFS);
        KVM_RELEASE(coreVS);
        KVM_RELEASE(coreFS);
        KVM_RELEASE(dev);
        KvmClearCapturedBlobs();
        KidoVirtioMTLSetTransportOps(NULL);
    }
}

void
KvmRunGLIRTests(void)
{
    testGLIRMetadataReflectionSynthesis();
    testGLIRValidationAndFailClosedFallback();
    testRenderPipelineReflectionGatingAndLazyLoader();
    testLiveOpenGLGLIRLoweringAndPipelineReflection();
}
