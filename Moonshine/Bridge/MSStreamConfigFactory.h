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

/// The codec preference of the settings (0 auto, 1 H.264, 2 HEVC, 3 AV1).
+ (uint32_t) preferredCodecOf:(TemporarySettings*)settings;

@end

NS_ASSUME_NONNULL_END
