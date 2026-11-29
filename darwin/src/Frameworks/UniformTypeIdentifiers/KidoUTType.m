/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#define KIDO_UTTYPE_IMPL 1
#import "KidoUTType.h"
#include <string.h>
#include <strings.h>

typedef struct {
    const char *ident;
    const char *ext;
    const char *mime;
    const char *parents[2];
} kut_spec_t;

static const kut_spec_t kBuiltinTypes[] = {
    { "public.item",                NULL,   NULL,                        { NULL, NULL } },
    { "public.content",             NULL,   NULL,                        { NULL, NULL } },
    { "public.composite-content",   NULL,   NULL,                        { "public.content", NULL } },
    { "public.data",                NULL,   "application/octet-stream",  { "public.item", NULL } },
    { "public.directory",           NULL,   NULL,                        { "public.item", NULL } },
    { "public.folder",              NULL,   NULL,                        { "public.directory", NULL } },
    { "public.symlink",             NULL,   NULL,                        { "public.item", NULL } },
    { "public.url",                 NULL,   NULL,                        { "public.data", NULL } },
    { "public.file-url",            NULL,   NULL,                        { "public.url", NULL } },
    { "public.text",                NULL,   "text/plain",                { "public.data", "public.content" } },
    { "public.plain-text",          "txt",  "text/plain",                { "public.text", NULL } },
    { "public.utf8-plain-text",     "txt",  "text/plain",                { "public.plain-text", NULL } },
    { "public.utf16-plain-text",    "txt",  "text/plain",                { "public.plain-text", NULL } },
    { "public.source-code",         NULL,   "text/plain",                { "public.plain-text", NULL } },
    { "public.json",                "json", "application/json",          { "public.text", NULL } },
    { "public.xml",                 "xml",  "application/xml",           { "public.text", NULL } },
    { "public.html",                "html", "text/html",                 { "public.text", NULL } },
    { "public.image",               NULL,   "image/*",                   { "public.data", "public.content" } },
    { "public.png",                 "png",  "image/png",                 { "public.image", NULL } },
    { "public.jpeg",                "jpeg", "image/jpeg",                { "public.image", NULL } },
    { "com.compuserve.gif",         "gif",  "image/gif",                 { "public.image", NULL } },
    { "public.tiff",                "tiff", "image/tiff",                { "public.image", NULL } },
    { "public.heif",                "heif", "image/heif",                { "public.image", NULL } },
    { "public.heic",                "heic", "image/heic",                { "public.heif", NULL } },
    { "org.webmproject.webp",       "webp", "image/webp",                { "public.image", NULL } },
    { "public.svg-image",           "svg",  "image/svg+xml",             { "public.image", "public.xml" } },
    { "com.adobe.pdf",              "pdf",  "application/pdf",           { "public.data", "public.composite-content" } },
    { "public.archive",             NULL,   NULL,                        { "public.data", NULL } },
    { "public.zip-archive",         "zip",  "application/zip",           { "public.archive", NULL } },
    { "org.gnu.gnu-zip-archive",    "gz",   "application/gzip",          { "public.archive", NULL } },
    { "public.executable",          NULL,   NULL,                        { "public.item", NULL } },
    { "public.unix-executable",     NULL,   NULL,                        { "public.executable", NULL } },
    { "com.apple.application",      NULL,   NULL,                        { "public.executable", NULL } },
    { "com.apple.application-bundle","app", NULL,                        { "com.apple.application", "public.directory" } },
    { "public.shell-script",        "sh",   "text/x-shellscript",        { "public.source-code", NULL } },
    { "public.log",                 "log",  "text/plain",                { "public.plain-text", NULL } },
};

static const kut_spec_t *
kutFindByIdent(const char *ident)
{
    if (!ident)
        return NULL;
    size_t n = sizeof(kBuiltinTypes) / sizeof(kBuiltinTypes[0]);
    for (size_t i = 0; i < n; i++) {
        if (strcmp(kBuiltinTypes[i].ident, ident) == 0)
            return &kBuiltinTypes[i];
    }
    return NULL;
}

static const char *
kutIdentForExtension(const char *ext)
{
    if (!ext || ext[0] == '\0')
        return NULL;
    if (strcasecmp(ext, "png") == 0) return "public.png";
    if (strcasecmp(ext, "jpg") == 0 || strcasecmp(ext, "jpeg") == 0) return "public.jpeg";
    if (strcasecmp(ext, "gif") == 0) return "com.compuserve.gif";
    if (strcasecmp(ext, "tif") == 0 || strcasecmp(ext, "tiff") == 0) return "public.tiff";
    if (strcasecmp(ext, "heic") == 0) return "public.heic";
    if (strcasecmp(ext, "heif") == 0) return "public.heif";
    if (strcasecmp(ext, "webp") == 0) return "org.webmproject.webp";
    if (strcasecmp(ext, "svg") == 0) return "public.svg-image";
    if (strcasecmp(ext, "txt") == 0 || strcasecmp(ext, "text") == 0) return "public.plain-text";
    if (strcasecmp(ext, "json") == 0) return "public.json";
    if (strcasecmp(ext, "xml") == 0) return "public.xml";
    if (strcasecmp(ext, "html") == 0 || strcasecmp(ext, "htm") == 0) return "public.html";
    if (strcasecmp(ext, "pdf") == 0) return "com.adobe.pdf";
    if (strcasecmp(ext, "zip") == 0) return "public.zip-archive";
    if (strcasecmp(ext, "gz") == 0) return "org.gnu.gnu-zip-archive";
    if (strcasecmp(ext, "sh") == 0) return "public.shell-script";
    if (strcasecmp(ext, "log") == 0) return "public.log";
    if (strcasecmp(ext, "app") == 0) return "com.apple.application-bundle";
    return NULL;
}

@implementation UTType

- (instancetype)initWithIdentifier:(NSString *)identifier
                               ext:(NSString *)ext
                              mime:(NSString *)mime
                        supertypes:(NSArray *)supertypes
                           dynamic:(BOOL)dynamic
{
    self = [super init];
    if (self) {
        _identifier = [identifier copy];
        _preferredFilenameExtension = [ext copy];
        _preferredMIMEType = [mime copy];
        _supertypes = [supertypes copy];
        _dynamic = dynamic;
    }
    return self;
}

- (void)dealloc
{
    [_identifier release];
    [_preferredFilenameExtension release];
    [_preferredMIMEType release];
    [_supertypes release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    (void)zone;
    return [self retain];
}

+ (instancetype)typeWithIdentifier:(NSString *)identifier
{
    if (!identifier || [identifier length] == 0)
        return nil;
    const char *cstr = [identifier UTF8String];
    const kut_spec_t *sp = kutFindByIdent(cstr);
    if (sp) {
        NSString *ext = sp->ext ? [NSString stringWithUTF8String:sp->ext] : nil;
        NSString *mime = sp->mime ? [NSString stringWithUTF8String:sp->mime] : nil;
        NSMutableArray *parents = nil;
        for (size_t i = 0; i < 2; i++) {
            if (sp->parents[i]) {
                if (!parents)
                    parents = [NSMutableArray arrayWithCapacity:2];
                [parents addObject:[NSString stringWithUTF8String:sp->parents[i]]];
            }
        }
        return [[[self alloc] initWithIdentifier:identifier ext:ext mime:mime supertypes:parents dynamic:NO] autorelease];
    }
    BOOL dyn = [identifier hasPrefix:@"dyn."];
    return [[[self alloc] initWithIdentifier:identifier ext:nil mime:nil supertypes:nil dynamic:dyn] autorelease];
}

+ (instancetype)typeWithFilenameExtension:(NSString *)filenameExtension
{
    return [self typeWithFilenameExtension:filenameExtension conformingToType:UTTypeData];
}

+ (instancetype)typeWithFilenameExtension:(NSString *)filenameExtension conformingToType:(UTType *)supertype
{
    if (!filenameExtension || [filenameExtension length] == 0)
        return nil;
    const char *cstr = [filenameExtension UTF8String];
    const char *ident = kutIdentForExtension(cstr);
    if (ident) {
        UTType *t = [self typeWithIdentifier:[NSString stringWithUTF8String:ident]];
        if (!supertype || [t conformsToType:supertype])
            return t;
    }
    NSString *dynId = [NSString stringWithFormat:@"dyn.ext.%@", filenameExtension];
    NSArray *parents = supertype ? [NSArray arrayWithObject:supertype.identifier] : nil;
    return [[[self alloc] initWithIdentifier:dynId ext:filenameExtension mime:nil supertypes:parents dynamic:YES] autorelease];
}

+ (instancetype)exportedTypeWithIdentifier:(NSString *)identifier
{
    return [self exportedTypeWithIdentifier:identifier conformingToType:nil];
}

+ (instancetype)exportedTypeWithIdentifier:(NSString *)identifier conformingToType:(UTType *)parentType
{
    if (!identifier || [identifier length] == 0)
        return nil;
    NSArray *parents = parentType ? [NSArray arrayWithObject:parentType.identifier] : nil;
    return [[[self alloc] initWithIdentifier:identifier ext:nil mime:nil supertypes:parents dynamic:NO] autorelease];
}

- (NSString *)identifier { return _identifier; }
- (NSString *)preferredFilenameExtension { return _preferredFilenameExtension; }
- (NSString *)preferredMIMEType { return _preferredMIMEType; }
- (BOOL)isDynamic { return _dynamic; }
- (BOOL)isDeclared { return !_dynamic; }

static BOOL
kutBuiltinConforms(const char *ident, const char *target, int depth)
{
    if (!ident || !target || depth > 16)
        return NO;
    if (strcmp(ident, target) == 0)
        return YES;
    const kut_spec_t *sp = kutFindByIdent(ident);
    if (!sp)
        return NO;
    for (size_t i = 0; i < 2; i++) {
        if (sp->parents[i] && kutBuiltinConforms(sp->parents[i], target, depth + 1))
            return YES;
    }
    return NO;
}

- (BOOL)conformsToType:(UTType *)type depth:(int)depth
{
    if (!type || !type->_identifier || depth > 16)
        return NO;
    if ([_identifier isEqualToString:type->_identifier])
        return YES;

    if (_supertypes && [_supertypes count] > 0) {
        for (NSUInteger i = 0; i < [_supertypes count]; i++) {
            NSString *p = (NSString *)[_supertypes objectAtIndex:i];
            if ([p isEqualToString:type->_identifier])
                return YES;
            UTType *pt = [UTType typeWithIdentifier:p];
            if (pt && [pt conformsToType:type depth:depth + 1])
                return YES;
        }
    }
    return kutBuiltinConforms([_identifier UTF8String], [type->_identifier UTF8String], depth);
}

- (BOOL)conformsToType:(UTType *)type
{
    return [self conformsToType:type depth:0];
}

- (BOOL)isEqual:(id)object
{
    if (object == self)
        return YES;
    if (![object isKindOfClass:[UTType class]])
        return NO;
    return [_identifier isEqualToString:((UTType *)object)->_identifier];
}

- (NSUInteger)hash
{
    return [_identifier hash];
}

@end

UTType *UTTypeItem              = nil;
UTType *UTTypeContent           = nil;
UTType *UTTypeCompositeContent  = nil;
UTType *UTTypeData              = nil;
UTType *UTTypeDirectory         = nil;
UTType *UTTypeFolder            = nil;
UTType *UTTypeSymbolicLink      = nil;
UTType *UTTypeURL               = nil;
UTType *UTTypeFileURL           = nil;
UTType *UTTypeText              = nil;
UTType *UTTypePlainText         = nil;
UTType *UTTypeUTF8PlainText     = nil;
UTType *UTTypeUTF16PlainText    = nil;
UTType *UTTypeSourceCode        = nil;
UTType *UTTypeJSON              = nil;
UTType *UTTypeXML               = nil;
UTType *UTTypeHTML              = nil;
UTType *UTTypeImage             = nil;
UTType *UTTypePNG               = nil;
UTType *UTTypeJPEG              = nil;
UTType *UTTypeGIF               = nil;
UTType *UTTypeTIFF              = nil;
UTType *UTTypeHEIC              = nil;
UTType *UTTypeHEIF              = nil;
UTType *UTTypeWebP              = nil;
UTType *UTTypeSVG               = nil;
UTType *UTTypePDF               = nil;
UTType *UTTypeArchive           = nil;
UTType *UTTypeZIP               = nil;
UTType *UTTypeGZIP              = nil;
UTType *UTTypeExecutable        = nil;
UTType *UTTypeUnixExecutable    = nil;
UTType *UTTypeApplication       = nil;
UTType *UTTypeApplicationBundle = nil;
UTType *UTTypeShellScript       = nil;
UTType *UTTypeLog               = nil;

__attribute__((constructor))
static void
kidoUTTypeInitConstants(void)
{
    @autoreleasepool {
        UTTypeItem              = [[UTType typeWithIdentifier:@"public.item"] retain];
        UTTypeContent           = [[UTType typeWithIdentifier:@"public.content"] retain];
        UTTypeCompositeContent  = [[UTType typeWithIdentifier:@"public.composite-content"] retain];
        UTTypeData              = [[UTType typeWithIdentifier:@"public.data"] retain];
        UTTypeDirectory         = [[UTType typeWithIdentifier:@"public.directory"] retain];
        UTTypeFolder            = [[UTType typeWithIdentifier:@"public.folder"] retain];
        UTTypeSymbolicLink      = [[UTType typeWithIdentifier:@"public.symlink"] retain];
        UTTypeURL               = [[UTType typeWithIdentifier:@"public.url"] retain];
        UTTypeFileURL           = [[UTType typeWithIdentifier:@"public.file-url"] retain];
        UTTypeText              = [[UTType typeWithIdentifier:@"public.text"] retain];
        UTTypePlainText         = [[UTType typeWithIdentifier:@"public.plain-text"] retain];
        UTTypeUTF8PlainText     = [[UTType typeWithIdentifier:@"public.utf8-plain-text"] retain];
        UTTypeUTF16PlainText    = [[UTType typeWithIdentifier:@"public.utf16-plain-text"] retain];
        UTTypeSourceCode        = [[UTType typeWithIdentifier:@"public.source-code"] retain];
        UTTypeJSON              = [[UTType typeWithIdentifier:@"public.json"] retain];
        UTTypeXML               = [[UTType typeWithIdentifier:@"public.xml"] retain];
        UTTypeHTML              = [[UTType typeWithIdentifier:@"public.html"] retain];
        UTTypeImage             = [[UTType typeWithIdentifier:@"public.image"] retain];
        UTTypePNG               = [[UTType typeWithIdentifier:@"public.png"] retain];
        UTTypeJPEG              = [[UTType typeWithIdentifier:@"public.jpeg"] retain];
        UTTypeGIF               = [[UTType typeWithIdentifier:@"com.compuserve.gif"] retain];
        UTTypeTIFF              = [[UTType typeWithIdentifier:@"public.tiff"] retain];
        UTTypeHEIC              = [[UTType typeWithIdentifier:@"public.heic"] retain];
        UTTypeHEIF              = [[UTType typeWithIdentifier:@"public.heif"] retain];
        UTTypeWebP              = [[UTType typeWithIdentifier:@"org.webmproject.webp"] retain];
        UTTypeSVG               = [[UTType typeWithIdentifier:@"public.svg-image"] retain];
        UTTypePDF               = [[UTType typeWithIdentifier:@"com.adobe.pdf"] retain];
        UTTypeArchive           = [[UTType typeWithIdentifier:@"public.archive"] retain];
        UTTypeZIP               = [[UTType typeWithIdentifier:@"public.zip-archive"] retain];
        UTTypeGZIP              = [[UTType typeWithIdentifier:@"org.gnu.gnu-zip-archive"] retain];
        UTTypeExecutable        = [[UTType typeWithIdentifier:@"public.executable"] retain];
        UTTypeUnixExecutable    = [[UTType typeWithIdentifier:@"public.unix-executable"] retain];
        UTTypeApplication       = [[UTType typeWithIdentifier:@"com.apple.application"] retain];
        UTTypeApplicationBundle = [[UTType typeWithIdentifier:@"com.apple.application-bundle"] retain];
        UTTypeShellScript       = [[UTType typeWithIdentifier:@"public.shell-script"] retain];
        UTTypeLog               = [[UTType typeWithIdentifier:@"public.log"] retain];
    }
}
