#import <UIKit/UIKit.h>
#import "../Shared/OKHistory.h"

typedef NS_ENUM(NSInteger, OKHistoryRange) { OKHistoryDay, OKHistoryWeek, OKHistoryMonth, OKHistoryAll };

// The time a range covers, ending now. "All" starts at the first record.
void OKHistorySpan(OKHistoryRange range, NSData *samples, uint32_t *from, uint32_t *to);

// Range control and one chart each for level, temperature, power and (for All) capacity.
// Touch a chart to read all of them at that time. Plain UIKit, so it also runs in the Simulator.
@interface OKHistoryView : UIView
@property (strong, nonatomic) NSData *samples;   // OKHistoryLoad's
@property (nonatomic) int designCapacity;        // mAh
@property (nonatomic) OKHistoryRange range;
@property (copy) void (^onRange)(OKHistoryRange range);
- (CGFloat)heightForWidth:(CGFloat)width;
@end
