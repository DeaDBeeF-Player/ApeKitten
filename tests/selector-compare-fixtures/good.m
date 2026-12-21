/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Lines which scripts/check-selector-compare.sh must NOT report (self-test: scripts/test-check-selector-compare.sh).
   This folder is skipped when the script runs over tests/. */

if (sel_isEqual(item.action, @selector(copy:))) return YES;
if (!sel_isEqual(commandSelector, @selector(cancelOperation:))) return NO;
if (item.action == NULL || action != nil) return NO;
if (action == 0 && selector != NULL) return NO;
if (action != (DB_plugin_action_t *)skip && action->name && !strcmp (action->name, cname)) break;
if (site->lastAction == GDK_ACTION_COPY) return YES;
if (item.action == mySelector) return YES; // check-selector-compare: ok, both come from this module
int reaction = 3; /* "action" in a word of a comment is fine */
