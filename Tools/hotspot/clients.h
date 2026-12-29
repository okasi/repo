#import <Foundation/Foundation.h>
// Shared by okctl and hsdevices.
NSString *OKMac(NSString *m);                          // "2:0:5e:10:0:1" -> "02:00:5e:10:00:01"
NSArray *OKHotspotClients(NSString **ownIP);           // { ip; mac; name; expire } of the devices on the hotspot; nil: couldn't be read
NSDictionary<NSString *, NSArray *> *OKHotspotIPv6(void);   // MAC -> its IPv6 addresses, link-local ones left out; nil as above
