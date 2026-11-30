//
//  MSStreamConfigFactory.h
//  Moonshine
//
//  Builds the stream configuration for an app, the way Moonlight's
//  MainFrameViewController does, with an optional bitrate override.
//

#import <UIKit/UIKit.h>
#import "StreamConfiguration.h"
#import "TemporaryApp.h"
#import "TemporarySettings.h"

NS_ASSUME_NONNULL_BEGIN

@interface MSStreamConfigFactory : NSObject

/// bitrateKbps <= 0 keeps the bitrate from the settings.
+ (StreamConfiguration*) configForApp:(TemporaryApp*)app bitrateKbps:(NSInteger)bitrateKbps;

/// Moonlight's stream view controller, ready to push. Kept behind this
/// factory because its header pulls in the generated Swift header.
+ (UIViewController*) streamControllerForApp:(TemporaryApp*)app bitrateKbps:(NSInteger)bitrateKbps;

/// Calls back on the main thread once the stream's connection is up, and
/// once at its first decoded frame. `controller` comes from
/// streamControllerForApp:bitrateKbps:.
+ (void) observeStream:(UIViewController*)controller
             connected:(void (^)(void))connected
            firstFrame:(void (^)(void))firstFrame;

/// Calls back on the main thread when the stream does not start: a failed
/// serverinfo, launch or resume (with Sunshine's reply), or a failed
/// connection stage. Moonlight's own alert is not shown then. Keys: step,
/// reason, message, statusCode, statusMessage, httpStatus, body, stage,
/// errorCode.
+ (void) observeFailure:(UIViewController*)controller
                handler:(void (^)(NSDictionary<NSString*, id>* failure))handler;

/// While YES, controller, mouse and keyboard input stays on the device.
+ (void) setInputSuppressed:(BOOL)suppressed onStream:(UIViewController*)controller;

/// Ends the stream the way the stream view does (edge swipe, quit combo):
/// pops back to the root, which disconnects.
+ (void) endStream:(UIViewController*)controller;

/// The codec preference of the settings (0 auto, 1 H.264, 2 HEVC, 3 AV1).
+ (uint32_t) preferredCodecOf:(TemporarySettings*)settings;

@end

NS_ASSUME_NONNULL_END
