// iOS 6's status bar, drawn with its own images (OK_LOOK_DIR) from plain values, so it
// knows nothing of iOS's status bar classes. ClassicBar.x fills it in.
#pragma once
#import <UIKit/UIKit.h>

UIImage *OKLookImage(NSString *name);       // nil until the images are there
void OKLookForgetImages(void);              // they changed on disk

@interface OKClassicBarView : UIView
// What to show; leave out what isn't there. Only a changed set is drawn again.
//   time, service, network*, percent, nav     NSString  (* "3_WifiBars", "DataTypeLTE", or text such as "5G")
//   signal (0-5), battery (0-100), batteryState (0 in use, 1 charging, 2 charged), headset (0-100), dot (width)
//   quiet, airplane, forward, vpn, activity, bluetooth, airplay, tty, alarm, location, rotation, siri   @YES
@property (nonatomic, copy) NSDictionary *items;
// Behind the glyphs: a UIColor, an image name such as "InCall_Base", or nil for nothing.
@property (nonatomic, strong) id base;
// Where the space kept for "dot" ended up.
@property (nonatomic, readonly) CGRect dotFrame;
@end
