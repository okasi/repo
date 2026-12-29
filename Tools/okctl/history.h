#import <Foundation/Foundation.h>
// Battery history (history.m). Start and Record run on okctl's queue.
void OKHistoryApply(BOOL on, dispatch_queue_t q, void (^log)(NSString *));
void OKHistoryRecord(NSDictionary *battery, NSDictionary *status);
int OKHistoryCLI(NSString *sub);
