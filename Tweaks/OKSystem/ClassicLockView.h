// The iOS 6 Lock Screen's two bars: clock on top, "slide to unlock" below.
// Plain UIKit with no private API, so it can be run and checked in the
// Simulator. ClassicLock.x puts it on the real Lock Screen.
#pragma once
#import <UIKit/UIKit.h>

@interface OKClassicLockView : UIView
@property (nonatomic, copy) void (^onUnlock)(void);   // the knob was let go at the end
// Open Camera, and call done once it's on screen: after a drag, black covers
// everything until then.
@property (nonatomic, copy) void (^onCamera)(BOOL dragged, void (^done)(void));
// For dragging the camera up: a picture of the whole screen, and the view to move it in.
@property (nonatomic, copy) UIView *(^screenPicture)(void);
@property (nonatomic, copy) UIView *(^liftHost)(void);
@property (nonatomic, copy) void (^onHold)(BOOL held);   // a finger is on the knob or the camera
@property (nonatomic) BOOL showsCamera;
// Solid bars while notifications scroll underneath, so text never shows through.
- (void)setTopCovered:(BOOL)top bottomCovered:(BOOL)bottom;
- (void)updateClock;
- (void)slideAway;                        // unlocking: the bars leave the screen
- (void)resetAnimated:(BOOL)animated;     // bars and knob back in place
+ (CGFloat)topHeightForBounds:(CGRect)b safeArea:(UIEdgeInsets)s;
+ (CGFloat)bottomHeightForBounds:(CGRect)b safeArea:(UIEdgeInsets)s;
@end
