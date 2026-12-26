#pragma once
#import <Foundation/Foundation.h>
void OKCompatWatch(void (^log)(NSString *));   // daemon: finish launches SpringBoard hands over
int OKCompatCLI(int verbose);                  // okctl compat [-v], -vv for undecoded names
