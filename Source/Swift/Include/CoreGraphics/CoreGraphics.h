// The shapes of CoreGraphics. Swift's library builds on them.
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#define CG_PRIVATE_TO_SWIFT __attribute__((swift_private))

typedef double CGFloat;
#define CGFLOAT_TYPE double
#define CGFLOAT_IS_DOUBLE 1
typedef struct CGPoint {
    CGFloat x, y;
} CGPoint;
typedef struct CGSize {
    CGFloat width, height;
} CGSize;
typedef struct CGVector {
    CGFloat dx, dy;
} CGVector;
typedef struct CGRect {
    CGPoint origin;
    CGSize size;
} CGRect;
typedef struct CGAffineTransform {
    CGFloat a, b, c, d, tx, ty;
} CGAffineTransform;
typedef CF_ENUM(uint32_t, CGRectEdge){CGRectMinXEdge, CGRectMinYEdge, CGRectMaxXEdge, CGRectMaxYEdge};

CF_IMPLICIT_BRIDGING_ENABLED
#pragma clang assume_nonnull begin
CF_EXPORT __attribute__((weak_import)) bool CGPointMakeWithDictionaryRepresentation(CFDictionaryRef _Nullable values, CGPoint *_Nullable point)
    __attribute__((swift_name("CGPoint.__setFromDictionaryRepresentation(_:_:)")));
CF_EXPORT __attribute__((weak_import)) bool CGSizeMakeWithDictionaryRepresentation(CFDictionaryRef _Nullable values, CGSize *_Nullable size)
    __attribute__((swift_name("CGSize.__setFromDictionaryRepresentation(_:_:)")));
CF_EXPORT __attribute__((weak_import)) bool CGRectMakeWithDictionaryRepresentation(CFDictionaryRef _Nullable values, CGRect *_Nullable rect)
    __attribute__((swift_name("CGRect.__setFromDictionaryRepresentation(_:_:)")));
CF_EXPORT bool CGRectEqualToRect(CGRect rect, CGRect other) CF_SWIFT_NAME(CGRect.equalTo(self:_:));
CF_EXPORT CGFloat CGRectGetMinX(CGRect rect) CF_SWIFT_NAME(getter:CGRect.minX(self:));
CF_EXPORT CGFloat CGRectGetMinY(CGRect rect) CF_SWIFT_NAME(getter:CGRect.minY(self:));
CF_EXPORT void CGRectDivide(CGRect rect, CGRect *slice, CGRect *remainder, CGFloat amount, CGRectEdge edge)
    CF_SWIFT_NAME(CGRect.__divided(self:slice:remainder:atDistance:from:));
CF_EXPORT bool CGAffineTransformEqualToTransform(CGAffineTransform transform, CGAffineTransform other)
    CF_SWIFT_NAME(CGAffineTransform.__equalTo(self:_:));
#pragma clang assume_nonnull end
CF_IMPLICIT_BRIDGING_DISABLED
