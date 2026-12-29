// iOS 6's popup artwork, drawn with Core Graphics only, so it can be compared
// with the originals on a Mac too. Every function draws in half points: the
// pixels of a 320 pt wide 2x screen.
#import <CoreGraphics/CoreGraphics.h>

// The last two aren't from iOS 6: the speaker with one or two of its three waves lit.
typedef enum { OKGlyphSpeaker, OKGlyphMute, OKGlyphRing, OKGlyphSilent, OKGlyphSpeaker1, OKGlyphSpeaker2, OKGlyphCount } OKGlyph;

// `unit` is one half point in the context's own space, for shadows, which ignore
// the current transform. Negative where that space has y going up.
CGSize OKGlyphSize(OKGlyph g);
void OKDrawGlyph(CGContextRef c, OKGlyph g, CGFloat unit);
void OKDrawBlock(CGContextRef c, CGRect r, BOOL on, CGFloat unit);

void OKDrawAlertBackground(CGContextRef c, CGFloat width, CGFloat height, CGFloat unit);
void OKDrawAlertButton(CGContextRef c, CGFloat width, CGFloat height, BOOL pressed);
void OKDrawSpotlight(CGContextRef c, CGRect r);

// Image 1 to 17 of 528 x 258: empty, 16ths, full. 2 to 4 are red.
#define OK_BATTERY_W 528
#define OK_BATTERY_H 258
void OKDrawBattery(CGContextRef c, int image, CGFloat unit);
