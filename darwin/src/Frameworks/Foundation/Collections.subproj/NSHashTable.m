/*
 * Copyright (C) 2026, PureDarwin Project.
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

#import <Foundation/NSHashTable.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSString.h>
#import <objc/runtime.h>
#include <stdlib.h>
#include <string.h>

OBJC_EXPORT id objc_initWeak(id *location, id newObj);
OBJC_EXPORT id objc_loadWeakRetained(id *location);
OBJC_EXPORT void objc_destroyWeak(id *location);

enum {
    kHashMinCapacity = 8u,
    kHashMaxCapacity = (1u << 26),
    kWeakSlotEmpty   = 0u,
    kWeakSlotLive    = 1u,
    kWeakSlotDead    = 2u,
};

/* Open-addressed table of pointers (or zeroing weak slots when _isWeak == YES).
 * Element 0 marks an empty slot in non-weak mode. */
@interface NSHashTable () {
@public
    NSHashTableCallBacks _callBacks;
    const void **_elements;
    id *_weakSlots;
    uint8_t *_weakUsed;
    NSUInteger _capacity;
    NSUInteger _count;
    NSUInteger _usedSlots;
    BOOL _isWeak;
}
@end

static NSUInteger kht_safe_capacity(NSUInteger initialCapacity) {
    if (initialCapacity < 4u)
        return kHashMinCapacity;
    if (initialCapacity > (NSUInteger)kHashMaxCapacity / 2u)
        return 0u;
    return initialCapacity * 2u;
}

static NSUInteger pointerHash(NSHashTable *table, const void *element) {
    (void)table;
    return (NSUInteger)((uintptr_t)element >> 4);
}

static BOOL pointerIsEqual(NSHashTable *table, const void *a, const void *b) {
    (void)table;
    return a == b;
}

static void nullRetain(NSHashTable *table, const void *element) {
    (void)table;
    (void)element;
}

static void nullRelease(NSHashTable *table, void *element) {
    (void)table;
    (void)element;
}

static NSString *nullDescribe(NSHashTable *table, const void *element) {
    (void)table;
    (void)element;
    return nil;
}

static NSUInteger objectHash(NSHashTable *table, const void *element) {
    (void)table;
    return (NSUInteger)[(id)element hash];
}

static BOOL objectIsEqual(NSHashTable *table, const void *a, const void *b) {
    (void)table;
    return [(id)a isEqual:(id)b] ? YES : NO;
}

static void objectRetain(NSHashTable *table, const void *element) {
    (void)table;
    [(id)element retain];
}

static void objectRelease(NSHashTable *table, void *element) {
    (void)table;
    [(id)element release];
}

static void ownedRelease(NSHashTable *table, void *element) {
    (void)table;
    free(element);
}

const NSHashTableCallBacks NSIntegerHashCallBacks = {
    pointerHash, pointerIsEqual, nullRetain, nullRelease, nullDescribe, NULL
};
const NSHashTableCallBacks NSNonOwnedPointerHashCallBacks = {
    pointerHash, pointerIsEqual, nullRetain, nullRelease, nullDescribe, NULL
};
const NSHashTableCallBacks NSNonRetainedObjectHashCallBacks = {
    objectHash, objectIsEqual, nullRetain, nullRelease, nullDescribe, NULL
};
const NSHashTableCallBacks NSObjectHashCallBacks = {
    objectHash, objectIsEqual, objectRetain, objectRelease, nullDescribe, NULL
};
const NSHashTableCallBacks NSOwnedPointerHashCallBacks = {
    pointerHash, pointerIsEqual, nullRetain, ownedRelease, nullDescribe, NULL
};

static void resizeIfNeeded(NSHashTable *table);
static void weakCompactOrResize(NSHashTable *table, BOOL forceGrow);

@implementation NSHashTable

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _callBacks = NSObjectHashCallBacks;
        _capacity = kHashMinCapacity;
        _elements = (const void **)calloc(_capacity, sizeof(const void *));
        if (_elements == NULL) {
            [super dealloc];
            return nil;
        }
        _count = 0;
    }
    return self;
}

- (instancetype)initWithOptions:(NSUInteger)options capacity:(NSUInteger)initialCapacity {
    self = [super init];
    if (self != nil) {
        NSUInteger cap = kht_safe_capacity(initialCapacity);
        if (cap == 0u) {
            [super dealloc];
            return nil;
        }
        NSUInteger mem = options & 0xFFu;
        NSUInteger pers = options & 0xFF00u;
        BOOL usePointerPers = (pers == 0x0100u /* OpaquePersonality */ ||
                               pers == 0x0200u /* ObjectPointerPersonality */ ||
                               pers == 0x0500u /* IntegerPersonality */);
        if (mem == 0x05u) { /* NSPointerFunctionsWeakMemory */
            _isWeak = YES;
            _callBacks = usePointerPers ? NSNonOwnedPointerHashCallBacks : NSNonRetainedObjectHashCallBacks;
            _weakSlots = (id *)calloc(cap, sizeof(id));
            _weakUsed = (uint8_t *)calloc(cap, sizeof(uint8_t));
            if (_weakSlots == NULL || _weakUsed == NULL) {
                free(_weakSlots);
                free(_weakUsed);
                _weakSlots = NULL;
                _weakUsed = NULL;
                [super dealloc];
                return nil;
            }
        } else {
            if (mem == 0x03u) { /* NSPointerFunctionsMallocMemory */
                _callBacks = NSOwnedPointerHashCallBacks;
            } else if (mem == 0x02u) { /* NSPointerFunctionsOpaqueMemory */
                _callBacks = usePointerPers ? NSNonOwnedPointerHashCallBacks : NSNonRetainedObjectHashCallBacks;
            } else { /* 0x00u NSPointerFunctionsStrongMemory (default) */
                _callBacks = NSObjectHashCallBacks;
                if (usePointerPers) {
                    _callBacks.hash = pointerHash;
                    _callBacks.isEqual = pointerIsEqual;
                }
            }
            _elements = (const void **)calloc(cap, sizeof(const void *));
            if (_elements == NULL) {
                [super dealloc];
                return nil;
            }
        }
        _capacity = cap;
        _count = 0;
        _usedSlots = 0;
    }
    return self;
}

+ (NSHashTable *)hashTableWithOptions:(NSUInteger)options {
    return [[[self alloc] initWithOptions:options capacity:kHashMinCapacity] autorelease];
}

+ (NSHashTable *)weakObjectsHashTable {
    return [[[self alloc] initWithOptions:0x05u capacity:kHashMinCapacity] autorelease];
}

+ (NSHashTable *)strongObjectsHashTable {
    return [[[self alloc] initWithOptions:0x00u capacity:kHashMinCapacity] autorelease];
}

- (NSUInteger)count {
    return NSCountHashTable(self);
}

- (id)member:(id)object {
    return (id)NSHashGet(self, (const void *)object);
}

- (BOOL)containsObject:(id)anObject {
    return NSHashGet(self, (const void *)anObject) != NULL;
}

- (void)addObject:(id)object {
    if (object == nil)
        return;
    NSHashInsert(self, (const void *)object);
}

- (void)removeObject:(id)object {
    if (object == nil)
        return;
    NSHashRemove(self, (const void *)object);
}

- (void)removeAllObjects {
    NSResetHashTable(self);
}

- (NSArray *)allObjects {
    return NSAllHashTableObjects(self);
}

- (id)anyObject {
    if (_isWeak) {
        if (_weakSlots == NULL || _weakUsed == NULL)
            return nil;
        for (NSUInteger i = 0; i < _capacity; i++) {
            if (_weakUsed[i] == kWeakSlotLive) {
                id live = objc_loadWeakRetained(&_weakSlots[i]);
                if (live != nil)
                    return [live autorelease];
                objc_destroyWeak(&_weakSlots[i]);
                _weakSlots[i] = nil;
                _weakUsed[i] = kWeakSlotDead;
            }
        }
        return nil;
    }
    if (_elements == NULL)
        return nil;
    for (NSUInteger i = 0; i < _capacity; i++) {
        if (_elements[i] != NULL)
            return (id)_elements[i];
    }
    return nil;
}

- (NSEnumerator *)objectEnumerator {
    return [[self allObjects] objectEnumerator];
}

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained [])buffer
                                    count:(NSUInteger)len {
    NSArray *snap;
    if (state->state == 0) {
        snap = [self allObjects];
        state->extra[1] = (unsigned long)snap;
    } else {
        snap = (NSArray *)state->extra[1];
    }
    if (snap == nil)
        return 0;
    return [snap countByEnumeratingWithState:state objects:buffer count:len];
}

- (void)dealloc {
    NSResetHashTable(self);
    if (_elements != NULL) {
        free(_elements);
        _elements = NULL;
    }
    if (_weakSlots != NULL) {
        free(_weakSlots);
        _weakSlots = NULL;
    }
    if (_weakUsed != NULL) {
        free(_weakUsed);
        _weakUsed = NULL;
    }
    _capacity = 0;
    [super dealloc];
}

@end

NSHashTable *NSCreateHashTableWithZone(NSHashTableCallBacks callBacks,
                                       NSUInteger capacity, NSZone *zone) {
    (void)zone;
    NSUInteger cap = kht_safe_capacity(capacity);
    if (cap == 0u)
        return nil;
    NSHashTable *table = [[NSHashTable alloc] init];
    if (table == nil)
        return nil;
    const void **elems = (const void **)calloc(cap, sizeof(const void *));
    if (elems == NULL) {
        [table release];
        return nil;
    }
    free(table->_elements);
    table->_callBacks = callBacks;
    if (table->_callBacks.hash == NULL)
        table->_callBacks.hash = pointerHash;
    if (table->_callBacks.isEqual == NULL)
        table->_callBacks.isEqual = pointerIsEqual;
    if (table->_callBacks.retain == NULL)
        table->_callBacks.retain = nullRetain;
    if (table->_callBacks.release == NULL)
        table->_callBacks.release = nullRelease;
    table->_capacity = cap;
    table->_elements = elems;
    table->_count = 0;
    return table;
}

NSHashTable *NSCreateHashTable(NSHashTableCallBacks callBacks, NSUInteger capacity) {
    return NSCreateHashTableWithZone(callBacks, capacity, NULL);
}

void NSFreeHashTable(NSHashTable *table) {
    if (table == nil)
        return;
    NSResetHashTable(table);
    [table release];
}

void NSResetHashTable(NSHashTable *table) {
    if (table == nil || table->_capacity == 0u)
        return;
    if (table->_isWeak) {
        if (table->_weakSlots != NULL && table->_weakUsed != NULL) {
            for (NSUInteger i = 0; i < table->_capacity; i++) {
                if (table->_weakUsed[i] == kWeakSlotLive) {
                    objc_destroyWeak(&table->_weakSlots[i]);
                }
                table->_weakSlots[i] = nil;
                table->_weakUsed[i] = kWeakSlotEmpty;
            }
        }
        table->_count = 0;
        table->_usedSlots = 0;
        return;
    }
    if (table->_elements != NULL) {
        for (NSUInteger i = 0; i < table->_capacity; i++) {
            if (table->_elements[i] != NULL) {
                const void *oldElem = table->_elements[i];
                table->_elements[i] = NULL;
                table->_callBacks.release(table, (void *)oldElem);
            }
        }
    }
    table->_count = 0;
}

NSUInteger NSCountHashTable(NSHashTable *table) {
    if (table == nil || table->_capacity == 0u)
        return 0;
    if (table->_isWeak) {
        if (table->_weakSlots == NULL || table->_weakUsed == NULL)
            return 0;
        NSUInteger liveCount = 0;
        for (NSUInteger i = 0; i < table->_capacity; i++) {
            if (table->_weakUsed[i] == kWeakSlotLive) {
                id live = objc_loadWeakRetained(&table->_weakSlots[i]);
                if (live != nil) {
                    liveCount++;
                    [live release];
                } else {
                    objc_destroyWeak(&table->_weakSlots[i]);
                    table->_weakSlots[i] = nil;
                    table->_weakUsed[i] = kWeakSlotDead;
                }
            }
        }
        table->_count = liveCount;
        return liveCount;
    }
    return table->_count;
}

static NSUInteger slotForElement(NSHashTable *table, const void *element) {
    NSUInteger index = table->_callBacks.hash(table, element) % table->_capacity;
    NSUInteger steps = 0;

    while (table->_elements[index] != NULL && steps < table->_capacity) {
        if (table->_callBacks.isEqual(table, table->_elements[index], element)) {
            break;
        }
        index = (index + 1) % table->_capacity;
        steps++;
    }
    return index;
}

void *NSHashGet(NSHashTable *table, const void *element) {
    if (table == nil || element == NULL || table->_capacity == 0u) {
        return NULL;
    }
    if (table->_isWeak) {
        if (table->_weakSlots == NULL || table->_weakUsed == NULL)
            return NULL;
        NSUInteger index = table->_callBacks.hash(table, element) % table->_capacity;
        for (NSUInteger steps = 0; steps < table->_capacity; steps++) {
            uint8_t st = table->_weakUsed[index];
            if (st == kWeakSlotEmpty)
                return NULL;
            if (st == kWeakSlotLive) {
                id live = objc_loadWeakRetained(&table->_weakSlots[index]);
                if (live != nil) {
                    if (table->_callBacks.isEqual(table, (const void *)live, element)) {
                        return (void *)[live autorelease];
                    }
                    [live release];
                } else {
                    objc_destroyWeak(&table->_weakSlots[index]);
                    table->_weakSlots[index] = nil;
                    table->_weakUsed[index] = kWeakSlotDead;
                }
            }
            index = (index + 1) % table->_capacity;
        }
        return NULL;
    }
    if (table->_elements == NULL)
        return NULL;
    NSUInteger index = slotForElement(table, element);
    if (table->_elements[index] != NULL &&
        table->_callBacks.isEqual(table, table->_elements[index], element)) {
        return (void *)table->_elements[index];
    }
    return NULL;
}

void NSHashInsert(NSHashTable *table, const void *element) {
    if (table == nil || element == NULL || table->_capacity == 0u) {
        return;
    }
    if (table->_isWeak) {
        if (table->_weakSlots == NULL || table->_weakUsed == NULL)
            return;
        if (table->_usedSlots * 4u >= table->_capacity * 3u) {
            weakCompactOrResize(table, NO);
        }
        NSUInteger index = table->_callBacks.hash(table, element) % table->_capacity;
        NSUInteger firstDead = NSNotFound;
        for (NSUInteger steps = 0; steps < table->_capacity; steps++) {
            uint8_t st = table->_weakUsed[index];
            if (st == kWeakSlotEmpty) {
                NSUInteger dst = (firstDead != NSNotFound) ? firstDead : index;
                if (dst != firstDead) {
                    table->_usedSlots++;
                }
                table->_weakSlots[dst] = nil;
                objc_initWeak(&table->_weakSlots[dst], (id)element);
                table->_weakUsed[dst] = kWeakSlotLive;
                table->_count++;
                return;
            }
            if (st == kWeakSlotDead) {
                if (firstDead == NSNotFound)
                    firstDead = index;
            } else {
                id live = objc_loadWeakRetained(&table->_weakSlots[index]);
                if (live == nil) {
                    objc_destroyWeak(&table->_weakSlots[index]);
                    table->_weakSlots[index] = nil;
                    table->_weakUsed[index] = kWeakSlotDead;
                    if (firstDead == NSNotFound)
                        firstDead = index;
                } else {
                    if ((const void *)live == element) {
                        [live release];
                        return;
                    }
                    if (table->_callBacks.isEqual(table, (const void *)live, element)) {
                        objc_destroyWeak(&table->_weakSlots[index]);
                        table->_weakSlots[index] = nil;
                        objc_initWeak(&table->_weakSlots[index], (id)element);
                        [live release];
                        return;
                    }
                    [live release];
                }
            }
            index = (index + 1) % table->_capacity;
        }
        if (firstDead != NSNotFound) {
            table->_weakSlots[firstDead] = nil;
            objc_initWeak(&table->_weakSlots[firstDead], (id)element);
            table->_weakUsed[firstDead] = kWeakSlotLive;
            table->_count++;
            return;
        }
        weakCompactOrResize(table, YES);
        if (table->_usedSlots < table->_capacity) {
            NSHashInsert(table, element);
        }
        return;
    }

    if (table->_elements == NULL)
        return;

    NSUInteger index = slotForElement(table, element);
    if (table->_elements[index] != NULL) {
        const void *oldElem = table->_elements[index];
        if (oldElem == element) {
            return;
        }
        if (table->_callBacks.isEqual(table, oldElem, element)) {
            table->_callBacks.retain(table, element);
            table->_elements[index] = element;
            table->_callBacks.release(table, (void *)oldElem);
            return;
        }
        /* Table completely full due to prior OOM; do not overwrite unrelated slot. */
        return;
    }

    table->_callBacks.retain(table, element);
    table->_elements[index] = element;
    table->_count++;
    resizeIfNeeded(table);
}

void NSHashInsertIfAbsent(NSHashTable *table, const void *element) {
    if (NSHashGet(table, element) == NULL) {
        NSHashInsert(table, element);
    }
}

void NSHashInsertKnownAbsent(NSHashTable *table, const void *element) {
    NSHashInsert(table, element);
}

void NSHashRemove(NSHashTable *table, const void *element) {
    if (table == nil || element == NULL || table->_capacity == 0u) {
        return;
    }
    if (table->_isWeak) {
        if (table->_weakSlots == NULL || table->_weakUsed == NULL)
            return;
        NSUInteger index = table->_callBacks.hash(table, element) % table->_capacity;
        for (NSUInteger steps = 0; steps < table->_capacity; steps++) {
            uint8_t st = table->_weakUsed[index];
            if (st == kWeakSlotEmpty)
                return;
            if (st == kWeakSlotLive) {
                id live = objc_loadWeakRetained(&table->_weakSlots[index]);
                if (live != nil) {
                    if (table->_callBacks.isEqual(table, (const void *)live, element)) {
                        objc_destroyWeak(&table->_weakSlots[index]);
                        table->_weakSlots[index] = nil;
                        table->_weakUsed[index] = kWeakSlotDead;
                        if (table->_count > 0)
                            table->_count--;
                        [live release];
                        return;
                    }
                    [live release];
                } else {
                    objc_destroyWeak(&table->_weakSlots[index]);
                    table->_weakSlots[index] = nil;
                    table->_weakUsed[index] = kWeakSlotDead;
                }
            }
            index = (index + 1) % table->_capacity;
        }
        return;
    }

    if (table->_elements == NULL)
        return;

    NSUInteger index = slotForElement(table, element);
    if (table->_elements[index] == NULL ||
        !table->_callBacks.isEqual(table, table->_elements[index], element)) {
        return;
    }
    const void *removed = table->_elements[index];
    table->_elements[index] = NULL;
    table->_count--;

    /* Reinsert the rest of the probe run BEFORE releasing removed so a
     * re-entrant dealloc never observes a probe hole or mutates mid-shift. */
    NSUInteger next = (index + 1) % table->_capacity;
    while (table->_elements[next] != NULL) {
        const void *moved = table->_elements[next];
        table->_elements[next] = NULL;
        NSUInteger dst = slotForElement(table, moved);
        table->_elements[dst] = moved;
        next = (next + 1) % table->_capacity;
    }
    table->_callBacks.release(table, (void *)removed);
}

static void weakCompactOrResize(NSHashTable *table, BOOL forceGrow) {
    NSUInteger oldCap = table->_capacity;
    id *oldSlots = table->_weakSlots;
    uint8_t *oldUsed = table->_weakUsed;
    if (oldCap == 0u || oldSlots == NULL || oldUsed == NULL)
        return;

    id *liveObjs = (id *)malloc(oldCap * sizeof(id));
    if (liveObjs == NULL)
        return;
    NSUInteger liveCount = 0;
    for (NSUInteger i = 0; i < oldCap; i++) {
        if (oldUsed[i] == kWeakSlotLive) {
            id live = objc_loadWeakRetained(&oldSlots[i]);
            if (live != nil)
                liveObjs[liveCount++] = live;
        }
    }

    NSUInteger newCap = oldCap;
    if (forceGrow || liveCount * 2u >= oldCap) {
        if (oldCap <= (NSUInteger)kHashMaxCapacity / 2u) {
            newCap = oldCap * 2u;
        }
    }

    id *newSlots = (id *)calloc(newCap, sizeof(id));
    uint8_t *newUsed = (uint8_t *)calloc(newCap, sizeof(uint8_t));
    if (newSlots == NULL || newUsed == NULL) {
        free(newSlots);
        free(newUsed);
        for (NSUInteger i = 0; i < liveCount; i++)
            [liveObjs[i] release];
        free(liveObjs);
        return;
    }

    /* Deregister every old weak slot BEFORE freeing oldSlots. */
    for (NSUInteger i = 0; i < oldCap; i++) {
        if (oldUsed[i] == kWeakSlotLive) {
            objc_destroyWeak(&oldSlots[i]);
            oldSlots[i] = nil;
        }
    }
    free(oldSlots);
    free(oldUsed);

    table->_weakSlots = newSlots;
    table->_weakUsed = newUsed;
    table->_capacity = newCap;
    table->_count = 0;
    table->_usedSlots = 0;

    for (NSUInteger i = 0; i < liveCount; i++) {
        id obj = liveObjs[i];
        NSUInteger idx = table->_callBacks.hash(table, (const void *)obj) % newCap;
        while (newUsed[idx] != kWeakSlotEmpty) {
            idx = (idx + 1) % newCap;
        }
        newUsed[idx] = kWeakSlotLive;
        objc_initWeak(&newSlots[idx], obj);
        table->_usedSlots++;
        table->_count++;
    }
    /* Release temporary strong refs only after table state is 100% consistent. */
    for (NSUInteger i = 0; i < liveCount; i++) {
        [liveObjs[i] release];
    }
    free(liveObjs);
}

static void resizeIfNeeded(NSHashTable *table) {
    if (table->_capacity == 0u || table->_elements == NULL)
        return;
    if (table->_count * 4u < table->_capacity * 3u)
        return;
    if (table->_capacity > (NSUInteger)kHashMaxCapacity / 2u)
        return;

    NSUInteger oldCapacity = table->_capacity;
    NSUInteger newCapacity = oldCapacity * 2u;
    const void **newElems = (const void **)calloc(newCapacity, sizeof(const void *));
    if (newElems == NULL)
        return;

    const void **old = table->_elements;
    table->_capacity = newCapacity;
    table->_elements = newElems;
    table->_count = 0;

    for (NSUInteger i = 0; i < oldCapacity; i++) {
        if (old[i] != NULL) {
            NSUInteger index = slotForElement(table, old[i]);
            table->_elements[index] = old[i];
            table->_count++;
        }
    }
    free(old);
}

NSHashEnumerator NSEnumerateHashTable(NSHashTable *table) {
    NSHashEnumerator enumerator = { table, 0 };

    return enumerator;
}

void *NSNextHashEnumeratorItem(NSHashEnumerator *enumerator) {
    if (enumerator == NULL || enumerator->table == nil)
        return NULL;
    NSHashTable *table = enumerator->table;

    if (table->_isWeak) {
        if (table->_weakSlots == NULL || table->_weakUsed == NULL)
            return NULL;
        while (enumerator->index < table->_capacity) {
            NSUInteger idx = enumerator->index++;
            if (table->_weakUsed[idx] == kWeakSlotLive) {
                id live = objc_loadWeakRetained(&table->_weakSlots[idx]);
                if (live != nil) {
                    return (void *)[live autorelease];
                }
                objc_destroyWeak(&table->_weakSlots[idx]);
                table->_weakSlots[idx] = nil;
                table->_weakUsed[idx] = kWeakSlotDead;
            }
        }
        return NULL;
    }

    if (table->_elements == NULL)
        return NULL;
    while (enumerator->index < table->_capacity) {
        const void *element = table->_elements[enumerator->index++];

        if (element != NULL) {
            return (void *)element;
        }
    }
    return NULL;
}

NSArray *NSAllHashTableObjects(NSHashTable *table) {
    NSMutableArray *result = [NSMutableArray array];
    if (table == nil)
        return result;
    NSHashEnumerator state = NSEnumerateHashTable(table);
    void *element;

    while ((element = NSNextHashEnumeratorItem(&state)) != NULL) {
        [result addObject:(id)element];
    }
    return result;
}
