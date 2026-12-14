#ifndef CRIOLLO_APPKIT_NSTEXTFIELD_H
#define CRIOLLO_APPKIT_NSTEXTFIELD_H

#import <AppKit/NSControl.h>
#import <AppKit/NSCell.h>

@interface NSTextField : NSControl

@property (nonatomic, copy) NSString *stringValue;
@property (nonatomic, copy) NSString *placeholderString;
@property (nonatomic, assign, getter=isEditable) BOOL editable;
@property (nonatomic, assign, getter=isSelectable) BOOL selectable;
@property (nonatomic, assign) BOOL usesSingleLineMode;
@property (nonatomic, readonly, strong) NSCell *cell;

+ (instancetype)labelWithString:(NSString *)stringValue;

@end

#endif /* CRIOLLO_APPKIT_NSTEXTFIELD_H */
