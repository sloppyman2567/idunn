// Compiled shaders, and the states that are made from them.
#include "Host.h"

@implementation BragiFunction
- (NSString *)name {
    return name;
}
- (NSUInteger)functionType {
    return HOST(bragi_function_type, host);
}
@end

@implementation BragiLibrary
- (NSArray *)functionNames {
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *name; (name = HOST_TEXT(bragi_library_name, host, names.count));) [names addObject:name];
    return names;
}
// A library of functions for pipelines, not one for other libraries.
- (NSUInteger)type {
    return 0;
}
- (NSString *)installName {
    return nil;
}
- (id<MTLFunction>)functionWithNumber:(object)number name:(NSString *)name error:(NSError **)error {
    if (!number) bragi_set_error(error, MTLLibraryErrorFunctionNotFound);
    BragiFunction *function = [[BragiFunction alloc] initWithHost:number device:device];
    if (function) function->name = [name copy];
    return function;
}
- (id<MTLFunction>)newFunctionWithName:(NSString *)name {
    object number = HOST(bragi_function_named, host, (word)name.UTF8String, 0, 0);
    return [self functionWithNumber:number name:name error:NULL];
}
- (id<MTLFunction>)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)values error:(NSError **)error {
    // The host takes a list without entries for one, but not NULL.
    static const struct bragi_constant none;
    NSUInteger count = values ? values->count : 0;
    word list = (word)(count ? values->values : &none);
    object number = HOST(bragi_function_named, host, (word)name.UTF8String, list, count * sizeof none);
    return [self functionWithNumber:number name:name error:error];
}
- (void)newFunctionWithName:(NSString *)name
             constantValues:(MTLFunctionConstantValues *)values
          completionHandler:(void (^)(id<MTLFunction> function, NSError *error))handler {
    values = [values copy];
    bragi_run_later(^{
        NSError *error = nil;
        id<MTLFunction> function = [self newFunctionWithName:name constantValues:values error:&error];
        handler(function, error);
    });
}
@end

@implementation BragiRenderPipeline
@end
@implementation BragiSampler
@end
@implementation BragiDepthStencil
@end

@implementation BragiComputePipeline
- (instancetype)initWithHost:(object)number device:(BragiDevice *)owner {
    if ((self = [super initWithHost:number device:owner])) HOST(bragi_compute_facts, number, IN(facts));
    return self;
}
- (NSUInteger)maxTotalThreadsPerThreadgroup {
    return facts.threads;
}
- (NSUInteger)threadExecutionWidth {
    return facts.width;
}
- (NSUInteger)staticThreadgroupMemoryLength {
    return facts.group_memory;
}
@end
