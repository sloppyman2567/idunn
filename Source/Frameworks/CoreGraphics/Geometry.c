// CoreGraphics' arithmetic with rectangles and transforms. There is no drawing yet.
#include "../QuartzCore/Geometry.h"

#define EXPORT __attribute__((visibility("default")))
double floor(double x), ceil(double x), sin(double x), cos(double x);

EXPORT const CGPoint CGPointZero;
EXPORT const CGSize CGSizeZero;
EXPORT const CGRect CGRectZero;
EXPORT const CGRect CGRectNull = {{__builtin_inf(), __builtin_inf()}, {0, 0}};
EXPORT const CGRect CGRectInfinite = {{-__DBL_MAX__ / 2, -__DBL_MAX__ / 2}, {__DBL_MAX__, __DBL_MAX__}};
EXPORT const CGAffineTransform CGAffineTransformIdentity = {1, 0, 0, 1, 0, 0};

// ---- Rectangles ----

// Sizes may be negative. This is the same rectangle without that.
EXPORT CGRect CGRectStandardize(CGRect rect) {
    if (rect.size.width < 0) {
        rect.origin.x += rect.size.width;
        rect.size.width = -rect.size.width;
    }
    if (rect.size.height < 0) {
        rect.origin.y += rect.size.height;
        rect.size.height = -rect.size.height;
    }
    return rect;
}
EXPORT _Bool CGRectIsNull(CGRect rect) { return __builtin_isinf(rect.origin.x) || __builtin_isinf(rect.origin.y); }
EXPORT _Bool CGRectIsEmpty(CGRect rect) { return CGRectIsNull(rect) || rect.size.width == 0 || rect.size.height == 0; }
EXPORT _Bool CGRectIsInfinite(CGRect rect) {
    return rect.origin.x == CGRectInfinite.origin.x && rect.origin.y == CGRectInfinite.origin.y &&
           rect.size.width == CGRectInfinite.size.width && rect.size.height == CGRectInfinite.size.height;
}
EXPORT CGFloat CGRectGetMinX(CGRect rect) { return CGRectStandardize(rect).origin.x; }
EXPORT CGFloat CGRectGetMinY(CGRect rect) { return CGRectStandardize(rect).origin.y; }
EXPORT CGFloat CGRectGetMidX(CGRect rect) { return rect.origin.x + rect.size.width / 2; }
EXPORT CGFloat CGRectGetMidY(CGRect rect) { return rect.origin.y + rect.size.height / 2; }
EXPORT CGFloat CGRectGetMaxX(CGRect rect) { return CGRectGetMinX(rect) + CGRectStandardize(rect).size.width; }
EXPORT CGFloat CGRectGetMaxY(CGRect rect) { return CGRectGetMinY(rect) + CGRectStandardize(rect).size.height; }
EXPORT CGFloat CGRectGetWidth(CGRect rect) { return CGRectStandardize(rect).size.width; }
EXPORT CGFloat CGRectGetHeight(CGRect rect) { return CGRectStandardize(rect).size.height; }

EXPORT _Bool CGPointEqualToPoint(CGPoint left, CGPoint right) { return left.x == right.x && left.y == right.y; }
EXPORT _Bool CGSizeEqualToSize(CGSize left, CGSize right) {
    return left.width == right.width && left.height == right.height;
}
EXPORT _Bool CGRectEqualToRect(CGRect left, CGRect right) {
    left = CGRectStandardize(left);
    right = CGRectStandardize(right);
    return CGPointEqualToPoint(left.origin, right.origin) && CGSizeEqualToSize(left.size, right.size);
}

static CGFloat least(CGFloat a, CGFloat b) { return a < b ? a : b; }
static CGFloat most(CGFloat a, CGFloat b) { return a > b ? a : b; }
static CGRect between(CGFloat left, CGFloat top, CGFloat right, CGFloat bottom) {
    return CGRectMake(left, top, right - left, bottom - top);
}
EXPORT CGRect CGRectIntersection(CGRect a, CGRect b) {
    if (CGRectIsNull(a) || CGRectIsNull(b)) return CGRectNull;
    CGFloat left = most(CGRectGetMinX(a), CGRectGetMinX(b)), right = least(CGRectGetMaxX(a), CGRectGetMaxX(b));
    CGFloat top = most(CGRectGetMinY(a), CGRectGetMinY(b)), bottom = least(CGRectGetMaxY(a), CGRectGetMaxY(b));
    return left > right || top > bottom ? CGRectNull : between(left, top, right, bottom);
}
EXPORT _Bool CGRectIntersectsRect(CGRect a, CGRect b) { return !CGRectIsEmpty(CGRectIntersection(a, b)); }
EXPORT CGRect CGRectUnion(CGRect a, CGRect b) {
    if (CGRectIsNull(a)) return b;
    if (CGRectIsNull(b)) return a;
    return between(least(CGRectGetMinX(a), CGRectGetMinX(b)), least(CGRectGetMinY(a), CGRectGetMinY(b)),
                   most(CGRectGetMaxX(a), CGRectGetMaxX(b)), most(CGRectGetMaxY(a), CGRectGetMaxY(b)));
}
EXPORT _Bool CGRectContainsPoint(CGRect rect, CGPoint point) { return idunn_is_inside(point, CGRectStandardize(rect)); }
EXPORT _Bool CGRectContainsRect(CGRect outer, CGRect inner) {
    return CGRectEqualToRect(CGRectUnion(outer, inner), outer);
}
EXPORT CGRect CGRectOffset(CGRect rect, CGFloat x, CGFloat y) {
    if (CGRectIsNull(rect)) return rect;
    rect = CGRectStandardize(rect);
    return CGRectMake(rect.origin.x + x, rect.origin.y + y, rect.size.width, rect.size.height);
}
EXPORT CGRect CGRectInset(CGRect rect, CGFloat x, CGFloat y) {
    if (CGRectIsNull(rect)) return rect;
    rect = CGRectStandardize(rect);
    rect = CGRectMake(rect.origin.x + x, rect.origin.y + y, rect.size.width - 2 * x, rect.size.height - 2 * y);
    return rect.size.width < 0 || rect.size.height < 0 ? CGRectNull : rect;
}
EXPORT CGRect CGRectIntegral(CGRect rect) {
    if (CGRectIsNull(rect)) return rect;
    return between(floor(CGRectGetMinX(rect)), floor(CGRectGetMinY(rect)), ceil(CGRectGetMaxX(rect)),
                   ceil(CGRectGetMaxY(rect)));
}

// Cut a slice of a size from one edge.
EXPORT void CGRectDivide(CGRect rect, CGRect *slice, CGRect *rest, CGFloat amount, unsigned edge) {
    enum { MIN_X, MIN_Y, MAX_X, MAX_Y };
    CGRect whole = CGRectStandardize(rect);
    _Bool is_wide = edge == MIN_X || edge == MAX_X;
    CGFloat size = is_wide ? whole.size.width : whole.size.height;
    if (amount < 0) amount = 0;
    if (amount > size) amount = size;
    CGFloat first = edge == MIN_X || edge == MIN_Y ? amount : size - amount;
    CGRect low = whole, high = whole;
    if (is_wide) {
        low.size.width = first;
        high.origin.x += first;
        high.size.width -= first;
    } else {
        low.size.height = first;
        high.origin.y += first;
        high.size.height -= first;
    }
    _Bool is_low = edge == MIN_X || edge == MIN_Y;
    if (slice) *slice = is_low ? low : high;
    if (rest) *rest = is_low ? high : low;
}

// ---- Transforms ----

EXPORT CGAffineTransform CGAffineTransformMake(CGFloat a, CGFloat b, CGFloat c, CGFloat d, CGFloat tx, CGFloat ty) {
    return (CGAffineTransform){a, b, c, d, tx, ty};
}
EXPORT CGAffineTransform CGAffineTransformMakeTranslation(CGFloat x, CGFloat y) {
    return (CGAffineTransform){1, 0, 0, 1, x, y};
}
EXPORT CGAffineTransform CGAffineTransformMakeScale(CGFloat x, CGFloat y) {
    return (CGAffineTransform){x, 0, 0, y, 0, 0};
}
EXPORT CGAffineTransform CGAffineTransformMakeRotation(CGFloat angle) {
    CGFloat sine = sin(angle), cosine = cos(angle);
    return (CGAffineTransform){cosine, sine, -sine, cosine, 0, 0};
}
// First one, then the other.
EXPORT CGAffineTransform CGAffineTransformConcat(CGAffineTransform first, CGAffineTransform then) {
    return (CGAffineTransform){
        first.a * then.a + first.b * then.c,
        first.a * then.b + first.b * then.d,
        first.c * then.a + first.d * then.c,
        first.c * then.b + first.d * then.d,
        first.tx * then.a + first.ty * then.c + then.tx,
        first.tx * then.b + first.ty * then.d + then.ty,
    };
}
EXPORT CGAffineTransform CGAffineTransformTranslate(CGAffineTransform old, CGFloat x, CGFloat y) {
    return CGAffineTransformConcat(CGAffineTransformMakeTranslation(x, y), old);
}
EXPORT CGAffineTransform CGAffineTransformScale(CGAffineTransform old, CGFloat x, CGFloat y) {
    return CGAffineTransformConcat(CGAffineTransformMakeScale(x, y), old);
}
EXPORT CGAffineTransform CGAffineTransformRotate(CGAffineTransform old, CGFloat angle) {
    return CGAffineTransformConcat(CGAffineTransformMakeRotation(angle), old);
}
// One that cannot be inverted stays as it is.
EXPORT CGAffineTransform CGAffineTransformInvert(CGAffineTransform old) {
    CGFloat size = old.a * old.d - old.b * old.c;
    if (size == 0) return old;
    CGAffineTransform new = {old.d / size, -old.b / size, -old.c / size, old.a / size, 0, 0};
    new.tx = -(old.tx * new.a + old.ty * new.c);
    new.ty = -(old.tx * new.b + old.ty * new.d);
    return new;
}
EXPORT _Bool CGAffineTransformEqualToTransform(CGAffineTransform left, CGAffineTransform right) {
    return left.a == right.a && left.b == right.b && left.c == right.c && left.d == right.d && left.tx == right.tx &&
           left.ty == right.ty;
}
EXPORT _Bool CGAffineTransformIsIdentity(CGAffineTransform transform) {
    return CGAffineTransformEqualToTransform(transform, CGAffineTransformIdentity);
}
EXPORT CGPoint CGPointApplyAffineTransform(CGPoint point, CGAffineTransform transform) {
    return CGPointMake(point.x * transform.a + point.y * transform.c + transform.tx,
                       point.x * transform.b + point.y * transform.d + transform.ty);
}
EXPORT CGSize CGSizeApplyAffineTransform(CGSize size, CGAffineTransform transform) {
    return CGSizeMake(size.width * transform.a + size.height * transform.c,
                      size.width * transform.b + size.height * transform.d);
}
// The smallest rectangle around the four new corners.
EXPORT CGRect CGRectApplyAffineTransform(CGRect rect, CGAffineTransform transform) {
    if (CGRectIsNull(rect)) return rect;
    CGRect result = CGRectNull;
    for (int i = 0; i < 4; i++) {
        CGPoint corner = CGPointMake(i & 1 ? CGRectGetMaxX(rect) : CGRectGetMinX(rect),
                                     i & 2 ? CGRectGetMaxY(rect) : CGRectGetMinY(rect));
        corner = CGPointApplyAffineTransform(corner, transform);
        result = CGRectUnion(result, CGRectMake(corner.x, corner.y, 0, 0));
    }
    return result;
}
