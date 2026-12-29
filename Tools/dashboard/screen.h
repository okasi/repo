#import <Foundation/Foundation.h>
// A picture of the screen as JPEG; one of these per viewer.
@interface OKScreen : NSObject
// nil when nothing changed since the last one, unless `force`.
- (NSData *)frame:(BOOL)force;
@property (readonly) BOOL works;
@end
