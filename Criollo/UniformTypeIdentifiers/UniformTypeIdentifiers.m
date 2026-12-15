#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

UTType *const UTTypeItem = nil;
UTType *const UTTypeData = nil;
UTType *const UTTypeAudio = nil;
UTType *const UTTypeFolder = nil;

@implementation UTType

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
