#import "OKUI.h"
// Personal Hotspot → one device: its name, data use, speed and data limits, VPN, and turning its internet off.
// The row that opens it carries `okMac`.
@interface OKDeviceController : OKListController
@end
// Is a text field in here being edited? Reloading the page would end that.
BOOL OKTyping(UIView *v);
// Every device Device Controls knows, the connected ones first: MAC addresses.
NSArray<NSString *> *OKDeviceMacs(void);
// Name, symbol and the line under the name: "172.20.10.3 · 1.2 MB/s down".
NSDictionary *OKDeviceSummary(NSString *mac);
// Asks hsdevices for fresh numbers (OK_NOTIFY_HSUSAGE) for as long as this timer isn't cancelled.
dispatch_source_t OKWatchHotspot(void);
