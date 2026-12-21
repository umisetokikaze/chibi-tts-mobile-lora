#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Converts a local 1–60 second recording to mono 24 kHz PCM16 WAV. The caller
// holds any security-scoped access to source for this synchronous call.
FOUNDATION_EXPORT BOOL CHConvertRecording(NSURL *source, NSURL *destination,
                                          NSError * _Nullable * _Nullable error);

NS_ASSUME_NONNULL_END
