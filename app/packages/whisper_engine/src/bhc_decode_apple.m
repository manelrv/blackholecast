// iOS / macOS decoder: AVAssetReader converts any format AVFoundation can open
// (mp3, m4a/aac, wav, caf, ...) to 16 kHz mono float PCM, one time range at a
// time. Ogg/Opus is not supported by AVFoundation: that is reported as
// BHC_ERR_UNSUPPORTED_FORMAT.
//
// This file is compiled without ARC (like the vendored ggml-metal sources).
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#include <stdlib.h>
#include <string.h>

#include "bhc_decode.h"

static AVAssetTrack* bhc_audio_track(AVURLAsset* asset, char* err, int err_len, int* code) {
  __block NSArray<AVAssetTrack*>* tracks = nil;
  __block NSError* load_error = nil;
  dispatch_semaphore_t sem = dispatch_semaphore_create(0);
  [asset loadTracksWithMediaType:AVMediaTypeAudio
               completionHandler:^(NSArray<AVAssetTrack*>* t, NSError* e) {
                 tracks = [t retain];
                 load_error = [e retain];
                 dispatch_semaphore_signal(sem);
               }];
  dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
  dispatch_release(sem);
  [tracks autorelease];
  [load_error autorelease];
  if (tracks.count == 0) {
    bhc_set_error(err, err_len, "no readable audio track (%s)",
                  load_error ? load_error.localizedDescription.UTF8String : "unsupported format");
    *code = BHC_ERR_UNSUPPORTED_FORMAT;
    return nil;
  }
  return tracks.firstObject;
}

static AVURLAsset* bhc_open(const char* path, char* err, int err_len, int* code) {
  NSString* p = [NSString stringWithUTF8String:path];
  if (![[NSFileManager defaultManager] isReadableFileAtPath:p]) {
    bhc_set_error(err, err_len, "cannot read audio file: %s", path);
    *code = BHC_ERR_DECODE;
    return nil;
  }
  return [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:p]
                             options:@{AVURLAssetPreferPreciseDurationAndTimingKey : @YES}];
}

int bhc_platform_duration_ms(const char* path, int64_t* out_ms, char* err, int err_len) {
  @autoreleasepool {
    int code = BHC_ERR_DECODE;
    AVURLAsset* asset = bhc_open(path, err, err_len, &code);
    if (!asset) return code;
    AVAssetTrack* track = bhc_audio_track(asset, err, err_len, &code);
    if (!track) return code;
    CMTime d = track.timeRange.duration;
    if (!CMTIME_IS_NUMERIC(d)) d = asset.duration;
    if (!CMTIME_IS_NUMERIC(d)) {
      bhc_set_error(err, err_len, "unknown audio duration");
      return BHC_ERR_DECODE;
    }
    *out_ms = (int64_t)(CMTimeGetSeconds(d) * 1000.0 + 0.5);
    return BHC_OK;
  }
}

int bhc_platform_decode(const char* path, int64_t start_ms, int64_t end_ms,
                        const volatile int* cancel, float** out, int64_t* count, char* err,
                        int err_len) {
  *out = NULL;
  *count = 0;
  @autoreleasepool {
    int code = BHC_ERR_DECODE;
    AVURLAsset* asset = bhc_open(path, err, err_len, &code);
    if (!asset) return code;
    AVAssetTrack* track = bhc_audio_track(asset, err, err_len, &code);
    if (!track) return code;

    NSError* error = nil;
    AVAssetReader* reader = [AVAssetReader assetReaderWithAsset:asset error:&error];
    if (!reader) {
      bhc_set_error(err, err_len, "cannot open reader: %s", error.localizedDescription.UTF8String);
      return BHC_ERR_DECODE;
    }
    NSDictionary* settings = @{
      AVFormatIDKey : @(kAudioFormatLinearPCM),
      AVSampleRateKey : @16000,
      AVNumberOfChannelsKey : @1,
      AVLinearPCMBitDepthKey : @32,
      AVLinearPCMIsFloatKey : @YES,
      AVLinearPCMIsBigEndianKey : @NO,
      AVLinearPCMIsNonInterleaved : @NO,
    };
    AVAssetReaderTrackOutput* output =
        [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:settings];
    output.alwaysCopiesSampleData = NO;
    if (![reader canAddOutput:output]) {
      bhc_set_error(err, err_len, "cannot convert this audio track to 16 kHz PCM");
      return BHC_ERR_UNSUPPORTED_FORMAT;
    }
    [reader addOutput:output];

    CMTime start = CMTimeMake(start_ms, 1000);
    CMTime duration = end_ms < 0 ? kCMTimePositiveInfinity : CMTimeMake(end_ms - start_ms, 1000);
    reader.timeRange = CMTimeRangeMake(start, duration);

    if (![reader startReading]) {
      bhc_set_error(err, err_len, "cannot read audio: %s",
                    reader.error.localizedDescription.UTF8String);
      return BHC_ERR_DECODE;
    }

    int64_t capacity = end_ms < 0 ? 16000 * 60 : (end_ms - start_ms) * 16 + 16000;
    float* buf = (float*)malloc((size_t)capacity * sizeof(float));
    if (!buf) {
      bhc_set_error(err, err_len, "out of memory");
      return BHC_ERR_DECODE;
    }
    int64_t n = 0;
    int64_t max_samples = end_ms < 0 ? INT64_MAX : (end_ms - start_ms) * 16;

    for (;;) {
      if (cancel && __atomic_load_n(cancel, __ATOMIC_SEQ_CST)) {
        [reader cancelReading];
        free(buf);
        return BHC_ERR_CANCELLED;
      }
      CMSampleBufferRef sample = [output copyNextSampleBuffer];
      if (!sample) break;
      CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
      size_t bytes = block ? CMBlockBufferGetDataLength(block) : 0;
      int64_t frames = (int64_t)(bytes / sizeof(float));
      if (frames > 0) {
        if (n + frames > max_samples) frames = max_samples - n;
        if (n + frames > capacity) {
          while (n + frames > capacity) capacity *= 2;
          float* nb = (float*)realloc(buf, (size_t)capacity * sizeof(float));
          if (!nb) {
            CFRelease(sample);
            free(buf);
            bhc_set_error(err, err_len, "out of memory");
            return BHC_ERR_DECODE;
          }
          buf = nb;
        }
        if (frames > 0) {
          OSStatus st = CMBlockBufferCopyDataBytes(block, 0, (size_t)frames * sizeof(float),
                                                   buf + n);
          if (st != kCMBlockBufferNoErr) {
            CFRelease(sample);
            free(buf);
            bhc_set_error(err, err_len, "cannot copy decoded audio (%d)", (int)st);
            return BHC_ERR_DECODE;
          }
          n += frames;
        }
      }
      CFRelease(sample);
      if (n >= max_samples) break;
    }

    if (reader.status == AVAssetReaderStatusFailed) {
      free(buf);
      bhc_set_error(err, err_len, "decoding failed: %s",
                    reader.error.localizedDescription.UTF8String);
      return BHC_ERR_DECODE;
    }
    if (n >= max_samples) [reader cancelReading];
    *out = buf;
    *count = n;
    return BHC_OK;
  }
}
