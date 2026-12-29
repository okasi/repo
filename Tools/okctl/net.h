#import <Foundation/Foundation.h>
// VPNs and proxies of containers (net.m). OKNetIngest and OKNetForget belong to the daemon, OKNetRun is
// "okctl net", its own process: it holds the network rules for as long as it lives.
void OKNetIngest(NSMutableDictionary *state, void (^log)(NSString *));
void OKNetIngested(void);                              // call once the state is saved
void OKNetForget(NSString *netID);
void OKCloseApp(NSString *bid);                        // end an app, its extensions too
void OKNetCheck(void);
BOOL OKNetWanted(NSDictionary *state);
int OKNetRun(void);
// From main.m: runs a program and returns its exit status and what it printed.
int OKRunText(NSArray<NSString *> *argv, NSString **output);
