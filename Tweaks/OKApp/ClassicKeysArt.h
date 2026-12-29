// iOS 6's keyboard, drawn the way iOS 6 did: every number here was read from
// its own drawing code. Plain Core Graphics, so it also runs on a Mac.
#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <stdbool.h>

typedef enum {
    OKKeyLight,      // letters
    OKKeyDark,       // shift, delete, 123, return
    OKKeySpace,
    OKKeyBlue,       // caps lock, and Return when it says Go or Search
} OKKeyKind;

typedef struct { int r, g, b; double a; } OKKeyRGB;
typedef struct { OKKeyRGB text, etch; double etchY; } OKKeyInk;

// `row` is 1 to 4, from the top. `key` is the visible key, without its shadow.
void OKKeyDraw(CGContextRef c, CGRect key, OKKeyKind kind, int row, bool pressed);
OKKeyInk OKKeyInkFor(OKKeyKind kind, int row, bool pressed, bool disabled);

// The light around the arrow while shift is on (it goes over the arrow).
void OKKeyDrawHalo(CGContextRef c, CGRect key);
// The shift arrow. `on`: filled, otherwise an outline.
void OKKeyDrawShift(CGContextRef c, CGRect key, OKKeyInk ink, bool on);

// The enlarged letter above a pressed key.
void OKKeyDrawPopup(CGContextRef c, CGPathRef shape);
void OKKeyboardDrawBackground(CGContextRef c, CGRect all);
