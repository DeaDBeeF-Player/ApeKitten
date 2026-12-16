#ifndef APEKITTEN_UTTYPE_H
#define APEKITTEN_UTTYPE_H

#import <Foundation/Foundation.h>

@interface UTType : NSObject
@property (readonly, copy) NSString *identifier;
@property (readonly, copy) NSString *preferredFilenameExtension;
+ (UTType *)typeWithIdentifier:(NSString *)identifier;
+ (UTType *)typeWithFilenameExtension:(NSString *)filenameExtension;
@end

extern UTType *const UTTypeItem;
extern UTType *const UTTypeData;
extern UTType *const UTTypeAudio;
extern UTType *const UTTypeFolder;

#endif /* APEKITTEN_UTTYPE_H */
