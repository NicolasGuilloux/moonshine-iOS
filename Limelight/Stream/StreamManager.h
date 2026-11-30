//
//  StreamManager.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "StreamConfiguration.h"
#import "Connection.h"

@class HttpResponse;

@interface StreamManager : NSOperation

// Moonshine: what StreamManager gave up on, set before launchFailed: so the
// app can say why (an empty or malformed reply reads as no message at all).
// failedRequest: serverinfo, launch or resume. failedReason: status,
// no_session, missing_tags, not_paired or other.
@property (atomic, readonly) NSString* failedRequest;
@property (atomic, readonly) NSString* failedReason;
@property (atomic, readonly) HttpResponse* failedResponse;

- (id) initWithConfig:(StreamConfiguration*)config renderView:(UIView*)view connectionCallbacks:(id<ConnectionCallbacks>)callback;

- (void) stopStream;

- (NSString*) getStatsOverlayText;

@end
