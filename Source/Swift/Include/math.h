#pragma once
#include_next <math.h>
__BEGIN_DECLS
double j0(double x), j1(double x), y0(double x), y1(double x);
double jn(int order, double x), yn(int order, double x);
__END_DECLS
