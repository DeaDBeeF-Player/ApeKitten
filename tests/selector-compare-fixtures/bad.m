/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* One comparison per line, which scripts/check-selector-compare.sh must report; the self-test counts the lines
   (BAD_LINES in scripts/test-check-selector-compare.sh) */

if (item.action == @selector(copy:)) return YES;
if (commandSelector != @selector(cancelOperation:)) return NO;
if (@selector(paste:) == action) return YES;
if (menuItem.action == other.action) return YES;
if (selector != expectedSelector) return NO;
