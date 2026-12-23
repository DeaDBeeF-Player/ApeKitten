/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

UTType *const UTTypeItem = nil;
UTType *const UTTypeData = nil;
UTType *const UTTypeAudio = nil;
UTType *const UTTypeFolder = nil;

@implementation UTType

/* Immutable: its own copy */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}

+ (UTType *)typeWithIdentifier:(NSString *)identifier {
    UTType *t = [[UTType alloc] init];
    t->_identifier = identifier ? [identifier copy] : @"";
    return t;
}

+ (UTType *)typeWithFilenameExtension:(NSString *)filenameExtension {
    UTType *t = [[UTType alloc] init];
    t->_identifier = filenameExtension ? [NSString stringWithFormat:@"public.%@", filenameExtension] : @"";
    t->_preferredFilenameExtension = filenameExtension ? [filenameExtension copy] : nil;
    return t;
}

@end
