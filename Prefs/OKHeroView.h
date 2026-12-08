#import <UIKit/UIKit.h>

@interface OKChip : NSObject
@property (copy) NSString *title, *symbol;
@property (strong) UIColor *tint;
@property BOOL on;
@end

@interface OKHeroView : UIView
@property (copy, nonatomic) NSArray<OKChip *> *chips;
- (CGFloat)heightForWidth:(CGFloat)width;
@end
