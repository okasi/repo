#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
// Remote Control: touches, typing, buttons, apps, and what accessibility says is on the screen.
// Positions are 0 to 1 of the screen, held upright: where touches are, however the app is turned.

typedef enum { CDown, CMove, CUp } CPhase;

// One finger, so two people can't get in each other's way: NO while it's someone else's.
BOOL CTouch(const void *owner, CPhase phase, CGPoint p);
void CLift(const void *owner);              // if the owner left with the finger down; NULL: whoever it is
BOOL CTap(CGPoint p, double seconds);
BOOL CSwipe(CGPoint a, CGPoint b, double seconds);

void CType(NSString *text);
BOOL CKey(NSString *name);                  // return delete tab escape left right up down
BOOL CButton(NSString *name);               // home lock switcher

NSArray<NSDictionary *> *CApps(void);       // {id, name}
BOOL COpen(NSString *bundle);

// What's on the screen, in reading order. Turns on what makes apps answer, which costs all of them something:
// CElementsDone puts it back.
NSDictionary *CElements(void);
void CElementsDone(void);
// Where to tap an element from one of the last lists. nil: `where` is set.
NSString *CFind(int number, CGPoint *where, NSString **name);
