#import "OKUI.h"
// Containers → one container of an app: name, lock, temporary, identity, VPN or proxy.
// The row that opens it carries `okApp` (bundle id) and `okContainer` ("" for Default).
@interface OKContainerController : OKListController
@end
// Settings of Default and every container of this app that are worth a word on their row: "Locked · VPN".
NSString *OKContainerSummary(NSDictionary *c);
// Asks for Touch ID, Face ID or the passcode; `done` runs on the main queue.
void OKAuthenticate(NSString *reason, void (^done)(BOOL ok));
