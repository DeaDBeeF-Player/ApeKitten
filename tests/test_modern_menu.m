/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The switches of the modern menus (CRModernMenu.h): the functions, the environment variables which win over them, and
 * the moment from which the first one is fixed. No window and no menu is needed. Suite "modernmenu".
 */
#import <Cocoa/Cocoa.h>
#import <AppKit/CRModernMenu.h>
#import "../ApeKitten/AppKit/_CRModernMenu.h"
#import "test_harness.h"
#include <stdlib.h>

#define SWITCH_VARIABLE "APEKITTEN_SYSTEM_MENU"
#define TRANSPARENCY_VARIABLE "APEKITTEN_MODERN_MENU_TRANSPARENCY"

/* value NULL: not set */
static void set_variable(const char *name, const char *value) {
#ifdef _WIN32
    _putenv_s(name, value ? value : "");
#else
    if (value) setenv(name, value, 1);
    else unsetenv(name);
#endif
}

/* The state of a program which has just started. available: as in _CRModernMenuResetForTests */
static void start(int available, const char *variable) {
    set_variable(SWITCH_VARIABLE, variable);
    set_variable(TRANSPARENCY_VARIABLE, NULL);
    _CRModernMenuResetForTests(available);
}

/* Runs the body and puts back what the environment of the test run had, also when an assertion ends the body */
static void with_environment(void (*body)(void)) {
    const char *values[2] = { getenv(SWITCH_VARIABLE), getenv(TRANSPARENCY_VARIABLE) };
    NSString *before[2] = { values[0] ? @(values[0]) : nil, values[1] ? @(values[1]) : nil };
    _CRModernMenuSetDefaultForTests(YES); /* as in a program */
    body();
    _CRModernMenuSetDefaultForTests(NO);
    set_variable(SWITCH_VARIABLE, before[0].UTF8String);
    set_variable(TRANSPARENCY_VARIABLE, before[1].UTF8String);
    _CRModernMenuResetForTests(-1);
}

/* --- The modern menus --- */

static void check_on_by_default(void) {
    start(1, NULL);
    ASSERT_TRUE(CRModernMenusEnabled());
    ASSERT_TRUE(_CRModernMenusInUse());
}

static void test_modern_menus_are_on_by_default(void) { with_environment(check_on_by_default); }

static void check_function(void) {
    start(1, NULL);
    CRSetModernMenusEnabled(NO);
    ASSERT_TRUE(!CRModernMenusEnabled());
    CRSetModernMenusEnabled(YES);
    ASSERT_TRUE(CRModernMenusEnabled());
    CRSetModernMenusEnabled(NO);
    ASSERT_TRUE(!_CRModernMenusInUse());
}

static void test_modern_menus_function_switches_them_off(void) { with_environment(check_function); }

static void check_variable(void) {
    start(1, "1"); /* the menus of the system */
    ASSERT_TRUE(!CRModernMenusEnabled());
    CRSetModernMenusEnabled(YES);
    ASSERT_TRUE(!CRModernMenusEnabled());
    ASSERT_TRUE(!_CRModernMenusInUse());
    start(1, "0");
    CRSetModernMenusEnabled(NO);
    ASSERT_TRUE(CRModernMenusEnabled());
    ASSERT_TRUE(_CRModernMenusInUse());
}

static void test_modern_menus_variable_wins_over_the_function(void) { with_environment(check_variable); }

static void check_other_value(void) {
    start(1, "yes");
    ASSERT_TRUE(CRModernMenusEnabled());
    CRSetModernMenusEnabled(NO);
    ASSERT_TRUE(!CRModernMenusEnabled());
}

static void test_modern_menus_variable_with_another_value_is_ignored(void) { with_environment(check_other_value); }

static void check_fixed(void) {
    /* off at the first question: it stays off */
    start(1, NULL);
    CRSetModernMenusEnabled(NO);
    ASSERT_TRUE(!_CRModernMenusInUse());
    CRSetModernMenusEnabled(YES);
    set_variable(SWITCH_VARIABLE, "0");
    ASSERT_TRUE(!_CRModernMenusInUse());
    ASSERT_TRUE(!CRModernMenusEnabled());
    /* and on stays on */
    start(1, NULL);
    ASSERT_TRUE(_CRModernMenusInUse());
    CRSetModernMenusEnabled(NO);
    set_variable(SWITCH_VARIABLE, "1");
    ASSERT_TRUE(_CRModernMenusInUse());
    ASSERT_TRUE(CRModernMenusEnabled());
}

static void test_modern_menus_are_fixed_by_the_first_question(void) { with_environment(check_fixed); }

static void check_getter(void) {
    start(1, NULL);
    ASSERT_TRUE(CRModernMenusEnabled());
    CRSetModernMenusEnabled(NO);
    ASSERT_TRUE(!_CRModernMenusInUse());
}

static void test_modern_menus_getter_decides_nothing(void) { with_environment(check_getter); }

static void check_unavailable(void) {
    start(0, "0");
    CRSetModernMenusEnabled(YES);
    ASSERT_TRUE(!_CRModernMenusInUse());
    /* the program still reads what is wanted */
    ASSERT_TRUE(CRModernMenusEnabled());
}

static void test_modern_menus_need_a_backend_which_has_them(void) { with_environment(check_unavailable); }

static void check_in_use(void) {
    /* wanted and available; the question decides nothing */
    start(1, NULL);
    ASSERT_TRUE(CRModernMenusInUse());
    CRSetModernMenusEnabled(NO);
    ASSERT_TRUE(!CRModernMenusInUse());
    /* once the menu code has asked it is final */
    CRSetModernMenusEnabled(YES);
    ASSERT_TRUE(_CRModernMenusInUse());
    CRSetModernMenusEnabled(NO);
    ASSERT_TRUE(CRModernMenusInUse());
    /* wanted, but the backend has none: before and after the decision */
    start(0, NULL);
    ASSERT_TRUE(CRModernMenusEnabled());
    ASSERT_TRUE(!CRModernMenusInUse());
    ASSERT_TRUE(!_CRModernMenusInUse());
    ASSERT_TRUE(!CRModernMenusInUse());
}

static void test_modern_menus_in_use_tells_wanted_from_available(void) { with_environment(check_in_use); }

/* --- Their transparency --- */

static void check_transparency_function(void) {
    start(1, NULL);
    ASSERT_TRUE(CRModernMenuTransparencyEnabled());
    CRSetModernMenuTransparencyEnabled(NO);
    ASSERT_TRUE(!CRModernMenuTransparencyEnabled());
    CRSetModernMenuTransparencyEnabled(YES);
    ASSERT_TRUE(CRModernMenuTransparencyEnabled());
}

static void test_modern_menu_transparency_is_on_until_switched_off(void) {
    with_environment(check_transparency_function);
}

static void check_transparency_variable(void) {
    start(1, NULL);
    set_variable(TRANSPARENCY_VARIABLE, "0");
    ASSERT_TRUE(!CRModernMenuTransparencyEnabled());
    CRSetModernMenuTransparencyEnabled(YES);
    ASSERT_TRUE(!CRModernMenuTransparencyEnabled());
    set_variable(TRANSPARENCY_VARIABLE, "1");
    CRSetModernMenuTransparencyEnabled(NO);
    ASSERT_TRUE(CRModernMenuTransparencyEnabled());
    set_variable(TRANSPARENCY_VARIABLE, "no");
    ASSERT_TRUE(!CRModernMenuTransparencyEnabled());
}

static void test_modern_menu_transparency_variable_wins_over_the_function(void) {
    with_environment(check_transparency_variable);
}

static void check_transparency_later(void) {
    start(1, NULL);
    ASSERT_TRUE(_CRModernMenusInUse());
    CRSetModernMenuTransparencyEnabled(NO);
    ASSERT_TRUE(!CRModernMenuTransparencyEnabled());
    CRSetModernMenuTransparencyEnabled(YES);
    ASSERT_TRUE(CRModernMenuTransparencyEnabled());
}

static void test_modern_menu_transparency_can_change_after_the_first_menu(void) {
    with_environment(check_transparency_later);
}

static void check_transparency_unavailable(void) {
    start(0, NULL);
    ASSERT_TRUE(!_CRModernMenusInUse());
    ASSERT_TRUE(CRModernMenuTransparencyEnabled());
}

static void test_modern_menu_transparency_says_what_is_wanted(void) {
    with_environment(check_transparency_unavailable);
}

void run_modernmenu_tests(void) {
    RUN_TEST(test_modern_menus_are_on_by_default);
    RUN_TEST(test_modern_menus_function_switches_them_off);
    RUN_TEST(test_modern_menus_variable_wins_over_the_function);
    RUN_TEST(test_modern_menus_variable_with_another_value_is_ignored);
    RUN_TEST(test_modern_menus_are_fixed_by_the_first_question);
    RUN_TEST(test_modern_menus_getter_decides_nothing);
    RUN_TEST(test_modern_menus_need_a_backend_which_has_them);
    RUN_TEST(test_modern_menus_in_use_tells_wanted_from_available);
    RUN_TEST(test_modern_menu_transparency_is_on_until_switched_off);
    RUN_TEST(test_modern_menu_transparency_variable_wins_over_the_function);
    RUN_TEST(test_modern_menu_transparency_can_change_after_the_first_menu);
    RUN_TEST(test_modern_menu_transparency_says_what_is_wanted);
}
