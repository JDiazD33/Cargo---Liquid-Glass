#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>

NS_ASSUME_NONNULL_BEGIN
/// A nil result means the movie was successfully finalized.
NSString * _Nullable cargoWriteMovie(NSURL *url, NSInteger side, int32_t fps, int64_t frames,
                                    BOOL prores, NSURL * _Nullable audioURL,
                                    BOOL (^render)(CVPixelBufferRef, int64_t));
NS_ASSUME_NONNULL_END
