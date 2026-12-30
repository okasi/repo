#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
// The display in pixels, held upright. Zero if it isn't known.
CGSize OKScreenSize(void);
// A picture of the screen as JPEG, for browsers that can't take video (video.h); one of these per viewer.
@interface OKScreen : NSObject
// nil when nothing changed since the last one, unless `force`.
- (NSData *)frame:(BOOL)force;
@property (readonly) BOOL works;
@end
