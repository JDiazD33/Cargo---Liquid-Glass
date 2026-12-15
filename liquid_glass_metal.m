#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <string.h>

enum { GlassWaveGrid = 24, GlassAperture = 26, GlassParameterCount = 31 };

@interface LiquidGlassMetal : NSObject
@property NSUInteger side;
@property (strong) id<MTLCommandQueue> queue;
@property (strong) id<MTLDevice> device;
@property (strong) id<MTLComputePipelineState> heightPipeline;
@property (strong) id<MTLComputePipelineState> shadePipeline;
@property (strong) id<MTLComputePipelineState> focusPipeline;
@property (strong) id<MTLBuffer> distance;
@property (strong) id<MTLBuffer> relief;
@property (strong) id<MTLBuffer> height;
@property (strong) id<MTLBuffer> pixels;
@property (strong) id<MTLBuffer> simulation;
@property (strong) id<MTLBuffer> radiance;
@end

@implementation LiquidGlassMetal
@end

static void report(char *buffer, size_t length, NSString *message, NSError *error) {
    snprintf(buffer, length, "%s%s%s", message.UTF8String, error ? ": " : "",
             error ? error.localizedDescription.UTF8String : "");
}

void *glass_metal_create(const char *shaderPath, uint32_t side, const float *distance, const float *relief,
                         char *message, size_t messageSize) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) {
            report(message, messageSize, @"Metal GPU is unavailable in this process", nil);
            return NULL;
        }
        NSUInteger length = (NSUInteger)side * side * sizeof(float);
        if (length > device.maxBufferLength) {
            report(message, messageSize, @"Resolution exceeds the Metal buffer limit", nil);
            return NULL;
        }

        NSError *error = nil;
        NSString *source = [NSString stringWithContentsOfFile:@(shaderPath) encoding:NSUTF8StringEncoding error:&error];
        if (!source) {
            report(message, messageSize, @"Could not load Metal shader", error);
            return NULL;
        }
        id<MTLLibrary> library = [device newLibraryWithSource:source options:nil error:&error];
        if (!library) {
            report(message, messageSize, @"Could not compile Metal shader", error);
            return NULL;
        }
        LiquidGlassMetal *state = [LiquidGlassMetal new];
        state.side = side;
        state.device = device;
        state.heightPipeline = [device newComputePipelineStateWithFunction:
            [library newFunctionWithName:@"glass_height"] error:&error];
        if (!state.heightPipeline) {
            report(message, messageSize, @"Could not create Metal height pipeline", error);
            return NULL;
        }
        state.shadePipeline = [device newComputePipelineStateWithFunction:
            [library newFunctionWithName:@"glass_shade"] error:&error];
        if (!state.shadePipeline) {
            report(message, messageSize, @"Could not create Metal optical pipeline", error);
            return NULL;
        }
        state.focusPipeline = [device newComputePipelineStateWithFunction:
            [library newFunctionWithName:@"glass_dof"] error:&error];
        if (!state.focusPipeline) {
            report(message, messageSize, @"Could not create Metal depth-of-field pipeline", error);
            return NULL;
        }
        state.queue = [device newCommandQueue];
        state.distance = [device newBufferWithBytes:distance length:length options:MTLResourceStorageModeShared];
        if (relief) {
            state.relief = [device newBufferWithBytes:relief length:length options:MTLResourceStorageModeShared];
        }
        state.height = [device newBufferWithLength:length options:MTLResourceStorageModePrivate];
        state.pixels = [device newBufferWithLength:length options:MTLResourceStorageModeShared];
        if (!state.queue || !state.distance || !state.height || !state.pixels || (relief && !state.relief)) {
            report(message, messageSize, @"Could not allocate Metal queues and buffers", nil);
            return NULL;
        }
        return (__bridge_retained void *)state;
    }
}

static void dispatchImage(id<MTLComputeCommandEncoder> encoder, id<MTLComputePipelineState> pipeline,
                          NSUInteger side) {
    NSUInteger width = pipeline.threadExecutionWidth;
    NSUInteger height = MIN(8, pipeline.maxTotalThreadsPerThreadgroup / width);
    [encoder dispatchThreads:MTLSizeMake(side, side, 1) threadsPerThreadgroup:MTLSizeMake(width, height, 1)];
    [encoder endEncoding];
}

int glass_metal_render(void *context, const float *parameters, const float *simulation, double *gpuTime,
                       char *message, size_t messageSize) {
    @autoreleasepool {
        LiquidGlassMetal *state = (__bridge LiquidGlassMetal *)context;
        uint32_t side = (uint32_t)state.side;
        if (simulation) {
            NSUInteger grid = (NSUInteger)parameters[GlassWaveGrid];
            NSUInteger length = grid * grid * sizeof(float);
            if (state.simulation.length < length) {
                state.simulation = [state.device newBufferWithLength:length options:MTLResourceStorageModeShared];
            }
            if (!state.simulation) {
                report(message, messageSize, @"Could not allocate Metal wave grid", nil);
                return 1;
            }
            memcpy(state.simulation.contents, simulation, length);
        }
        BOOL defocus = parameters[GlassAperture] > 0.0f;
        if (defocus && !state.radiance) {
            state.radiance = [state.device newBufferWithLength:state.height.length * 2
                 options:MTLResourceStorageModePrivate]; // half4 linear RGB + padding
            if (!state.radiance) {
                report(message, messageSize, @"Could not allocate Metal radiance buffer", nil);
                return 1;
            }
        }
        id<MTLCommandBuffer> commands = [state.queue commandBuffer];
        id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
        if (!encoder) {
            report(message, messageSize, @"Could not encode Metal height pass", nil);
            return 1;
        }
        [encoder setComputePipelineState:state.heightPipeline];
        [encoder setBuffer:state.distance offset:0 atIndex:0];
        [encoder setBuffer:state.height offset:0 atIndex:1];
        [encoder setBytes:&side length:sizeof(side) atIndex:2];
        [encoder setBytes:parameters length:GlassParameterCount * sizeof(float) atIndex:3];
        [encoder setBuffer:state.simulation ?: state.distance offset:0 atIndex:4];
        [encoder setBuffer:state.relief ?: state.distance offset:0 atIndex:5];
        dispatchImage(encoder, state.heightPipeline, side);

        encoder = [commands computeCommandEncoder];
        if (!encoder) {
            report(message, messageSize, @"Could not encode Metal optical pass", nil);
            return 1;
        }
        [encoder setComputePipelineState:state.shadePipeline];
        [encoder setBuffer:state.distance offset:0 atIndex:0];
        [encoder setBuffer:state.height offset:0 atIndex:1];
        [encoder setBuffer:state.pixels offset:0 atIndex:2];
        [encoder setBytes:&side length:sizeof(side) atIndex:3];
        [encoder setBytes:parameters length:GlassParameterCount * sizeof(float) atIndex:4];
        [encoder setBuffer:state.radiance ?: state.height offset:0 atIndex:5];
        dispatchImage(encoder, state.shadePipeline, side);

        if (defocus) {
            encoder = [commands computeCommandEncoder];
            if (!encoder) {
                report(message, messageSize, @"Could not encode Metal depth-of-field pass", nil);
                return 1;
            }
            [encoder setComputePipelineState:state.focusPipeline];
            [encoder setBuffer:state.distance offset:0 atIndex:0];
            [encoder setBuffer:state.radiance offset:0 atIndex:1];
            [encoder setBuffer:state.pixels offset:0 atIndex:2];
            [encoder setBytes:&side length:sizeof(side) atIndex:3];
            [encoder setBytes:parameters length:GlassParameterCount * sizeof(float) atIndex:4];
            dispatchImage(encoder, state.focusPipeline, side);
        }

        [commands commit];
        [commands waitUntilCompleted];
        if (commands.status != MTLCommandBufferStatusCompleted) {
            report(message, messageSize, @"Metal command failed", commands.error);
            return 1;
        }
        *gpuTime = commands.GPUEndTime - commands.GPUStartTime;
        return 0;
    }
}

void *glass_metal_pixels(void *context) {
    LiquidGlassMetal *state = (__bridge LiquidGlassMetal *)context;
    return state.pixels.contents;
}

void glass_metal_destroy(void *context) {
    __unused id state = (__bridge_transfer LiquidGlassMetal *)context;
}
