/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The credits of the standard About panel, which the panels of the backends share */
#ifndef APEKITTEN_CRABOUTCREDITS_H
#define APEKITTEN_CRABOUTCREDITS_H

#import <Foundation/Foundation.h>

/* The text of an RTF document as an attributed string: every character has an NSFontAttributeName, the system font
   (12 points), bold and italic where the document has them. Ranges are UTF-16 ranges. */
extern NSAttributedString *_Nonnull _CRRTFAttributedString(const uint8_t *_Nullable bytes, NSUInteger len);

/* What the panel shows for the options of -orderFrontStandardAboutPanelWithOptions:, as above: "Credits" (an attributed
   string as it is, or a string), else the Credits.rtf of the main bundle, else "CreditSections" (dictionaries with a
   bold "title" and "names") followed by "License". Empty: there are no credits. */
extern NSAttributedString *_Nonnull _CRAboutCredits(NSDictionary *_Nullable options);

#endif /* APEKITTEN_CRABOUTCREDITS_H */
