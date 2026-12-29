// iOS 6's volume and ringer popup, Low Battery alert and charging battery.
// Plain UIKit, so it can run in the Simulator too; ClassicHUD.x puts it on screen.
#import <UIKit/UIKit.h>
#import "ClassicHUDArt.h"

CGFloat OKClassicScale(CGSize screen);        // from iOS 6's 320 pt wide screen to this one
NSString *OKClassicString(NSString *key);     // iOS 6's own wording, in the phone's language

@interface OKClassicHUDView : UIView
- (instancetype)initWithScale:(CGFloat)scale;
// Below 0 hides the 16 blocks.
- (void)showGlyph:(OKGlyph)glyph title:(NSString *)title subtitle:(NSString *)subtitle level:(float)level;
@end

@interface OKClassicAlertView : UIView
@property (nonatomic, copy) void (^onDismiss)(void);
@property (nonatomic) CGFloat statusHeight;
- (instancetype)initWithFrame:(CGRect)frame title:(NSString *)title message:(NSString *)message button:(NSString *)button;
- (void)appear;
- (void)dismiss;   // calls onDismiss once it's gone
@end

@interface OKClassicBatteryView : UIView
+ (CGSize)sizeForScale:(CGFloat)scale;
// Level 0 to 1. Percent is shown under the battery, unless it's nil.
- (void)setLevel:(float)level low:(BOOL)low percent:(NSString *)percent;
@end
