/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSDATE_H
#define APEKITTEN_FOUNDATION_NSDATE_H

#import <Foundation/NSObject.h>

NS_ASSUME_NONNULL_BEGIN

@class NSString;

/* Seconds from 1970-01-01 00:00:00 UTC to the reference date 2001-01-01 00:00:00 UTC */
static const NSTimeInterval NSTimeIntervalSince1970 = 978307200.0;

/*
 * A point in time: seconds (a double) from the reference date 2001-01-01 00:00:00 UTC. No calendar, no time zones and
 * no locales: `description` is always "yyyy-MM-dd HH:mm:ss +0000" in UTC (the calendar is Gregorian from 1582-10-15
 * and Julian before, with a year 0 and negative years, as Foundation prints it; the fraction of a second is cut off).
 * Instances are immutable, so `copy` is the object itself. `compare:nil` gives NSOrderedSame and `timeIntervalSinceDate:nil`
 * NaN, as Foundation does.
 */
@interface NSDate : NSObject <NSCopying>

@property (readonly) NSTimeInterval timeIntervalSinceReferenceDate;
@property (readonly) NSTimeInterval timeIntervalSinceNow;
@property (readonly) NSTimeInterval timeIntervalSince1970;

@property (class, readonly, copy) NSDate *distantFuture; /* 4001-01-01 00:00:00 +0000 */
@property (class, readonly, copy) NSDate *distantPast;   /* 0001-01-01 00:00:00 +0000 */

+ (instancetype)date;
+ (instancetype)dateWithTimeIntervalSinceNow:(NSTimeInterval)secs;
+ (instancetype)dateWithTimeIntervalSince1970:(NSTimeInterval)secs;
+ (instancetype)dateWithTimeIntervalSinceReferenceDate:(NSTimeInterval)ti;
+ (instancetype)dateWithTimeInterval:(NSTimeInterval)secsToBeAdded sinceDate:(NSDate *)date;

- (instancetype)init NS_DESIGNATED_INITIALIZER; /* now */
- (instancetype)initWithTimeIntervalSinceReferenceDate:(NSTimeInterval)ti NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithTimeIntervalSinceNow:(NSTimeInterval)secs;
- (instancetype)initWithTimeIntervalSince1970:(NSTimeInterval)secs;
- (instancetype)initWithTimeInterval:(NSTimeInterval)secsToBeAdded sinceDate:(NSDate *)date;

- (NSTimeInterval)timeIntervalSinceDate:(NSDate *)anotherDate NS_SWIFT_NAME(timeIntervalSince(_:));
- (instancetype)dateByAddingTimeInterval:(NSTimeInterval)ti;
/* The receiver when the dates are equal */
- (NSDate *)earlierDate:(NSDate *)anotherDate;
- (NSDate *)laterDate:(NSDate *)anotherDate;
- (NSComparisonResult)compare:(NSDate *)other;
- (BOOL)isEqualToDate:(NSDate *)otherDate;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSDATE_H */
