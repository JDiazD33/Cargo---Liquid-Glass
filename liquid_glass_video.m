#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <unistd.h>

#import "Cargo/Writer.h"

static NSString *fail(NSString *message, NSError *error) {
    return error ? [NSString stringWithFormat:@"%@: %@", message, error.localizedDescription] : message;
}

NSString *cargoWriteMovie(NSURL *output, NSInteger side, int32_t fps, int64_t frameCount,
                          BOOL prores, NSURL *audioURL, BOOL (^render)(CVPixelBufferRef, int64_t)) {
    @autoreleasepool {
        CMTime end = CMTimeMake(frameCount, fps);
        NSError *error = nil;
        AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:output
            fileType:(prores ? AVFileTypeQuickTimeMovie : AVFileTypeMPEG4) error:&error];
        if (!writer) return fail(@"Could not open movie output", error);
        writer.shouldOptimizeForNetworkUse = !prores;

        NSMutableDictionary *videoSettings = [@{
            AVVideoCodecKey: prores ? AVVideoCodecTypeAppleProRes422 : AVVideoCodecTypeH264,
            AVVideoWidthKey: @(side), AVVideoHeightKey: @(side),
            AVVideoColorPropertiesKey: @{
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            },
        } mutableCopy];
        if (!prores) {
            videoSettings[AVVideoCompressionPropertiesKey] = @{
                AVVideoAverageBitRateKey: @(MAX(300000, (double)side * side * fps * 0.20)),
                AVVideoExpectedSourceFrameRateKey: @(fps),
                AVVideoMaxKeyFrameIntervalKey: @(fps * 2),
            };
        }
        AVAssetWriterInput *video = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                                                      outputSettings:videoSettings];
        if (![writer canAddInput:video]) return fail(@"Video codec or resolution is unavailable", nil);
        [writer addInput:video];
        AVAssetWriterInputPixelBufferAdaptor *adaptor =
            [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:video
                sourcePixelBufferAttributes:@{
                    (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
                    (id)kCVPixelBufferMetalCompatibilityKey: @YES,
                    (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
                    (id)kCVPixelBufferWidthKey: @(side), (id)kCVPixelBufferHeightKey: @(side),
                }];

        AVAssetReader *reader = nil;
        AVAssetReaderTrackOutput *sourceAudio = nil;
        AVAssetWriterInput *targetAudio = nil;
        if (audioURL) {
            AVURLAsset *asset = [AVURLAsset URLAssetWithURL:audioURL options:nil];
            AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
            if (!track) return fail(@"Audio file has no readable track", nil);
            reader = [[AVAssetReader alloc] initWithAsset:asset error:&error];
            if (!reader) return fail(@"Could not open audio track", error);
            reader.timeRange = CMTimeRangeMake(kCMTimeZero, end);
            sourceAudio = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{
                AVFormatIDKey: @(kAudioFormatLinearPCM), AVLinearPCMBitDepthKey: @16,
                AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsFloatKey: @NO,
                AVLinearPCMIsNonInterleaved: @NO,
            }];
            sourceAudio.alwaysCopiesSampleData = NO;
            if (![reader canAddOutput:sourceAudio]) return fail(@"Could not decode audio track", nil);
            [reader addOutput:sourceAudio];
            if (![reader startReading]) return fail(@"Could not read audio samples", reader.error);
        }

        CMSampleBufferRef sample = sourceAudio ? [sourceAudio copyNextSampleBuffer] : NULL;
        if (sourceAudio && !sample) return fail(@"Audio track has no samples", reader.error);
        if (sample) {
            CMAudioFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
            const AudioStreamBasicDescription *stream = CMAudioFormatDescriptionGetStreamBasicDescription(format);
            if (!stream || !stream->mChannelsPerFrame) {
                CFRelease(sample);
                return fail(@"Unreadable audio sample format", nil);
            }
            // AVAssetWriter's AAC converter can downmix and resample to a bounded output format.
            NSUInteger channels = MIN(2, stream->mChannelsPerFrame);
            double sampleRate = stream->mSampleRate > 44100 ? 48000 : 44100;
            NSDictionary *audioSettings = prores ? @{
                AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(stream->mSampleRate),
                AVNumberOfChannelsKey: @(channels), AVLinearPCMBitDepthKey: @16,
                AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO,
            } : @{
                AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @(sampleRate),
                AVNumberOfChannelsKey: @(channels), AVEncoderBitRateKey: @(channels == 1 ? 96000 : 160000),
            };
            targetAudio = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
                outputSettings:audioSettings sourceFormatHint:format];
            if (![writer canAddInput:targetAudio]) {
                CFRelease(sample);
                return fail(@"Could not configure movie audio", nil);
            }
            [writer addInput:targetAudio];
        }
        if (![writer startWriting]) {
            if (sample) CFRelease(sample);
            return fail(@"Could not start movie encoding", writer.error);
        }
        [writer startSessionAtSourceTime:kCMTimeZero];

        int64_t frame = 0;
        NSString *failure = nil;
        NSUInteger stalls = 0;
        while ((frame < frameCount || sample) && writer.status == AVAssetWriterStatusWriting) {
            @autoreleasepool {
                CMTime videoTime = CMTimeMake(frame, fps);
                BOOL videoReady = frame < frameCount && video.readyForMoreMediaData;
                BOOL audioReady = sample && targetAudio.readyForMoreMediaData;
                if (audioReady && (!videoReady || CMTimeCompare(
                    CMSampleBufferGetPresentationTimeStamp(sample), videoTime) <= 0)) {
                    BOOL appended = [targetAudio appendSampleBuffer:sample];
                    CFRelease(sample);
                    sample = appended ? [sourceAudio copyNextSampleBuffer] : NULL;
                    if (!appended || reader.status == AVAssetReaderStatusFailed) {
                        failure = @"Could not append audio";
                        break;
                    }
                    if (!sample) [targetAudio markAsFinished];
                    stalls = 0;
                } else if (videoReady) {
                    CVPixelBufferRef buffer = NULL;
                    if (CVPixelBufferPoolCreatePixelBuffer(NULL, adaptor.pixelBufferPool, &buffer) != kCVReturnSuccess) {
                        failure = @"Could not allocate video pixel buffer";
                        break;
                    }
                    BOOL ok = render(buffer, frame) && [adaptor appendPixelBuffer:buffer withPresentationTime:videoTime];
                    CVPixelBufferRelease(buffer);
                    if (!ok) {
                        failure = @"Could not append video frame";
                        break;
                    }
                    if (++frame == frameCount) [video markAsFinished];
                    stalls = 0;
                } else {
                    if (++stalls == 15000) {
                        failure = @"Timed out waiting for the movie encoder";
                        break;
                    }
                    usleep(2000);
                }
            }
        }
        if (sample) CFRelease(sample);
        if (failure || writer.status != AVAssetWriterStatusWriting) {
            NSError *encodingError = writer.error ?: reader.error;
            [writer cancelWriting];
            return fail(failure ?: @"Movie encoding failed", encodingError);
        }
        [writer endSessionAtSourceTime:end];
        dispatch_semaphore_t completed = dispatch_semaphore_create(0);
        [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(completed); }];
        dispatch_semaphore_wait(completed, DISPATCH_TIME_FOREVER);
        if (writer.status != AVAssetWriterStatusCompleted) return fail(@"Could not finalize movie", writer.error);
        return nil;
    }
}

#ifndef CARGO_APP
static BOOL readFrame(CVPixelBufferRef buffer, uint8_t *rgb, size_t side) {
    size_t bytes = side * side * 3;
    if (fread(rgb, 1, bytes, stdin) != bytes) return NO;
    CVPixelBufferLockBaseAddress(buffer, 0);
    size_t stride = CVPixelBufferGetBytesPerRow(buffer);
    uint8_t *base = CVPixelBufferGetBaseAddress(buffer);
    for (size_t y = 0; y < side; y++) {
        const uint8_t *source = rgb + y * side * 3;
        uint8_t *target = base + y * stride;
        for (size_t x = 0; x < side; x++) {
            target[4*x] = source[3*x + 2];
            target[4*x + 1] = source[3*x + 1];
            target[4*x + 2] = source[3*x];
            target[4*x + 3] = 255;
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    return YES;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 7) return 1;
        NSURL *output = [NSURL fileURLWithPath:@(argv[1])];
        NSInteger side = atoi(argv[2]);
        int32_t fps = atoi(argv[3]);
        int64_t count = strtoll(argv[4], NULL, 10);
        BOOL prores = [@(argv[5]) isEqualToString:@"prores"];
        NSURL *audio = [@(argv[6]) isEqualToString:@"-"] ? nil : [NSURL fileURLWithPath:@(argv[6])];
        uint8_t *rgb = malloc((size_t)side * side * 3);
        if (!rgb) return 1;
        NSString *error = cargoWriteMovie(output, side, fps, count, prores, audio,
            ^BOOL(CVPixelBufferRef buffer, int64_t index) {
                return readFrame(buffer, rgb, (size_t)side);
            });
        free(rgb);
        if (error) fprintf(stderr, "%s\n", error.UTF8String);
        return error ? 1 : 0;
    }
}
#endif
