//
//  MSStreamConfigFactory.m
//  Moonshine
//
//  Ported from -[MainFrameViewController prepareToStreamApp:].
//

#import "MSStreamConfigFactory.h"
#import "DataManager.h"
#import "TemporarySettings.h"
#import "TemporaryHost.h"
#import "ControllerSupport.h"
#import "StreamFrameViewController.h"

#include <Limelight.h>

@import VideoToolbox;
@import AVFoundation;

@implementation MSStreamConfigFactory

+ (StreamConfiguration*) configForApp:(TemporaryApp*)app bitrateKbps:(NSInteger)bitrateKbps {
    StreamConfiguration* config = [[StreamConfiguration alloc] init];
    config.host = app.host.activeAddress;
    config.httpsPort = app.host.httpsPort;
    config.appID = app.id;
    config.appName = app.name;
    config.serverCert = app.host.serverCert;

    DataManager* dataMan = [[DataManager alloc] init];
    TemporarySettings* streamSettings = [dataMan getSettings];

    config.frameRate = [streamSettings.framerate intValue];
    // Don't stream more FPS than the display can show
    if (config.frameRate > [UIScreen mainScreen].maximumFramesPerSecond) {
        config.frameRate = (int)[UIScreen mainScreen].maximumFramesPerSecond;
    }

    config.height = [streamSettings.height intValue];
    config.width = [streamSettings.width intValue];

    config.bitRate = bitrateKbps > 0 ? (int)bitrateKbps : [streamSettings.bitrate intValue];
    config.optimizeGameSettings = streamSettings.optimizeGames;
    config.playAudioOnPC = streamSettings.playAudioOnPC;
    config.useFramePacing = streamSettings.useFramePacing;
    config.swapABXYButtons = streamSettings.swapABXYButtons;

    // multiController must be set before calling getConnectedGamepadMask
    config.multiController = streamSettings.multiController;
    config.gamepadMask = [ControllerSupport getConnectedGamepadMask:config];

    int physicalOutputChannels = (int)[AVAudioSession sharedInstance].maximumOutputNumberOfChannels;
    int numberOfChannels = MIN([streamSettings.audioConfig intValue], physicalOutputChannels);
    if (numberOfChannels >= 8) {
        config.audioConfiguration = AUDIO_CONFIGURATION_71_SURROUND;
    }
    else if (numberOfChannels >= 6) {
        config.audioConfiguration = AUDIO_CONFIGURATION_51_SURROUND;
    }
    else {
        config.audioConfiguration = AUDIO_CONFIGURATION_STEREO;
    }

    config.serverCodecModeSupport = app.host.serverCodecModeSupport;

    switch (streamSettings.preferredCodec) {
        case CODEC_PREF_AV1:
            if (VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)) {
                config.supportedVideoFormats |= VIDEO_FORMAT_AV1_MAIN8;
            }
            // Fall-through
        case CODEC_PREF_AUTO:
        case CODEC_PREF_HEVC:
            if (VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) {
                config.supportedVideoFormats |= VIDEO_FORMAT_H265;
            }
            // Fall-through
        case CODEC_PREF_H264:
            config.supportedVideoFormats |= VIDEO_FORMAT_H264;
            break;
    }

    if ((config.width > 4096 || config.height > 4096 || streamSettings.enableHdr) && VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) {
        config.supportedVideoFormats |= VIDEO_FORMAT_H265;
        if (streamSettings.enableHdr && (AVPlayer.availableHDRModes & AVPlayerHDRModeHDR10) != 0) {
            config.supportedVideoFormats |= VIDEO_FORMAT_H265_MAIN10;
        }
    }

    if ((config.supportedVideoFormats & VIDEO_FORMAT_MASK_AV1) && streamSettings.enableHdr &&
        VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) && (AVPlayer.availableHDRModes & AVPlayerHDRModeHDR10) != 0) {
        config.supportedVideoFormats |= VIDEO_FORMAT_AV1_MAIN10;
    }

    return config;
}

+ (UIViewController*) streamControllerForApp:(TemporaryApp*)app bitrateKbps:(NSInteger)bitrateKbps {
    StreamFrameViewController* controller = [[StreamFrameViewController alloc] init];
    controller.streamConfig = [self configForApp:app bitrateKbps:bitrateKbps];
    return controller;
}

+ (void) observeStream:(UIViewController*)controller
             connected:(void (^)(void))connected
            firstFrame:(void (^)(void))firstFrame {
    if (![controller isKindOfClass:[StreamFrameViewController class]]) {
        return;
    }
    StreamFrameViewController* stream = (StreamFrameViewController*)controller;
    stream.connectionStartedHandler = connected;
    stream.firstFrameHandler = firstFrame;
}

+ (void) observeFailure:(UIViewController*)controller
                handler:(void (^)(NSDictionary<NSString*, id>* failure))handler {
    if ([controller isKindOfClass:[StreamFrameViewController class]]) {
        ((StreamFrameViewController*)controller).launchFailureHandler = handler;
    }
}

+ (void) setInputSuppressed:(BOOL)suppressed onStream:(UIViewController*)controller {
    if ([controller isKindOfClass:[StreamFrameViewController class]]) {
        ((StreamFrameViewController*)controller).inputSuppressed = suppressed;
    }
}

+ (void) endStream:(UIViewController*)controller {
    if ([controller isKindOfClass:[StreamFrameViewController class]]) {
        [(StreamFrameViewController*)controller returnToMainFrame];
    }
}

+ (uint32_t) preferredCodecOf:(TemporarySettings*)settings {
    return (uint32_t)settings.preferredCodec;
}

@end
