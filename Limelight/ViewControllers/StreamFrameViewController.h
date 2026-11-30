//
//  StreamFrameViewController.h
//  Moonlight
//
//  Created by Diego Waxemberg on 1/18/14.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "Connection.h"
#import "StreamConfiguration.h"
#import "StreamView.h"

#import <UIKit/UIKit.h>

#if TARGET_OS_TV
@import GameController;

@interface StreamFrameViewController : GCEventViewController <ConnectionCallbacks, ControllerSupportDelegate, UserInteractionDelegate, UIScrollViewDelegate>
#else
@interface StreamFrameViewController : UIViewController <ConnectionCallbacks, ControllerSupportDelegate, UserInteractionDelegate, UIScrollViewDelegate>
#endif
@property (nonatomic) StreamConfiguration* streamConfig;

// Moonshine: called on the main thread once the connection is up, and once
// at the first decoded frame (the launch screen waits on them).
@property (nonatomic, copy) void (^connectionStartedHandler)(void);
@property (nonatomic, copy) void (^firstFrameHandler)(void);
// Moonshine: while YES, controller, mouse and keyboard input stays on the
// device (the launch screen covers the stream).
@property (nonatomic) BOOL inputSuppressed;
// Moonshine: when set, a launch failure (serverinfo, launch, resume) or a
// failed connection stage is handed over on the main thread instead of
// Moonlight's alert, which the launch screen would cover. Keys: step
// (serverinfo, launch, resume, connection), reason, message, statusCode,
// statusMessage, httpStatus, body, stage, errorCode.
@property (nonatomic, copy) void (^launchFailureHandler)(NSDictionary<NSString*, id>* failure);

-(void)updatePreferredDisplayMode:(BOOL)streamActive;
-(void)returnToMainFrame;

@end
