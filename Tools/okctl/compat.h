#pragma once
#import <Foundation/Foundation.h>
void OKCompatWatch(void (^log)(NSString *));   // daemon: finish launches SpringBoard hands over
int OKCompatCLI(int verbose);                  // okctl compat [-v], -vv for undecoded names
int OKCompatPrepareCLI(void);                   // okctl compat prepare: work out the changes for apps that have none yet
#define OK_PREPARED_DIR @"/var/jb/var/db/okasikit-compat"
