/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host ASan+UBSan regression tests for clean-room Foundation NSHashTable
 * (self-replacement UAF, zeroing weak slots, options decoding, malloc/remove
 * probe shift, overflow guards) and ServiceManagement SMAppService validation.
 */
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#import "ServiceManagement.h"

#ifdef KIDO_TEST_EMBED_HASHTABLE
#define NSHashTable KidoTestHashTable
#define NSHashTableCallBacks KidoTestHashTableCallBacks
#define NSHashEnumerator KidoTestHashEnumerator
#define NSIntegerHashCallBacks KidoTestIntegerHashCallBacks
#define NSNonOwnedPointerHashCallBacks KidoTestNonOwnedPointerHashCallBacks
#define NSNonRetainedObjectHashCallBacks KidoTestNonRetainedObjectHashCallBacks
#define NSObjectHashCallBacks KidoTestObjectHashCallBacks
#define NSOwnedPointerHashCallBacks KidoTestOwnedPointerHashCallBacks
#define NSCreateHashTable KidoTestCreateHashTable
#define NSCreateHashTableWithZone KidoTestCreateHashTableWithZone
#define NSFreeHashTable KidoTestFreeHashTable
#define NSResetHashTable KidoTestResetHashTable
#define NSCountHashTable KidoTestCountHashTable
#define NSHashGet KidoTestHashGet
#define NSHashInsert KidoTestHashInsert
#define NSHashInsertIfAbsent KidoTestHashInsertIfAbsent
#define NSHashInsertKnownAbsent KidoTestHashInsertKnownAbsent
#define NSHashRemove KidoTestHashRemove
#define NSEnumerateHashTable KidoTestEnumerateHashTable
#define NSNextHashEnumeratorItem KidoTestNextHashEnumeratorItem
#define NSAllHashTableObjects KidoTestAllHashTableObjects
#include "ht_hdr.h"
#include "ht_src.m"

@interface KidoHTProbe : NSObject {
    int _tag;
    KidoTestHashTable *_reentrantTbl;
    id _reentrantPeer;
    BOOL *_sawPeerInDealloc;
}
@property (nonatomic) int tag;
@property (nonatomic, assign) KidoTestHashTable *reentrantTbl;
@property (nonatomic, assign) id reentrantPeer;
@property (nonatomic, assign) BOOL *sawPeerInDealloc;
@end

@implementation KidoHTProbe
@synthesize tag = _tag, reentrantTbl = _reentrantTbl, reentrantPeer = _reentrantPeer, sawPeerInDealloc = _sawPeerInDealloc;
- (NSUInteger)hash { return (NSUInteger)(_tag & 7); } /* Collide intentionally to exercise probe chains */
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:[KidoHTProbe class]] && ((KidoHTProbe *)other)->_tag == _tag;
}
- (void)dealloc {
    if (_reentrantTbl != nil && _reentrantPeer != nil && _sawPeerInDealloc != NULL) {
        *_sawPeerInDealloc = [_reentrantTbl containsObject:_reentrantPeer];
    }
    [super dealloc];
}
@end
#endif

static void testServiceManagementValidation(void)
{
    @autoreleasepool {
        assert([SMAppService agentServiceWithPlistName:@"."].status == SMAppServiceStatusNotFound);
        assert([SMAppService agentServiceWithPlistName:@".."].status == SMAppServiceStatusNotFound);
        assert([SMAppService agentServiceWithPlistName:@"a/b.plist"].status == SMAppServiceStatusNotFound);
        unichar nulChars[4] = { 'a', 0, 'b', 'c' };
        NSString *nulStr = [NSString stringWithCharacters:nulChars length:4];
        assert([SMAppService agentServiceWithPlistName:nulStr].status == SMAppServiceStatusNotFound);

        SMAppService *missing = [SMAppService agentServiceWithPlistName:@"nonexistent.service.plist"];
        NSError *err = nil;
        BOOL ok = [missing registerAndReturnError:&err];
        assert(!ok && err != nil);
        assert(missing.status == SMAppServiceStatusNotFound);

        SMAppService *mainSvc = [SMAppService mainAppService];
        assert(mainSvc.status == SMAppServiceStatusNotRegistered);
        err = nil;
        assert([mainSvc registerAndReturnError:&err] && err == nil);
        assert(mainSvc.status == SMAppServiceStatusEnabled);
        assert([mainSvc unregisterAndReturnError:&err]);
        assert(mainSvc.status == SMAppServiceStatusNotRegistered);
    }
}

#ifdef KIDO_TEST_EMBED_HASHTABLE
static void testHashTableLifetimeAndProbing(void)
{
    @autoreleasepool {
        /* 1. Self-replacement UAF guard when table holds the sole reference. */
        KidoTestHashTable *strongTbl = [KidoTestHashTable strongObjectsHashTable];
        KidoHTProbe *solo = [[KidoHTProbe alloc] init];
        solo.tag = 42;
        [strongTbl addObject:solo];
        [solo release];
        [strongTbl addObject:solo];
        assert([strongTbl count] == 1u && [strongTbl containsObject:solo]);

        KidoHTProbe *eqObj = [[KidoHTProbe alloc] init];
        eqObj.tag = 42;
        [strongTbl addObject:eqObj];
        assert([strongTbl count] == 1u && [strongTbl member:eqObj] == eqObj);
        [eqObj release];

        /* 2. Zeroing weakObjectsHashTable releases deallocated entries cleanly. */
        KidoTestHashTable *weakTbl = [KidoTestHashTable weakObjectsHashTable];
        KidoHTProbe *survivor = [[KidoHTProbe alloc] init];
        survivor.tag = 7;
        [weakTbl addObject:survivor];
        @autoreleasepool {
            for (int i = 0; i < 40; i++) {
                KidoHTProbe *ephem = [[KidoHTProbe alloc] init];
                ephem.tag = 100 + i;
                [weakTbl addObject:ephem];
                [ephem release];
            }
        }
        assert([weakTbl count] == 1u && [[weakTbl allObjects] count] == 1u);
        assert([weakTbl anyObject] == survivor && [weakTbl containsObject:survivor]);
        for (int i = 0; i < 20; i++) {
            KidoHTProbe *tmp = [[KidoHTProbe alloc] init];
            tmp.tag = 500 + i;
            [weakTbl addObject:tmp];
            [tmp release];
        }
        assert([weakTbl count] == 1u && [weakTbl member:survivor] == survivor);
        [weakTbl removeObject:survivor];
        assert([weakTbl count] == 0u);
        [survivor release];

        /* 3. ObjectPointerPersonality distinguishes equal-value objects by identity. */
        KidoTestHashTable *ptrTbl = [KidoTestHashTable hashTableWithOptions:(0x00u | 0x0200u)];
        KidoHTProbe *a = [[KidoHTProbe alloc] init];
        KidoHTProbe *b = [[KidoHTProbe alloc] init];
        a.tag = 99;
        b.tag = 99;
        [ptrTbl addObject:a];
        [ptrTbl addObject:b];
        assert([ptrTbl count] == 2u);
        [a release];
        [b release];

        /* 4. MallocMemory (0x03) + remove probe-chain compaction preserves live shifted pointers. */
        KidoTestHashTable *mallocTbl = [KidoTestHashTable hashTableWithOptions:0x03u];
        void *p1 = malloc(32);
        void *p2 = malloc(32);
        void *p3 = malloc(32);
        memset(p1, 0x11, 32);
        memset(p2, 0x22, 32);
        memset(p3, 0x33, 32);
        KidoTestHashInsert(mallocTbl, p1);
        KidoTestHashInsert(mallocTbl, p2);
        KidoTestHashInsert(mallocTbl, p3);
        KidoTestHashRemove(mallocTbl, p1);
        assert(KidoTestHashGet(mallocTbl, p2) == p2);
        assert(KidoTestHashGet(mallocTbl, p3) == p3);
        assert(((unsigned char *)p2)[0] == 0x22 && ((unsigned char *)p3)[0] == 0x33);
        [mallocTbl removeAllObjects];

        /* 5. Capacity overflow returns nil cleanly with zero SIGFPE. */
        assert([[KidoTestHashTable alloc] initWithOptions:0x00u capacity:NSUIntegerMax] == nil);
        assert(KidoTestCreateHashTable(KidoTestObjectHashCallBacks, NSUIntegerMax) == nil);

        /* 6. Re-entrant dealloc during NSHashRemove sees shifted probe chain intact. */
        KidoTestHashTable *reTbl = [KidoTestHashTable strongObjectsHashTable];
        KidoHTProbe *first = [[KidoHTProbe alloc] init];
        KidoHTProbe *second = [[KidoHTProbe alloc] init];
        first.tag = 1;  /* hash 1 */
        second.tag = 9; /* hash 1 -> collides into next probe slot */
        BOOL sawPeer = NO;
        first.reentrantTbl = reTbl;
        first.reentrantPeer = second;
        first.sawPeerInDealloc = &sawPeer;
        [reTbl addObject:first];
        [reTbl addObject:second];
        [first release]; /* reTbl now holds sole ref to first */
        [reTbl removeObject:first];
        assert(sawPeer == YES);
        assert([reTbl containsObject:second]);
        [second release];
    }
}
#endif

int main(void)
{
    testServiceManagementValidation();
#ifdef KIDO_TEST_EMBED_HASHTABLE
    testHashTableLifetimeAndProbing();
#endif
    printf("PASS: t_hashtable_service_mgmt\n");
    return 0;
}
