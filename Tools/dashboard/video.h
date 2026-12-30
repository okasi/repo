#import <Foundation/Foundation.h>
// The screen as H.264 from the iPhone's own encoder: a frame each time the display shows a new one.
// Runs on the calling thread until `go` says no or the connection is gone. NO: this iPhone can't, nothing was sent.
//
// What it sends, after `begin`: a 4-byte length, then that many bytes: 1 of kind, 4 of milliseconds, the rest.
//   kind 1  2 bytes width, 2 height, then what decoders need to know (an avcC box's content)
//   kind 2  a frame that stands alone     kind 3  one that builds on the last
// A length of 0 every second or so means "still the same".
BOOL VStream(int fd, BOOL (^begin)(void), BOOL (^go)(void));
