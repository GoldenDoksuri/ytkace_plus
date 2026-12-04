// Long-press the search button to open a YouTube link: the copied one, or one
// pasted into a box when the clipboard has none. Videos, playlists and
// channels are sent as YouTube's own commands, so they don't depend on the
// app's URL handler; other links go to it directly.
#import "OpenLink.h"
#import "../../Runtime/Localization.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"
#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <objc/message.h>
#import <objc/runtime.h>

static const void *YTKACEOpenLinkGestureKey = &YTKACEOpenLinkGestureKey;
static const void *YTKACEHomeMenuGestureKey = &YTKACEHomeMenuGestureKey;

static id YTKACEOpenLinkMessage(NSString *className) {
    Class cls = NSClassFromString(className);
    return [cls respondsToSelector:@selector(message)]
        ? ((id (*)(id, SEL))objc_msgSend)(cls, @selector(message)) : nil;
}

static BOOL YTKACEOpenLinkSet(id object, id value, NSString *key) {
    if (object == nil || value == nil) return NO;
    @try {
        [object setValue:value forKey:key];
        return YES;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static BOOL YTKACEOpenLinkIsYouTubeHost(NSString *host) {
    host = host.lowercaseString;
    return [host isEqualToString:@"youtu.be"] || [host isEqualToString:@"youtube.com"] ||
        [host hasSuffix:@".youtube.com"];
}

// "90", "1m30s", "1h2m3s" -> seconds.
static NSInteger YTKACEOpenLinkSeconds(NSString *value) {
    if (value.length == 0) return 0;
    NSScanner *scanner = [NSScanner scannerWithString:value.lowercaseString];
    NSInteger total = 0;
    while (!scanner.isAtEnd) {
        NSInteger number = 0;
        if (![scanner scanInteger:&number]) break;
        NSString *unit = nil;
        [scanner scanCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@"hms"] intoString:&unit];
        if ([unit isEqualToString:@"h"]) total += number * 3600;
        else if ([unit isEqualToString:@"m"]) total += number * 60;
        else total += number;
    }
    return MAX(0, total);
}

static NSURL *YTKACEOpenLinkURLInText(NSString *text) {
    if (text.length == 0) return nil;
    NSDataDetector *detector = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:nil];
    for (NSTextCheckingResult *match in [detector matchesInString:text options:0
                                                            range:NSMakeRange(0, text.length)]) {
        if (YTKACEOpenLinkIsYouTubeHost(match.URL.host)) return match.URL;
    }
    // A bare link without a scheme, like youtu.be/abc.
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSURL *guess = [NSURL URLWithString:[@"https://" stringByAppendingString:trimmed]];
    return YTKACEOpenLinkIsYouTubeHost(guess.host) ? guess : nil;
}

static id YTKACEOpenLinkCommand(NSURL *URL) {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:NO];
    NSMutableDictionary<NSString *, NSString *> *query = [NSMutableDictionary dictionary];
    for (NSURLQueryItem *item in parts.queryItems) {
        if (item.value != nil) query[item.name] = item.value;
    }
    NSArray<NSString *> *path = [URL.path.pathComponents filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"SELF != '/'"]];
    NSString *videoID = query[@"v"];
    if ([URL.host.lowercaseString isEqualToString:@"youtu.be"] && path.count >= 1) videoID = path[0];
    if (path.count >= 2 && [@[@"shorts", @"live", @"embed", @"v"] containsObject:path[0].lowercaseString]) {
        videoID = path[1];
    }
    id command = YTKACEOpenLinkMessage(@"YTICommand");
    if (command == nil) return nil;
    if (videoID.length == 11) {
        id endpoint = YTKACEOpenLinkMessage(@"YTIWatchEndpoint");
        if (!YTKACEOpenLinkSet(endpoint, videoID, @"videoId")) return nil;
        NSInteger start = YTKACEOpenLinkSeconds(query[@"t"] ?: query[@"start"]);
        if (start > 0) YTKACEOpenLinkSet(endpoint, @(start), @"startTimeSeconds");
        if (query[@"list"].length != 0) YTKACEOpenLinkSet(endpoint, query[@"list"], @"playlistId");
        return YTKACEOpenLinkSet(command, endpoint, @"watchEndpoint") ? command : nil;
    }
    NSString *browseID = nil;
    if (path.count >= 1 && [path[0].lowercaseString isEqualToString:@"playlist"] && query[@"list"].length != 0) {
        browseID = [@"VL" stringByAppendingString:query[@"list"]];
    } else if (path.count >= 2 && [path[0].lowercaseString isEqualToString:@"channel"] && [path[1] hasPrefix:@"UC"]) {
        browseID = path[1];
    }
    if (browseID == nil) return nil;
    id endpoint = YTKACEOpenLinkMessage(@"YTIBrowseEndpoint");
    if (!YTKACEOpenLinkSet(endpoint, browseID, @"browseId")) return nil;
    return YTKACEOpenLinkSet(command, endpoint, @"browseEndpoint") ? command : nil;
}

static UIViewController *YTKACEOpenLinkController(UIView *view) {
    for (UIResponder *responder = view; responder != nil; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
    }
    return view.window.rootViewController;
}

static BOOL YTKACESendOpenLinkCommand(id command, UIView *view) {
    Class eventClass = NSClassFromString(@"YTCommandResponderEvent");
    SEL eventSelector = @selector(eventWithCommand:fromView:displayTitle:firstResponder:);
    if (command != nil && [eventClass respondsToSelector:eventSelector]) {
        @try {
            id event = ((id (*)(id, SEL, id, id, id, id))objc_msgSend)(
                eventClass, eventSelector, command, view, nil, YTKACEOpenLinkController(view));
            if ([event respondsToSelector:@selector(send)]) {
                ((void (*)(id, SEL))objc_msgSend)(event, @selector(send));
                return YES;
            }
        } @catch (__unused NSException *exception) {
        }
    }
    return NO;
}

BOOL YTKACEOpenRegularVideo(NSString *videoID, UIView *view) {
    if (videoID.length != 11 || view.window == nil) return NO;
    id endpoint = YTKACEOpenLinkMessage(@"YTIWatchEndpoint");
    id command = YTKACEOpenLinkMessage(@"YTICommand");
    return YTKACEOpenLinkSet(endpoint, videoID, @"videoId") &&
        YTKACEOpenLinkSet(command, endpoint, @"watchEndpoint") &&
        YTKACESendOpenLinkCommand(command, view);
}

static void YTKACEOpenLinkURL(NSURL *URL, UIView *view) {
    if (YTKACESendOpenLinkCommand(YTKACEOpenLinkCommand(URL), view)) {
        YTKACEDebugLog(@"openlink", @"sent command for %@", URL.absoluteString);
        return;
    }
    // Channel handles and anything else: hand the link to the app directly.
    id<UIApplicationDelegate> delegate = UIApplication.sharedApplication.delegate;
    if ([delegate respondsToSelector:@selector(application:openURL:options:)]) {
        [delegate application:UIApplication.sharedApplication openURL:URL options:@{}];
        YTKACEDebugLog(@"openlink", @"handed %@ to the app", URL.absoluteString);
    }
}

static void YTKACEOpenLinkAskForLink(UIView *view) {
    UIViewController *controller = YTKACEOpenLinkController(view);
    while (controller.presentedViewController != nil) controller = controller.presentedViewController;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:YTKACELocalized(@"Open Link")
        message:YTKACELocalized(@"Paste a YouTube link.") preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"youtube.com/watch?v=…";
        field.keyboardType = UIKeyboardTypeURL;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    __weak UIAlertController *weakAlert = alert;
    __weak UIView *weakView = view;
    [alert addAction:[UIAlertAction actionWithTitle:YTKACELocalized(@"Cancel")
                                              style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:YTKACELocalized(@"Open")
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        NSURL *URL = YTKACEOpenLinkURLInText(weakAlert.textFields.firstObject.text);
        if (URL != nil) YTKACEOpenLinkURL(URL, weakView);
    }]];
    [controller presentViewController:alert animated:YES completion:nil];
}

static NSURL *YTKACEOpenLinkClipboardURL(void) {
    UIPasteboard *board = UIPasteboard.generalPasteboard;
    NSURL *URL = board.hasURLs ? board.URL : nil;
    if (YTKACEOpenLinkIsYouTubeHost(URL.host)) return URL;
    return board.hasStrings ? YTKACEOpenLinkURLInText(board.string) : nil;
}

@interface YTKACEHomeLinkHold : UIGestureRecognizer
@property(nonatomic, copy) void (^onHold)(UIView *, UIImpactFeedbackGenerator *);
@end

@implementation YTKACEHomeLinkHold {
    NSTimer *_holdTimer;
    CGPoint _touchStart;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    if (_holdTimer != nil || [self numberOfTouches] > 1 ||
        !YTKACEFeatureEnabled(@"YTKACE.Preference.Tabs.HoldHomeOpenLink")) {
        self.state = self.state == UIGestureRecognizerStateBegan
            ? UIGestureRecognizerStateCancelled : UIGestureRecognizerStateFailed;
        return;
    }
    _touchStart = [touches.anyObject locationInView:self.view];
    UIImpactFeedbackGenerator *feedback =
        [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [feedback prepare];
    __weak YTKACEHomeLinkHold *weakSelf = self;
    _holdTimer = [NSTimer timerWithTimeInterval:0.35 repeats:NO block:^(__unused NSTimer *timer) {
        YTKACEHomeLinkHold *hold = weakSelf;
        if (hold == nil || hold.state != UIGestureRecognizerStatePossible ||
            hold.view.window == nil) return;
        hold.state = UIGestureRecognizerStateBegan;
        hold.onHold(hold.view, feedback);
    }];
    // Keep the deadline active while UIKit is tracking the touch.
    [NSRunLoop.mainRunLoop addTimer:_holdTimer forMode:NSRunLoopCommonModes];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    if (self.state != UIGestureRecognizerStatePossible) return;
    CGPoint point = [touches.anyObject locationInView:self.view];
    CGFloat dx = point.x - _touchStart.x;
    CGFloat dy = point.y - _touchStart.y;
    if (dx * dx + dy * dy > 100.0) self.state = UIGestureRecognizerStateFailed;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    self.state = self.state == UIGestureRecognizerStateBegan
        ? UIGestureRecognizerStateEnded : UIGestureRecognizerStateFailed;
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    self.state = self.state == UIGestureRecognizerStateBegan
        ? UIGestureRecognizerStateCancelled : UIGestureRecognizerStateFailed;
}

- (void)reset {
    [_holdTimer invalidate];
    _holdTimer = nil;
    [super reset];
}

@end

@interface YTKACEHomeLinkPopover : UIViewController
@property(nonatomic, weak) UIView *homeTab;
@end

@implementation YTKACEHomeLinkPopover {
    UIViewTintAdjustmentMode _previousTintMode;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    UIView *tab = self.homeTab;
    _previousTintMode = tab.tintAdjustmentMode;
    tab.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    self.homeTab.tintAdjustmentMode = _previousTintMode;
}

@end

@interface YTKACEOpenLinkTarget : NSObject <UIGestureRecognizerDelegate, UIPopoverPresentationControllerDelegate>
- (void)showHomeLinkMenuFromTab:(UIView *)tab feedback:(UIImpactFeedbackGenerator *)feedback;
@end

@implementation YTKACEOpenLinkTarget

+ (instancetype)shared {
    static YTKACEOpenLinkTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [YTKACEOpenLinkTarget new]; });
    return target;
}

// Off: the hold never starts, so the button works as it normally does.
- (BOOL)gestureRecognizerShouldBegin:(__unused UIGestureRecognizer *)gesture {
    return YTKACEFeatureEnabled(@"YTKACE.Preference.Navigation.HoldSearchOpenLink");
}

- (void)held:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    UIView *view = gesture.view;
    NSURL *URL = YTKACEOpenLinkClipboardURL();
    YTKACEDebugLog(@"openlink", @"held search, clipboard link=%@", URL.absoluteString ?: @"none");
    if (URL != nil) {
        [[UIImpactFeedbackGenerator.alloc initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
        YTKACEOpenLinkURL(URL, view);
    } else {
        YTKACEOpenLinkAskForLink(view);
    }
}

- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:
    (__unused UIPresentationController *)controller
    traitCollection:(__unused UITraitCollection *)traits {
    return UIModalPresentationNone;
}

- (void)showHomeLinkMenuFromTab:(UIView *)tab feedback:(UIImpactFeedbackGenerator *)feedback {
    UIWindow *window = tab.window;
    if (window == nil) return;
    NSURL *URL = YTKACEOpenLinkClipboardURL();
    if (URL == nil) return;

    UIViewController *presenter = YTKACEOpenLinkController(tab);
    if (presenter == nil || presenter.presentedViewController != nil) return;
    YTKACEHomeLinkPopover *menu = [YTKACEHomeLinkPopover new];
    menu.homeTab = tab;
    menu.modalPresentationStyle = UIModalPresentationPopover;
    menu.preferredContentSize = CGSizeMake(212, 48);
    menu.view.backgroundColor = UIColor.secondarySystemBackgroundColor;

    UIButtonConfiguration *configuration = [UIButtonConfiguration plainButtonConfiguration];
    configuration.title = YTKACELocalized(@"Open Copied Link");
    configuration.image = [UIImage systemImageNamed:@"link"];
    configuration.imagePadding = 10;
    configuration.baseForegroundColor = UIColor.labelColor;

    __weak UIViewController *weakMenu = menu;
    __weak UIView *weakTab = tab;
    UIAction *open = [UIAction actionWithTitle:configuration.title image:configuration.image
                                   identifier:nil handler:^(__unused UIAction *action) {
        [weakMenu dismissViewControllerAnimated:YES completion:^{
            UIView *source = weakTab;
            if (source.window != nil) YTKACEOpenLinkURL(URL, source);
        }];
    }];
    UIButton *button = [UIButton buttonWithConfiguration:configuration primaryAction:open];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    button.frame = menu.view.bounds;
    button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [menu.view addSubview:button];

    UIPopoverPresentationController *popover = menu.popoverPresentationController;
    popover.delegate = self;
    popover.sourceView = window;
    CGRect anchor = CGRectMake(CGRectGetMidX(tab.bounds), CGRectGetMinY(tab.bounds), 1, 1);
    popover.sourceRect = [tab convertRect:anchor toView:window];
    popover.permittedArrowDirections = UIPopoverArrowDirectionDown;
    [feedback impactOccurred];
    [presenter presentViewController:menu animated:NO completion:nil];
}

@end

void YTKACEUpdateHomeOpenLinkMenu(UIView *tabItem, BOOL isHome) {
    YTKACEHomeLinkHold *hold = objc_getAssociatedObject(tabItem, YTKACEHomeMenuGestureKey);
    if (isHome && hold == nil) {
        hold = [[YTKACEHomeLinkHold alloc] initWithTarget:nil action:nil];
        hold.cancelsTouchesInView = YES;
        hold.onHold = ^(UIView *tab, UIImpactFeedbackGenerator *feedback) {
            [YTKACEOpenLinkTarget.shared showHomeLinkMenuFromTab:tab feedback:feedback];
        };
        [tabItem addGestureRecognizer:hold];
        objc_setAssociatedObject(tabItem, YTKACEHomeMenuGestureKey, hold, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (!isHome && hold != nil) {
        [tabItem removeGestureRecognizer:hold];
        objc_setAssociatedObject(tabItem, YTKACEHomeMenuGestureKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

void YTKACEAttachOpenLink(UIView *searchButton) {
    if (![searchButton isKindOfClass:UIView.class]) return;
    if (objc_getAssociatedObject(searchButton, YTKACEOpenLinkGestureKey) != nil) return;
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc]
        initWithTarget:YTKACEOpenLinkTarget.shared action:@selector(held:)];
    hold.minimumPressDuration = 0.45;
    hold.delegate = YTKACEOpenLinkTarget.shared;
    [searchButton addGestureRecognizer:hold];
    objc_setAssociatedObject(searchButton, YTKACEOpenLinkGestureKey, hold, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
