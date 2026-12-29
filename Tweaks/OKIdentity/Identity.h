#import <Foundation/Foundation.h>
#import <os/log.h>
extern os_log_t iLog;
// Keychain.m. `store`: the container whose keychain this process uses, nil for the app's normal one.
void OKKeychainInit(NSString *store);
// Lock.m. The app shows a cover until SpringBoard has asked for Touch ID, Face ID or the passcode.
void OKLockInit(NSString *bid);
