#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// EXPERIMENTAL: remembers the selected favorites/recent list.
// Does NOT unpin the favorites/recent tab from the tab strip.
static Class tabs, saved, header, bar;
static char generation;
static NSString *const key = @"local.rememberstar.choice";

static Class findClass(NSString *name) {
    return NSClassFromString([@"DigitalItem." stringByAppendingString:name]) ?:
        NSClassFromString([NSString stringWithFormat:@"_TtC11DigitalItem%lu%@",(unsigned long)name.length,name]);
}

static UIView *findView(UIView *root, Class cls) {
    if (!root.window || root.hidden || root.alpha < .05) return nil;
    if ([root isKindOfClass:cls]) return root;
    for (UIView *child in root.subviews) {
        UIView *v = findView(child,cls);
        if (v) return v;
    }
    return nil;
}

// Bit mask. Ignore ambiguous states where both headings are visible.
static int headings(UIView *v, BOOL inside) {
    if (!v.window || v.hidden || v.alpha < .05) return 0;
    inside |= [v isKindOfClass:header];
    if (inside && [v isKindOfClass:UILabel.class]) {
        CGRect rect = [v convertRect:v.bounds toView:v.window];
        for (UIView *p=v.superview; p; p=p.superview) {
            if (p.clipsToBounds || p==v.window)
                rect=CGRectIntersection(rect,[p convertRect:p.bounds toView:v.window]);
        }
        if (CGRectIsEmpty(rect)) return 0;
        NSString *title=[((UILabel *)v).text stringByReplacingOccurrencesOfString:@" " withString:@""];
        if ([title isEqualToString:@"즐겨찾기"]) return 1;
        if ([title isEqualToString:@"최근사용"] || [title isEqualToString:@"최근사용한이모티콘"]) return 2;
    }
    int result=0;
    for (UIView *child in v.subviews) result |= headings(child,inside);
    return result;
}

static void (*originalTap)(id,SEL,UICollectionView *,NSIndexPath *);

static void scheduleCheck(UIView *keyboard, BOOL manual) {
    NSObject *token=[NSObject new];
    objc_setAssociatedObject(keyboard,&generation,token,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakKeyboard=keyboard;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,350*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        UIView *root=weakKeyboard;
        if (!root.window || objc_getAssociatedObject(root,&generation)!=token) return;
        UICollectionView *cv=(id)findView(root,tabs);
        NSIndexPath *path=[NSIndexPath indexPathForItem:0 inSection:0];
        if (![cv.delegate isKindOfClass:bar] || cv.dragging || cv.decelerating ||
            ![cv cellForItemAtIndexPath:path].isSelected || !findView(root,saved)) return;
        int value=headings(root,NO);
        if (value!=1 && value!=2) return;
        NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
        if (manual) {
            [prefs setInteger:value forKey:key];
            return;
        }
        NSInteger wanted=[prefs integerForKey:key];
        if ((wanted==1 || wanted==2) && wanted!=value)
            originalTap(cv.delegate,@selector(collectionView:didSelectItemAtIndexPath:),cv,path);
    });
}

%group Remember
%hook StarKeyboard
- (void)didMoveToWindow {
    %orig;
    UIView *root=(id)self;
    if (root.window) scheduleCheck(root,NO);
    else objc_setAssociatedObject(root,&generation,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
%end
%end

static Class keyboardClass;

static void tapped(id obj, SEL sel, UICollectionView *cv, NSIndexPath *path) {
    originalTap(obj,sel,cv,path);
    UIView *root=cv;
    while (root && ![root isKindOfClass:keyboardClass]) root=root.superview;
    if (!root) return;
    if (path.section==0 && path.item==0) scheduleCheck(root,YES);
    else objc_setAssociatedObject(root,&generation,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%ctor {
    @autoreleasepool {
        NSDictionary *info=NSBundle.mainBundle.infoDictionary;
        if (![info[@"CFBundleIdentifier"] isEqual:@"com.iwilab.KakaoTalk"] ||
            ![info[@"CFBundleShortVersionString"] isEqual:@"26.6.5"] ||
            ![info[@"CFBundleVersion"] isEqual:@"2026.8.3.1"]) return;
        tabs=findClass(@"KDIKeyboardTabBarCollectionView");
        bar=findClass(@"KDIKeyboardTabBarView");
        saved=findClass(@"KDIUserSavedView");
        header=findClass(@"KDIUserSavedResourcesHeaderView");
        keyboardClass=findClass(@"KDIKeyboardView");
        if (!bar || !keyboardClass || !tabs || !saved || !header) return;
        Method method=class_getInstanceMethod(bar,@selector(collectionView:didSelectItemAtIndexPath:));
        if (!method) return;
        originalTap=(__typeof__(originalTap))method_setImplementation(method,(IMP)tapped);
        %init(Remember, StarKeyboard=keyboardClass);
    }
}
