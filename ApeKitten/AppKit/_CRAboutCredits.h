/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The credits of the standard About panel, which the panels of the backends share */
#ifndef APEKITTEN_CRABOUTCREDITS_H
#define APEKITTEN_CRABOUTCREDITS_H

#import <Foundation/Foundation.h>

/* The plain text of an RTF document (UTF-8), and the ranges (in characters, that is Unicode code points, not bytes or
   UTF-16 units) which are bold or italic, as NSValues of NSRange. The range arguments may be NULL. */
extern NSString *_Nonnull _CRRTFParse(const uint8_t *_Nullable bytes, NSUInteger len,
                                      NSArray<NSValue *> *_Nullable *_Nullable boldRanges,
                                      NSArray<NSValue *> *_Nullable *_Nullable italicRanges);

/* What the panel shows for the options of -orderFrontStandardAboutPanelWithOptions:, with ranges as above: "Credits" (a
   string or an attributed string), else the Credits.rtf of the main bundle, else "CreditSections" (dictionaries with a
   bold "title" and "names") followed by "License". Empty: there are no credits. */
extern NSString *_Nonnull _CRAboutCredits(NSDictionary *_Nullable options,
                                          NSArray<NSValue *> *_Nullable *_Nullable boldRanges,
                                          NSArray<NSValue *> *_Nullable *_Nullable italicRanges);

#endif /* APEKITTEN_CRABOUTCREDITS_H */
