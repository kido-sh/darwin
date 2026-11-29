/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan unit test for clean-room UniformTypeIdentifiers KidoUTType.m
 * multi-parent conformance DAG and extension lookup.
 */
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdio.h>

#import "../../darwin/src/Frameworks/UniformTypeIdentifiers/KidoUTType.h"

int
main(void)
{
    @autoreleasepool {
        /* Multi-parent DAG: PNG -> image -> {data, content} -> item */
        assert([UTTypePNG conformsToType:UTTypeImage] == YES);
        assert([UTTypePNG conformsToType:UTTypeData] == YES);
        assert([UTTypePNG conformsToType:UTTypeContent] == YES);
        assert([UTTypePNG conformsToType:UTTypeItem] == YES);
        assert([UTTypePNG conformsToType:UTTypePlainText] == NO);

        /* Text -> {data, content} */
        assert([UTTypeUTF8PlainText conformsToType:UTTypePlainText] == YES);
        assert([UTTypeUTF8PlainText conformsToType:UTTypeText] == YES);
        assert([UTTypeUTF8PlainText conformsToType:UTTypeContent] == YES);
        assert([UTTypeUTF8PlainText conformsToType:UTTypeData] == YES);

        /* SVG -> {image, xml}; PDF -> {data, composite-content -> content} */
        assert([UTTypeSVG conformsToType:UTTypeImage] == YES);
        assert([UTTypeSVG conformsToType:UTTypeXML] == YES);
        assert([UTTypeSVG conformsToType:UTTypeContent] == YES);
        assert([UTTypePDF conformsToType:UTTypeCompositeContent] == YES);
        assert([UTTypePDF conformsToType:UTTypeContent] == YES);
        assert([UTTypePDF conformsToType:UTTypeData] == YES);

        /* Application bundle -> {application -> executable, directory -> item} */
        assert([UTTypeApplicationBundle conformsToType:UTTypeApplication] == YES);
        assert([UTTypeApplicationBundle conformsToType:UTTypeExecutable] == YES);
        assert([UTTypeApplicationBundle conformsToType:UTTypeDirectory] == YES);

        /* Extension lookup + dynamic fallback */
        UTType *png = [UTType typeWithFilenameExtension:@"png"];
        assert(png != nil && [png isEqual:UTTypePNG] && !png.isDynamic);
        UTType *dyn = [UTType typeWithFilenameExtension:@"png" conformingToType:UTTypePlainText];
        assert(dyn != nil && dyn.isDynamic && [dyn conformsToType:UTTypePlainText]);
    }
    printf("t_uttype: PASS\n");
    return 0;
}
