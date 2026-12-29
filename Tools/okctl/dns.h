#import <Foundation/Foundation.h>
// Private DNS (dns.m). okctl runs itself as "okctl dns start|apply|check" for these.
int OKDNSCLI(NSString *sub);
BOOL OKDNSUsed(void);   // iOS may have a setting of ours
BOOL OKDNSSet(NSString *provider, NSString *custom, NSString **error);
