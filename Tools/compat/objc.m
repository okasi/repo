#import <Foundation/Foundation.h>
#import <AVFoundation/AVCaptureSession.h>
#include <CoreGraphics/CoreGraphics.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <os/log.h>
__attribute__((noreturn)) void ok_missing(const char*n){ os_log_fault(OS_LOG_DEFAULT,"OKSHIM missing: %{public}s",n);
  @throw [NSException exceptionWithName:@"OKShimMissing" reason:@(n) userInfo:nil]; }

// --- trait change registration (iOS 17) on top of traitCollectionDidChange:
typedef void(^OKH)(id,id);
@interface OKReg:NSObject @property(copy)OKH h; @property(copy)NSArray*names; @end
@implementation OKReg -(id)copyWithZone:(NSZone*)z{return self;} @end
static char kRegs; static NSHashTable*gWatched;
@interface NSObject(OKTraits) -(id)traitCollection; -(long)userInterfaceStyle; -(NSString*)preferredContentSizeCategory; @end
id ok_register_traits(id o,NSArray*names,OKH h){ OKReg*r=[OKReg new]; r.h=h; r.names=names; NSMutableArray*a=objc_getAssociatedObject(o,&kRegs);
  if(!a){a=[NSMutableArray new];objc_setAssociatedObject(o,&kRegs,a,OBJC_ASSOCIATION_RETAIN);} [a addObject:r];
  if(!gWatched)gWatched=[NSHashTable weakObjectsHashTable]; [gWatched addObject:o]; return r; }
// A custom trait changed somewhere: tell everyone who asked.
void ok_traits_changed(void){ dispatch_async(dispatch_get_main_queue(),^{ for(id o in gWatched.allObjects) for(OKReg*r in [objc_getAssociatedObject(o,&kRegs) copy]) r.h(o,[o traitCollection]); }); }
// Whether one of these changed. Values of an app's own are compared by nothing here: ok_traits_changed tells about them.
static BOOL changed(NSArray*names,id a,id b){ static NSDictionary*k; static dispatch_once_t t; dispatch_once(&t,^{ k=@{@"UITraitUserInterfaceStyle":@"userInterfaceStyle",@"UITraitPreferredContentSizeCategory":@"preferredContentSizeCategory",
    @"UITraitHorizontalSizeClass":@"horizontalSizeClass",@"UITraitVerticalSizeClass":@"verticalSizeClass",@"UITraitUserInterfaceIdiom":@"userInterfaceIdiom",@"UITraitDisplayScale":@"displayScale",@"UITraitDisplayGamut":@"displayGamut",
    @"UITraitLayoutDirection":@"layoutDirection",@"UITraitLegibilityWeight":@"legibilityWeight",@"UITraitAccessibilityContrast":@"accessibilityContrast",@"UITraitUserInterfaceLevel":@"userInterfaceLevel",@"UITraitActiveAppearance":@"activeAppearance",@"UITraitForceTouchCapability":@"forceTouchCapability"}; });
  for(NSString*n in names){ NSString*p=k[n]; if(p&&![[a valueForKey:p] isEqual:[b valueForKey:p]])return YES; } return NO; }
static void fire(id s,id prev){ NSArray*a=[objc_getAssociatedObject(s,&kRegs) copy]; if(!a.count)return; id c=[s traitCollection];
  for(OKReg*r in a) if(!prev||changed(@[@"UITraitUserInterfaceStyle",@"UITraitPreferredContentSizeCategory"],prev,c)||changed(r.names,prev,c)) r.h(s,prev); }
static NSArray*namesOf(NSArray*t){ NSMutableArray*n=[NSMutableArray new]; for(id c in t) [n addObject:NSStringFromClass([c class])]; return n; }
id ok_register_action(id me,NSArray*names,id target,SEL a){ __weak id w=target; NSUInteger n=[NSStringFromSelector(a) componentsSeparatedByString:@":"].count-1;
  return ok_register_traits(me,names,^(id x,id p){ id g=w; if(!g)return; if(n==0)((void(*)(id,SEL))objc_msgSend)(g,a); else if(n==1)((void(*)(id,SEL,id))objc_msgSend)(g,a,x); else ((void(*)(id,SEL,id,id))objc_msgSend)(g,a,x,p); }); }
static void addTraits(Class c){
  SEL s=@selector(traitCollectionDidChange:); Method m=class_getInstanceMethod(c,s); void(*o)(id,SEL,id)=(void*)method_getImplementation(m);
  IMP n=imp_implementationWithBlock(^(id me,id p){o(me,s,p);fire(me,p);}); if(!class_addMethod(c,s,n,"v@:@"))method_setImplementation(class_getInstanceMethod(c,s),n);
  class_addMethod(c,sel_registerName("registerForTraitChanges:withHandler:"),imp_implementationWithBlock(^id(id me,id t,OKH h){return ok_register_traits(me,namesOf(t),h);}),"@@:@@?");
  class_addMethod(c,sel_registerName("registerForTraitChanges:withTarget:action:"),imp_implementationWithBlock(^id(id me,id t,id target,SEL a){return ok_register_action(me,namesOf(t),target,a);}),"@@:@@:");
  class_addMethod(c,sel_registerName("registerForTraitChanges:withAction:"),imp_implementationWithBlock(^id(id me,id t,SEL a){return ok_register_action(me,namesOf(t),me,a);}),"@@:@:");
  class_addMethod(c,sel_registerName("unregisterForTraitChanges:"),imp_implementationWithBlock(^(id me,id r){[(NSMutableArray*)objc_getAssociatedObject(me,&kRegs) removeObject:r];}),"v@:@"); }
@interface UITraitPreferredContentSizeCategory:NSObject @end
@implementation UITraitPreferredContentSizeCategory @end
@interface UITraitUserInterfaceStyle:NSObject @end
@implementation UITraitUserInterfaceStyle @end

// --- camera rotation: the app is portrait, so the preview angle is always 90
__attribute__((objc_runtime_name("AVCaptureDeviceRotationCoordinator"))) @interface OKRot:NSObject @property(weak)id device; @property(weak)id previewLayer; @end
@implementation OKRot
-(instancetype)initWithDevice:(id)d previewLayer:(id)l{ if((self=[super init])){_device=d;_previewLayer=l;} return self; }
-(CGFloat)videoRotationAngleForHorizonLevelPreview{return 90;} -(CGFloat)videoRotationAngleForHorizonLevelCapture{return 90;} @end
static void addCamera(void){ Class c=NSClassFromString(@"AVCaptureConnection"); if(!c)return;
  class_addMethod(c,sel_registerName("isVideoRotationAngleSupported:"),imp_implementationWithBlock(^BOOL(id me,CGFloat a){return [me isVideoOrientationSupported]&&fmod(a,90)==0;}),"B@:d");
  class_addMethod(c,sel_registerName("setVideoRotationAngle:"),imp_implementationWithBlock(^(id me,CGFloat a){ static const long m[4]={3,1,4,2}; [(AVCaptureConnection*)me setVideoOrientation:(AVCaptureVideoOrientation)m[((int)(a/90))&3]]; }),"v@:d");
  class_addMethod(c,sel_registerName("videoRotationAngle"),imp_implementationWithBlock(^CGFloat(id me){ switch([(AVCaptureConnection*)me videoOrientation]){case 3:return 0;case 4:return 180;case 2:return 270;default:return 90;} }),"d@:"); }
__attribute__((constructor)) static void init(void){ addTraits(NSClassFromString(@"UIView")); addTraits(NSClassFromString(@"UIViewController")); addTraits(NSClassFromString(@"UIWindowScene")); addCamera(); }
