#import "../../YTKACE.h"
#import "../../Runtime/Localization.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadCoordinator.h"
#import "../Downloads/DownloadLog.h"
#import "../Downloads/SABRDownloader.h"
#import "../Downloads/StreamResolver.h"
#import "../Interface/OpenLink.h"

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

static NSHashTable<UIView *> *YTKACEReelViews;
static NSMutableDictionary<NSString *, NSValue *> *YTKACEShortsOriginals;
static NSMutableSet<NSString *> *YTKACEShortsInstalledHooks;
static const void *YTKACEShortsTrackAssociation = &YTKACEShortsTrackAssociation;
static const void *YTKACEShortsFillAssociation = &YTKACEShortsFillAssociation;
static const void *YTKACEShortsSkipAssociation = &YTKACEShortsSkipAssociation;
static const void *YTKACEShortsLastTimeAssociation = &YTKACEShortsLastTimeAssociation;
static const void *YTKACEShortsDownloadAssociation = &YTKACEShortsDownloadAssociation;
static const void *YTKACEShortsRegularButtonAssociation = &YTKACEShortsRegularButtonAssociation;
static NSString *const YTKACEShortsRegularKey = @"YTKACE.Preference.Shorts.ToRegular";
static NSString *const YTKACEShortsLiveRegularKey = @"YTKACE.Preference.Shorts.LiveToRegular";
static const void *YTKACEShortsRegularPlaybackAssociation = &YTKACEShortsRegularPlaybackAssociation;
static NSHashTable<UIView *> *YTKACEShortsRegularHosts;
static const void *YTKACEShortsHiddenAssociation = &YTKACEShortsHiddenAssociation;
static const void *YTKACEShortsDownloadConstraintsAssociation =
    &YTKACEShortsDownloadConstraintsAssociation;
static const void *YTKACEShortsDownloadAnchoredAssociation =
    &YTKACEShortsDownloadAnchoredAssociation;
static const void *YTKACEShortsRailTransformAssociation =
    &YTKACEShortsRailTransformAssociation;
static const void *YTKACEShortsRailLayoutAssociation = &YTKACEShortsRailLayoutAssociation;
static const void *YTKACEShortsActionHiddenAssociation = &YTKACEShortsActionHiddenAssociation;
static const void *YTKACEShortsOriginalYogaPositionAssociation = &YTKACEShortsOriginalYogaPositionAssociation;
static const void *YTKACEShortsInitialRefreshAssociation =
    &YTKACEShortsInitialRefreshAssociation;
static NSInteger const YTKACEShortsDownloadTag = 0x59544B44;
static double YTKACELastShortsTime;
static double YTKACELastShortsDuration;
static id YTKACELatestShortsPlayerResponse;

static void YTKACEReelLayout(UIView *receiver, SEL selector);
static void YTKACEReelOverlayLayout(UIView *receiver, SEL selector);
static void YTKACEShortsControllerLayout(UIViewController *receiver,
                                         SEL selector);
static void YTKACEPausedLayout(UIView *receiver, SEL selector);
static void YTKACEInteractiveStickerLayout(UIView *receiver, SEL selector);
static NSArray<NSArray<NSString *> *> *YTKACEShortsRules(void);
static void YTKACERefreshShortsRail(UIView *root);
static void YTKACEObserveShortsRailAction(UIView *root, UIView *action, BOOL mayStart);
extern "C" NSString *YTKACEElementIconName(UIView *view);
extern "C" NSString *YTKACEElementIconNameForNode(id node);
static NSString *const YTKACEShortsSaveHiddenKey = @"YTKACE.Preference.Shorts.SaveHidden";

static void YTKACESetShortsHidden(UIView *view, BOOL hidden) {
    NSNumber *owned = objc_getAssociatedObject(
        view, YTKACEShortsHiddenAssociation);
    if (hidden) {
        if (owned == nil) {
            objc_setAssociatedObject(view, YTKACEShortsHiddenAssociation, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        view.hidden = YES;
        view.userInteractionEnabled = NO;
    } else if (owned != nil) {
        view.hidden = NO;
        view.userInteractionEnabled = YES;
        objc_setAssociatedObject(view, YTKACEShortsHiddenAssociation, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static BOOL YTKACEAnyShortsActionHidden(void) {
    for (NSArray<NSString *> *rule in YTKACEShortsRules()) {
        if (YTKACEFeatureEnabled(rule.firstObject)) return YES;
    }
    return NO;
}

static NSArray<NSArray<NSString *> *> *YTKACEShortsRules(void) {
    static NSArray<NSArray<NSString *> *> *rules;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        rules = @[
            @[@"YTKACE.Preference.Shorts.RemixHidden", @"id.reel_remix_button"],
            @[@"YTKACE.Preference.Shorts.SoundHidden", @"id.reel_pivot_button"],
            @[@"YTKACE.Preference.Shorts.ShareHidden", @"id.reel_share_button"],
            @[@"YTKACE.Preference.Shorts.CommentsHidden", @"id.reel_comment_button"],
            @[@"YTKACE.Preference.Shorts.LikeHidden", @"id.reel_like_button"],
            @[YTKACEShortsSaveHiddenKey, @"id.reel_save_button", @"id.reel_bookmark_button"]
        ];
    });
    return rules;
}

typedef struct {
    CGFloat minX;
    CGFloat width;
    CGFloat height;
    BOOL valid;
} YTKACERailMetrics;

static BOOL YTKACEIsIdentifiedRailButton(NSString *identifier) {
    return [identifier hasPrefix:@"id.reel_"] &&
        [identifier hasSuffix:@"_button"];
}

static id YTKACEShortsYogaValue(id object, SEL selector) {
    return [object respondsToSelector:selector]
        ? ((id (*)(id, SEL))objc_msgSend)(object, selector) : nil;
}

static BOOL YTKACEShortsBookmarkNode(id node, NSUInteger depth) {
    NSString *icon = YTKACEElementIconNameForNode(node).lastPathComponent.lowercaseString;
    if ([icon hasPrefix:@"bookmark"]) return YES;
    if (depth == 0) return NO;
    NSArray *children = YTKACEShortsYogaValue(node, @selector(subnodes));
    if (children.count == 0) children = YTKACEShortsYogaValue(node, NSSelectorFromString(@"yogaChildren"));
    for (id child in children) {
        if (YTKACEShortsBookmarkNode(child, depth - 1)) return YES;
    }
    return NO;
}

static NSString *YTKACEShortsHiddenKeyForIdentifier(NSString *identifier) {
    if (!YTKACEIsIdentifiedRailButton(identifier)) return nil;
    for (NSArray<NSString *> *rule in YTKACEShortsRules()) {
        if (!YTKACEFeatureEnabled(rule.firstObject)) continue;
        for (NSUInteger i = 1; i < rule.count; i++) {
            if ([identifier isEqualToString:rule[i]]) return rule.firstObject;
        }
    }
    return nil;
}

static BOOL YTKACEShortsSetYogaActionPosition(id node, BOOL outOfFlow) {
    if (node == nil) return NO;
    NSNumber *previous = objc_getAssociatedObject(node, YTKACEShortsOriginalYogaPositionAssociation);
    if (!outOfFlow && previous == nil) return NO;
    id style = YTKACEShortsYogaValue(node, @selector(style));
    SEL getter = NSSelectorFromString(@"positionType");
    SEL setter = NSSelectorFromString(@"setPositionType:");
    if (![style respondsToSelector:getter] || ![style respondsToSelector:setter]) return NO;

    // YGPositionTypeAbsolute takes the node out of flow without removing it
    // from the rail's children or changing YouTube's insertion indexes.
    const int absolutePosition = 2;
    int current = ((int (*)(id, SEL))objc_msgSend)(style, getter);
    if (outOfFlow && previous == nil) {
        objc_setAssociatedObject(node, YTKACEShortsOriginalYogaPositionAssociation, @(current),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (!outOfFlow) {
        objc_setAssociatedObject(node, YTKACEShortsOriginalYogaPositionAssociation, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    int position = outOfFlow ? absolutePosition : previous.intValue;
    if (current == position) return NO;
    ((void (*)(id, SEL, int))objc_msgSend)(style, setter, position);
    return YES;
}

extern "C" void YTKACEShortsPrepareYogaActions(id rail, NSArray *children, id incoming) {
    if (!YTKACEAnyShortsActionHidden()) return;
    BOOL saveOn = YTKACEFeatureEnabled(YTKACEShortsSaveHiddenKey);
    if (incoming != nil) {
        NSString *identifier = [YTKACEShortsYogaValue(incoming, @selector(accessibilityIdentifier)) lowercaseString];
        if (YTKACEIsIdentifiedRailButton(identifier)) {
            YTKACEShortsSetYogaActionPosition(incoming, YTKACEShortsHiddenKeyForIdentifier(identifier) != nil);
        }
        if (!saveOn) return;
        NSArray *existing = YTKACEShortsYogaValue(rail, NSSelectorFromString(@"yogaChildren")) ?: @[];
        children = [existing arrayByAddingObject:incoming];
    }
    BOOL hasRailButton = NO;
    for (id child in children) {
        NSString *identifier = [YTKACEShortsYogaValue(child, @selector(accessibilityIdentifier)) lowercaseString];
        if (!YTKACEIsIdentifiedRailButton(identifier)) continue;
        hasRailButton = YES;
        YTKACEShortsSetYogaActionPosition(child, YTKACEShortsHiddenKeyForIdentifier(identifier) != nil);
    }
    if (!saveOn || !hasRailButton) return;
    for (id child in children) {
        if ([YTKACEShortsYogaValue(child, @selector(accessibilityIdentifier)) length] != 0 ||
            !YTKACEShortsBookmarkNode(child, 3)) continue;
        YTKACEShortsSetYogaActionPosition(child, YES);
    }
}

static void YTKACECollectRailMetrics(UIView *view,
                                     UIView *root,
                                     YTKACERailMetrics *metrics) {
    NSString *identifier = view.accessibilityIdentifier.lowercaseString ?: @"";
    if (YTKACEIsIdentifiedRailButton(identifier)) {
        CGRect frame = [view convertRect:view.bounds toView:root];
        if (CGRectGetWidth(frame) > 32.0 && CGRectGetHeight(frame) > 32.0) {
            metrics->minX = CGRectGetMinX(frame);
            metrics->width = CGRectGetWidth(frame);
            metrics->height = CGRectGetHeight(frame);
            metrics->valid = YES;
        }
    }
    for (UIView *child in view.subviews) {
        YTKACECollectRailMetrics(child, root, metrics);
    }
}

static BOOL YTKACEShortsHasBookmarkIcon(UIView *view, NSUInteger depth) {
    NSString *icon = YTKACEElementIconName(view).lastPathComponent.lowercaseString;
    if ([icon hasPrefix:@"bookmark"]) return YES;
    if (depth == 0) return NO;
    for (UIView *child in view.subviews) {
        if (YTKACEShortsHasBookmarkIcon(child, depth - 1)) return YES;
    }
    return NO;
}

static BOOL YTKACEShortsIsSaveButton(UIView *view,
                                     UIView *root,
                                     const YTKACERailMetrics *metrics) {
    if (view.accessibilityIdentifier.length != 0) return NO;
    if (view.tag == YTKACEShortsDownloadTag) return NO;
    id node = YTKACEShortsYogaValue(view, NSSelectorFromString(@"keepalive_node"));
    if (node != nil && objc_getAssociatedObject(node, YTKACEShortsOriginalYogaPositionAssociation) != nil &&
        YTKACEShortsBookmarkNode(node, 3)) return YES;
    if (view.accessibilityLabel.length == 0) return NO;
    // An icon and a known sibling identify Save even before its frame is assigned.
    for (UIView *sibling in view.superview.subviews) {
        if (YTKACEIsIdentifiedRailButton(sibling.accessibilityIdentifier.lowercaseString) &&
            YTKACEShortsHasBookmarkIcon(view, 3)) return YES;
    }
    if (metrics == NULL || !metrics->valid) return NO;
    CGRect frame = [view convertRect:view.bounds toView:root];
    return fabs(CGRectGetMinX(frame) - metrics->minX) < 6.0 &&
        fabs(CGRectGetWidth(frame) - metrics->width) < 8.0 &&
        fabs(CGRectGetHeight(frame) - metrics->height) < 14.0;
}

static NSString *YTKACEShortsHiddenActionKey(UIView *view,
                                     UIView *root,
                                     const YTKACERailMetrics *metrics) {
    if (view.tag == YTKACEShortsDownloadTag ||
        [view.accessibilityIdentifier hasPrefix:@"YTKACE"]) {
        return nil;
    }
    NSString *identifier = view.accessibilityIdentifier.lowercaseString ?: @"";
    if (YTKACEFeatureEnabled(YTKACEShortsSaveHiddenKey) &&
        YTKACEShortsIsSaveButton(view, root, metrics)) {
        return YTKACEShortsSaveHiddenKey;
    }
    BOOL actionable = [view isKindOfClass:UIControl.class] ||
        view.accessibilityIdentifier.length != 0 ||
        view.accessibilityLabel.length != 0;
    if (!actionable) return nil;
    for (NSArray<NSString *> *rule in YTKACEShortsRules()) {
        if (!YTKACEFeatureEnabled(rule.firstObject)) continue;
        for (NSUInteger index = 1; index < rule.count; index++) {
            NSString *needle = rule[index];
            if (identifier.length != 0 && [identifier containsString:needle]) {
                return rule.firstObject;
            }
        }
    }
    return nil;
}

static void YTKACESetShortsActionHidden(UIView *view, NSString *key) {
    if (key == nil && objc_getAssociatedObject(view, YTKACEShortsActionHiddenAssociation) == nil) return;
    objc_setAssociatedObject(view, YTKACEShortsActionHiddenAssociation, key,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTKACESetShortsHidden(view, key != nil);
    id node = YTKACEShortsYogaValue(view, NSSelectorFromString(@"keepalive_node"));
    id rail = YTKACEShortsYogaValue(node, NSSelectorFromString(@"yogaParent"));
    NSArray *siblings = YTKACEShortsYogaValue(rail, NSSelectorFromString(@"yogaChildren"));
    BOOL identified = view.accessibilityIdentifier.length != 0 || YTKACEShortsBookmarkNode(node, 3);
    if (rail != nil && [siblings indexOfObjectIdenticalTo:node] != NSNotFound &&
        YTKACEShortsSetYogaActionPosition(node, key != nil && identified)) {
        SEL invalidate = @selector(setNeedsLayout);
        if ([rail respondsToSelector:invalidate]) ((void (*)(id, SEL))objc_msgSend)(rail, invalidate);
    }
}

extern "C" BOOL YTKACEShortsKeepActionHidden(UIView *view) {
    NSString *key = objc_getAssociatedObject(view, YTKACEShortsActionHiddenAssociation);
    return key != nil && YTKACEFeatureEnabled(key);
}

static void YTKACEApplyShortsVisibilityWalk(UIView *view,
                                            UIView *root,
                                            const YTKACERailMetrics *metrics) {
    YTKACESetShortsActionHidden(view, YTKACEShortsHiddenActionKey(view, root, metrics));
    for (UIView *subview in view.subviews) {
        YTKACEApplyShortsVisibilityWalk(subview, root, metrics);
    }
}

static void YTKACEApplyShortsActionVisibility(UIView *view) {
    YTKACERailMetrics metrics = {0.0, 0.0, 0.0, NO};
    YTKACECollectRailMetrics(view, view, &metrics);
    YTKACEApplyShortsVisibilityWalk(view, view, &metrics);
}

static UIView *YTKACEShortsRailRoot(UIView *view) {
    for (UIView *candidate = view; candidate != nil; candidate = candidate.superview) {
        NSString *name = NSStringFromClass(candidate.class);
        if ([candidate.accessibilityIdentifier isEqualToString:@"id.reel_overlay"] ||
            [name isEqualToString:@"YTReelContainerView"] ||
            [name containsString:@"ReelWatchPlaybackOverlayView"]) return candidate;
    }
    return nil;
}

static BOOL YTKACEIsShortsActionIdentifier(NSString *identifier) {
    return [identifier isEqualToString:@"id.reel_like_button"] ||
        [identifier isEqualToString:@"id.reel_comment_button"] ||
        [identifier isEqualToString:@"id.reel_share_button"] ||
        [identifier isEqualToString:@"id.reel_remix_button"] ||
        [identifier isEqualToString:@"id.reel_pivot_button"] ||
        [identifier isEqualToString:@"id.reel_save_button"] ||
        [identifier isEqualToString:@"id.reel_bookmark_button"] ||
        [identifier isEqualToString:@"id.ytkace_dislike_button"];
}

extern "C" void YTKACEShortsConsiderActionView(UIView *view) {
    if (!NSThread.isMainThread || !YTKACEAnyShortsActionHidden()) return;
    NSString *identifier = view.accessibilityIdentifier.lowercaseString ?: @"";
    BOOL identified = YTKACEIsShortsActionIdentifier(identifier);
    BOOL possibleSave = identifier.length == 0 && view.accessibilityLabel.length != 0 &&
        YTKACEFeatureEnabled(YTKACEShortsSaveHiddenKey);
    if (!identified && !possibleSave) return;
    UIView *root = YTKACEShortsRailRoot(view);
    if (root != nil) {
        UIView *parent = view.superview;
        if (parent != nil) {
            objc_setAssociatedObject(parent, YTKACEShortsRailLayoutAssociation, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        YTKACERefreshShortsRail(root);
        if (identified) {
            YTKACEObserveShortsRailAction(root, view,
                ![identifier isEqualToString:@"id.ytkace_dislike_button"]);
        } else if (YTKACEShortsKeepActionHidden(view)) {
            YTKACEObserveShortsRailAction(root, view, YES);
        }
    } else if (identified) {
        YTKACESetShortsActionHidden(view, YTKACEShortsHiddenActionKey(view, view, NULL));
    }
}

extern "C" void YTKACEShortsActionContainerDidLayout(UIView *view) {
    if (objc_getAssociatedObject(view, YTKACEShortsRailLayoutAssociation) == nil) return;
    UIView *root = YTKACEShortsRailRoot(view);
    if (root != nil) YTKACERefreshShortsRail(root);
}

static BOOL YTKACEIsShortsActionView(UIView *view, UIView *root,
                                     const YTKACERailMetrics *metrics) {
    NSString *identifier = view.accessibilityIdentifier.lowercaseString ?: @"";
    if (identifier.length != 0) {
        return YTKACEIsShortsActionIdentifier(identifier);
    }
    return YTKACEShortsIsSaveButton(view, root, metrics);
}

static BOOL YTKACEActionIsFullyVisible(UIView *view, UIView *root) {
    CGRect frame = [view convertRect:view.bounds toView:root];
    return CGRectGetWidth(frame) > 20.0 &&
        CGRectGetHeight(frame) > 20.0 &&
        CGRectGetMidX(frame) > CGRectGetWidth(root.bounds) * 0.55 &&
        CGRectGetMinY(frame) >= 0.0 &&
        CGRectGetMaxY(frame) <= CGRectGetHeight(root.bounds);
}

static UIView *YTKACEShortsPlaybackOverlay(UIView *view, UIView *root) {
    for (UIView *candidate = view; candidate != nil;
         candidate = candidate.superview) {
        if ([NSStringFromClass(candidate.class)
                containsString:@"ReelWatchPlaybackOverlayView"]) {
            return candidate;
        }
        if (candidate == root) break;
    }
    CGSize full = root.bounds.size;
    for (UIView *candidate = view.superview; candidate != nil && candidate != root;
         candidate = candidate.superview) {
        CGSize size = candidate.bounds.size;
        if (size.width >= full.width * 0.9 && size.height >= full.height * 0.6) return candidate;
    }
    return nil;
}

static void YTKACECollectShortsActionsWalk(UIView *view,
                                           UIView *root,
                                           BOOL includeHidden,
                                           const YTKACERailMetrics *metrics,
                                           NSMutableArray<UIView *> *views) {
    if (view.tag != YTKACEShortsDownloadTag &&
        (includeHidden || (!view.hidden && view.alpha > 0.05)) &&
        YTKACEIsShortsActionView(view, root, metrics) &&
        YTKACEActionIsFullyVisible(view, root)) {
        [views addObject:view];
    }
    for (UIView *subview in view.subviews) {
        YTKACECollectShortsActionsWalk(subview, root, includeHidden, metrics, views);
    }
}

static void YTKACECollectShortsActions(UIView *view,
                                       UIView *root,
                                       BOOL includeHidden,
                                       NSMutableArray<UIView *> *views) {
    YTKACERailMetrics metrics = {0.0, 0.0, 0.0, NO};
    YTKACECollectRailMetrics(root, root, &metrics);
    YTKACECollectShortsActionsWalk(view, root, includeHidden, &metrics, views);
}

static BOOL YTKACEShortsHasDislikeView(NSArray<UIView *> *actions) {
    for (UIView *action in actions) {
        if (!action.hidden && [action.accessibilityIdentifier isEqualToString:@"id.ytkace_dislike_button"]) return YES;
    }
    return NO;
}

static UIView *YTKACEVisibleShortsAction(UIView *root) {
    NSMutableArray<UIView *> *actions = [NSMutableArray array];
    YTKACECollectShortsActions(root, root, NO, actions);
    NSString *expected = nil;
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.LikeHidden")) {
        expected = @"id.reel_like_button";
    } else if (YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.DislikeCount") &&
               YTKACEShortsHasDislikeView(actions)) {
        expected = @"id.ytkace_dislike_button";
    } else if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.CommentsHidden")) {
        expected = @"id.reel_comment_button";
    } else if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.ShareHidden")) {
        expected = @"id.reel_share_button";
    } else if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.RemixHidden")) {
        expected = @"id.reel_remix_button";
    } else if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.SoundHidden")) {
        expected = @"id.reel_pivot_button";
    }
    if (expected == nil) return nil;
    for (UIView *action in actions) {
        if (YTKACEShortsPlaybackOverlay(action, root) == nil) continue;
        if ([action.accessibilityIdentifier.lowercaseString
                isEqualToString:expected]) {
            return action;
        }
    }
    return nil;
}

static UIView *YTKACEVisibleShortsPlaybackOverlay(UIView *root) {
    NSString *className = NSStringFromClass(root.class);
    if ([className containsString:@"ReelWatchPlaybackOverlayView"] &&
        root.window != nil && !root.hidden && root.alpha > 0.05 &&
        CGRectGetWidth(root.bounds) > 200.0 &&
        CGRectGetHeight(root.bounds) > 300.0) {
        return root;
    }
    for (UIView *subview in root.subviews) {
        UIView *overlay = YTKACEVisibleShortsPlaybackOverlay(subview);
        if (overlay != nil) return overlay;
    }
    return nil;
}

static UIView *YTKACECurrentShortsPlaybackOverlay(UIView *root) {
    UIView *visibleOverlay = YTKACEVisibleShortsPlaybackOverlay(root);
    if (visibleOverlay != nil) return visibleOverlay;
    NSMutableArray<UIView *> *actions = [NSMutableArray array];
    YTKACECollectShortsActions(root, root, YES, actions);
    for (UIView *action in actions) {
        UIView *overlay = YTKACEShortsPlaybackOverlay(action, root);
        if (overlay != nil) return overlay;
    }
    return nil;
}

static void YTKACECompactShortsRail(UIView *root) {
    if (!YTKACEAnyShortsActionHidden()) return;
    NSMutableArray<UIView *> *actions = [NSMutableArray array];
    YTKACECollectShortsActions(root, root, YES, actions);
    for (UIView *action in actions) {
        NSValue *baselineValue = objc_getAssociatedObject(
            action, YTKACEShortsRailTransformAssociation);
        if (baselineValue == nil) {
            baselineValue = [NSValue valueWithCGAffineTransform:action.transform];
            objc_setAssociatedObject(action,
                YTKACEShortsRailTransformAssociation, baselineValue,
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    for (UIView *action in actions) {
        NSValue *baselineValue = objc_getAssociatedObject(
            action, YTKACEShortsRailTransformAssociation);
        CGFloat offset = 0.0;
        if (!action.hidden) {
            UIView *card = YTKACEShortsRailRoot(action);
            CGFloat actionY = [action.superview convertPoint:action.center toView:root].y;
            for (UIView *candidate in actions) {
                if (!candidate.hidden || YTKACEShortsRailRoot(candidate) != card) continue;
                id node = YTKACEShortsYogaValue(candidate, NSSelectorFromString(@"keepalive_node"));
                if (node != nil && objc_getAssociatedObject(node, YTKACEShortsOriginalYogaPositionAssociation) != nil) continue;
                CGFloat hiddenY = [candidate.superview convertPoint:candidate.center toView:root].y;
                if (hiddenY > actionY) {
                    offset += 64.0;
                }
            }
        }
        CGAffineTransform transform = CGAffineTransformTranslate(
            baselineValue.CGAffineTransformValue, 0.0, offset);
        if (!CGAffineTransformEqualToTransform(action.transform, transform)) action.transform = transform;
    }
}

static void YTKACERefreshShortsRail(UIView *root) {
    [UIView performWithoutAnimation:^{
        YTKACEApplyShortsActionVisibility(root);
        YTKACECompactShortsRail(root);
    }];
}

@interface YTKACEShortsRailReveal : NSObject
@property(nonatomic, weak) UIView *root;
- (void)observeAction:(UIView *)action mayStart:(BOOL)mayStart;
@end

@implementation YTKACEShortsRailReveal {
    NSHashTable<UIView *> *_seen;
    NSMapTable<UIView *, NSArray *> *_masks;
    CADisplayLink *_displayLink;
    NSArray *_previousLayout;
    NSString *_cardVideoID;
    BOOL _revealed;
    CFTimeInterval _startedAt;
    CFTimeInterval _stableSince;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _seen = [NSHashTable weakObjectsHashTable];
        _masks = [NSMapTable weakToStrongObjectsMapTable];
    }
    return self;
}

- (void)maskAction:(UIView *)view {
    NSArray *existing = [_masks objectForKey:view];
    if (existing != nil && view.layer.mask == existing[1]) return;
    CALayer *blank = [CALayer layer];
    [_masks setObject:@[view.layer.mask ?: NSNull.null, blank] forKey:view];
    view.layer.mask = blank;
}

- (void)finish {
    [_displayLink invalidate];
    _displayLink = nil;
    _previousLayout = nil;
    for (UIView *view in _masks.keyEnumerator) {
        NSArray *masks = [_masks objectForKey:view];
        if (view.layer.mask == masks[1]) {
            view.layer.mask = masks[0] == NSNull.null ? nil : masks[0];
        }
    }
    [_masks removeAllObjects];
}

- (NSArray *)maskRailAndReadLayout {
    UIView *root = self.root;
    NSMutableArray<UIView *> *actions = [NSMutableArray array];
    YTKACECollectShortsActions(root, root, YES, actions);
    NSMutableArray *layout = [NSMutableArray arrayWithCapacity:actions.count];
    for (UIView *view in actions) {
        if (YTKACEShortsRailRoot(view) != root) continue;
        [_seen addObject:view];
        [self maskAction:view];
        [layout addObject:@[
            [NSValue valueWithNonretainedObject:view],
            [NSValue valueWithCGRect:[view convertRect:view.bounds toView:root]],
            @(view.hidden)
        ]];
    }
    return layout;
}

- (void)checkLayout:(CADisplayLink *)displayLink {
    UIView *root = self.root;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (root.window == nil || !YTKACEAnyShortsActionHidden()) {
        [self finish];
    } else {
        [root layoutIfNeeded];
        YTKACERefreshShortsRail(root);
        NSArray *layout = [self maskRailAndReadLayout];
        CFTimeInterval now = displayLink.timestamp;
        if (![layout isEqualToArray:_previousLayout]) {
            _previousLayout = layout;
            _stableSince = now;
        }
        if ((layout.count != 0 && now - _stableSince >= 0.08) || now - _startedAt >= 0.28) {
            _revealed = YES;
            [self finish];
        }
    }
    [CATransaction commit];
}

- (void)observeAction:(UIView *)action mayStart:(BOOL)mayStart {
    if (action.window == nil) {
        [_seen removeObject:action];
        return;
    }
    // Child buttons can be replaced after the rail is visible. Only a new
    // card model may start another reveal, not another view in the same card.
    UIView *card = self.root;
    id model = YTKACEShortsYogaValue(card, NSSelectorFromString(@"contentModel"));
    NSString *videoID = YTKACEShortsYogaValue(model, NSSelectorFromString(@"videoId"));
    if ([videoID isKindOfClass:NSString.class] && videoID.length == 11) {
        if (_cardVideoID != nil && ![_cardVideoID isEqualToString:videoID]) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [self finish];
            [CATransaction commit];
            [_seen removeAllObjects];
            _revealed = NO;
        }
        _cardVideoID = [videoID copy];
    }
    if (_revealed) return;
    BOOL newAction = ![_seen containsObject:action];
    if (newAction) [_seen addObject:action];
    if (_displayLink == nil && (!newAction || !mayStart)) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self maskAction:action];
    if (_displayLink == nil) {
        _startedAt = CACurrentMediaTime();
        _stableSince = _startedAt;
        _previousLayout = [self maskRailAndReadLayout];
        _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(checkLayout:)];
        [_displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    } else if (newAction) {
        _stableSince = CACurrentMediaTime();
    }
    [CATransaction commit];
}

@end

static void YTKACEObserveShortsRailAction(UIView *root, UIView *action, BOOL mayStart) {
    static const void *association = &association;
    YTKACEShortsRailReveal *reveal = objc_getAssociatedObject(root, association);
    if (reveal == nil && mayStart && action.window != nil) {
        reveal = [YTKACEShortsRailReveal new];
        reveal.root = root;
        objc_setAssociatedObject(root, association, reveal, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [reveal observeAction:action mayStart:mayStart];
}

static void YTKACEPositionShortsDownload(UIView *host,
                                         UIView *action,
                                         UIButton *download) {
    NSArray<NSLayoutConstraint *> *constraints = objc_getAssociatedObject(
        download, YTKACEShortsDownloadConstraintsAssociation);
    NSInteger position = [NSUserDefaults.standardUserDefaults
        integerForKey:@"YTKACE.Preference.Shorts.DownloadPosition"];
    BOOL legacyHost = [NSStringFromClass(host.class) containsString:@"ReelWatchPlaybackOverlayView"];
    if (position == 0 && !legacyHost) {
        if (constraints.count != 0) [NSLayoutConstraint deactivateConstraints:constraints];
        download.translatesAutoresizingMaskIntoConstraints = YES;
        UIEdgeInsets safe = host.safeAreaInsets;
        download.frame = CGRectMake(round(CGRectGetWidth(host.bounds) - safe.right - 12.0 - 36.0),
                                    round(safe.top + 65.0), 36.0, 36.0);
        download.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
        return;
    }
    if (position == 0) {
        if (download.translatesAutoresizingMaskIntoConstraints) {
            download.translatesAutoresizingMaskIntoConstraints = NO;
        }
        if (constraints == nil) {
            constraints = @[
                [download.widthAnchor constraintEqualToConstant:36.0],
                [download.heightAnchor constraintEqualToConstant:36.0],
                [download.trailingAnchor constraintEqualToAnchor:
                    host.safeAreaLayoutGuide.trailingAnchor constant:-12.0],
                [download.topAnchor constraintEqualToAnchor:
                    host.safeAreaLayoutGuide.topAnchor constant:65.0]
            ];
            objc_setAssociatedObject(download,
                YTKACEShortsDownloadConstraintsAssociation,
                constraints, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [NSLayoutConstraint activateConstraints:constraints];
        [host layoutIfNeeded];
        return;
    }

    if (constraints.count != 0) {
        [NSLayoutConstraint deactivateConstraints:constraints];
    }
    download.translatesAutoresizingMaskIntoConstraints = YES;
    CGFloat centerX = CGRectGetWidth(host.bounds) - 32.0;
    CGFloat top = host.safeAreaInsets.top + 65.0;
    if (action == nil && !CGRectIsEmpty(download.frame) &&
        CGRectGetWidth(download.frame) >= 35.0) {
        return;
    }
    if (action != nil) {
        CGRect frame = [action convertRect:action.bounds toView:host];
        centerX = CGRectGetMidX(frame);
        top = CGRectGetMinY(frame) - 48.0;
    }
    top = MAX(host.safeAreaInsets.top + 52.0, top);
    download.frame = CGRectMake(round(centerX - 18.0), round(top), 36.0, 36.0);
    download.autoresizingMask =
        UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
}

static NSString *YTKACEShortsHookKey(Class cls, SEL selector) {
    return [NSString stringWithFormat:@"%@|%@", NSStringFromClass(cls),
                                      NSStringFromSelector(selector)];
}

static IMP YTKACEShortsOriginal(id receiver, SEL selector,
                                NSUInteger ordinal) {
    NSUInteger candidate = 0;
    for (Class cls = object_getClass(receiver); cls != Nil;
         cls = class_getSuperclass(cls)) {
        IMP original = (IMP)[YTKACEShortsOriginals[
            YTKACEShortsHookKey(cls, selector)] pointerValue];
        if (original != NULL &&
            original != (IMP)YTKACEReelLayout &&
            original != (IMP)YTKACEReelOverlayLayout &&
            original != (IMP)YTKACEShortsControllerLayout &&
            original != (IMP)YTKACEPausedLayout &&
            original != (IMP)YTKACEInteractiveStickerLayout) {
            if (candidate == ordinal) {
                return original;
            }
            candidate++;
        }
    }
    return NULL;
}

static void YTKACEInvokeShortsOriginal(id receiver, SEL selector) {
    NSMutableDictionary *threadState = NSThread.currentThread.threadDictionary;
    NSString *depthKey = [NSString stringWithFormat:
        @"YTKACE.Shorts.%p.%@", receiver, NSStringFromSelector(selector)];
    NSUInteger depth = [threadState[depthKey] unsignedIntegerValue];
    IMP original = YTKACEShortsOriginal(receiver, selector, depth);
    if (original == NULL) return;

    threadState[depthKey] = @(depth + 1);
    @try {
        ((void (*)(id, SEL))original)(receiver, selector);
    } @finally {
        if (depth == 0) {
            [threadState removeObjectForKey:depthKey];
        } else {
            threadState[depthKey] = @(depth);
        }
    }
}

static Method YTKACEShortsDirectMethod(Class cls, SEL selector) {
    if (cls == Nil) return NULL;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    Method result = NULL;
    for (unsigned int index = 0; index < count; index++) {
        if (method_getName(methods[index]) == selector) {
            result = methods[index];
            break;
        }
    }
    free(methods);
    return result;
}

static BOOL YTKACEShortsIsReplacement(IMP implementation) {
    return implementation == (IMP)YTKACEReelLayout ||
        implementation == (IMP)YTKACEReelOverlayLayout ||
        implementation == (IMP)YTKACEShortsControllerLayout ||
        implementation == (IMP)YTKACEPausedLayout ||
        implementation == (IMP)YTKACEInteractiveStickerLayout;
}

static id YTKACEShortsObject(id receiver, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return [receiver respondsToSelector:selector]
        ? ((id (*)(id, SEL))objc_msgSend)(receiver, selector) : nil;
}

static id YTKACEShortsResponseFromObject(id object,
                                         NSHashTable *visited,
                                         NSUInteger depth) {
    if (object == nil || depth > 7 || [visited containsObject:object]) {
        return nil;
    }
    [visited addObject:object];
    id response = YTKACEShortsObject(object, @"contentPlayerResponse") ?:
        YTKACEShortsObject(object, @"playerResponse");
    if (response != nil) {
        return response;
    }
    for (NSString *name in @[@"_youtubeiOSPlayerViewController", @"parentResponder",
                              @"parentViewController", @"eventsDelegate",
                              @"playbackController", @"activeVideoPlayerOverlay"]) {
        id related = YTKACEShortsObject(object, name);
        response = YTKACEShortsResponseFromObject(related, visited, depth + 1);
        if (response != nil) {
            return response;
        }
    }
    if ([object isKindOfClass:UIResponder.class]) {
        return YTKACEShortsResponseFromObject(
            ((UIResponder *)object).nextResponder, visited, depth + 1);
    }
    return nil;
}

static NSMutableDictionary<NSString *, NSNumber *> *YTKACEShortsBarrenClasses;

static id YTKACEShortsPlayerResponseFromObject(id object) {
    if (object == nil) return nil;
    NSString *name = NSStringFromClass([object class]);
    if (YTKACEShortsBarrenClasses == nil) {
        YTKACEShortsBarrenClasses = [NSMutableDictionary dictionary];
    }
    if (YTKACEShortsBarrenClasses[name].integerValue >= 3) return nil;

    NSHashTable *visited = [NSHashTable hashTableWithOptions:
        NSPointerFunctionsObjectPointerPersonality];
    id result = YTKACEShortsResponseFromObject(object, visited, 0);
    if (result != nil) {
        [YTKACEShortsBarrenClasses removeObjectForKey:name];
    } else {
        YTKACEShortsBarrenClasses[name] =
            @(YTKACEShortsBarrenClasses[name].integerValue + 1);
    }
    return result;
}

@interface YTKACEShortsDownloadTarget : NSObject
+ (instancetype)sharedTarget;
- (void)downloadTapped:(UIButton *)sender;
- (void)openRegularTapped:(UIButton *)sender;
- (void)shortsPagerDragged:(UIPanGestureRecognizer *)gesture;
@end

static UIScrollView *YTKACEShortsRegularPager(UIView *host) {
    for (UIView *view = host.superview; view != nil; view = view.superview) {
        if ([view isKindOfClass:UIScrollView.class] &&
            CGRectGetHeight(view.bounds) >= CGRectGetHeight(host.bounds) * 0.75) {
            return (UIScrollView *)view;
        }
    }
    return nil;
}

static BOOL YTKACEShortsRegularHostSettled(UIView *host) {
    UIWindow *window = host.window;
    if (window == nil || host.hidden || host.alpha < 0.05) return NO;
    UIScrollView *pager = YTKACEShortsRegularPager(host);
    UIGestureRecognizerState panState = pager.panGestureRecognizer.state;
    if (pager.dragging || pager.decelerating || panState == UIGestureRecognizerStateBegan ||
        panState == UIGestureRecognizerStateChanged) return NO;
    CGRect frame = [host convertRect:host.bounds toView:window];
    CGRect visible = window.bounds;
    if (pager != nil) {
        visible = CGRectIntersection(visible, [pager convertRect:pager.bounds toView:window]);
    }
    CGRect overlap = CGRectIntersection(frame, visible);
    return !CGRectIsEmpty(overlap) && CGRectGetHeight(overlap) >= CGRectGetHeight(frame) * 0.9;
}

static NSString *YTKACEShortsRegularVideoID(UIView *view) {
    BOOL recordedEnabled = YTKACEFeatureEnabled(YTKACEShortsRegularKey);
    BOOL liveEnabled = YTKACEFeatureEnabled(YTKACEShortsLiveRegularKey);
    if (!recordedEnabled && !liveEnabled) return nil;

    NSString *activeID = nil;
    for (UIResponder *responder = view; responder != nil; responder = responder.nextResponder) {
        id value = YTKACEShortsObject(responder, @"activeReelPlaybackVideoID");
        if ([value isKindOfClass:NSString.class] && [value length] == 11) {
            activeID = value;
            break;
        }
    }
    if (activeID != nil && recordedEnabled && liveEnabled) return activeID;
    NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    id response = YTKACEShortsResponseFromObject(view, visited, 0);
    NSString *responseID = response == nil ? nil : [YTKACEStreamResolver videoIDFromPlayerResponse:response];
    NSString *videoID = activeID ?: responseID;
    if (videoID.length != 11) return nil;
    if (recordedEnabled && liveEnabled) return videoID;

    if (![videoID isEqualToString:responseID]) response = nil;
    NSNumber *live = response == nil ? nil : [YTKACEStreamResolver liveStatusFromPlayerResponse:response];
    if (live == nil) {
        id cached = YTKACECachedPlayerResponse(videoID);
        if (cached != nil) live = [YTKACEStreamResolver liveStatusFromPlayerResponse:cached];
    }
    return live != nil && (live.boolValue ? liveEnabled : recordedEnabled) ? videoID : nil;
}

@implementation YTKACEShortsDownloadTarget
+ (instancetype)sharedTarget {
    static YTKACEShortsDownloadTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ target = [YTKACEShortsDownloadTarget new]; });
    return target;
}
- (void)downloadTapped:(UIButton *)sender {
    [YTKACEShortsBarrenClasses removeAllObjects];
    id fromView = YTKACEShortsPlayerResponseFromObject(sender);
    id response = fromView ?: YTKACELatestShortsPlayerResponse;
    YTKACEDownloadCoordinator.sharedCoordinator.playerResponse = response;
    [YTKACEDownloadCoordinator.sharedCoordinator
        showShortsDownloadMenuFromView:sender];
}
- (void)openRegularTapped:(UIButton *)sender {
    UIView *host = sender.superview;
    NSString *videoID = YTKACEShortsRegularVideoID(host);
    NSString *playingVideoID = objc_getAssociatedObject(host, YTKACEShortsRegularPlaybackAssociation);
    if ([videoID isEqualToString:playingVideoID] &&
        YTKACEShortsRegularHostSettled(host)) YTKACEOpenRegularVideo(videoID, sender);
}
- (void)shortsPagerDragged:(UIPanGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    for (UIView *host in YTKACEShortsRegularHosts.allObjects) {
        if (![host isDescendantOfView:gesture.view]) continue;
        objc_setAssociatedObject(host, YTKACEShortsRegularPlaybackAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIButton *button = objc_getAssociatedObject(host, YTKACEShortsRegularButtonAssociation);
        button.hidden = YES;
    }
}
@end

static void YTKACEConfigureShortsRegularButton(UIView *host) {
    if (host == nil) return;
    UIButton *button = objc_getAssociatedObject(host, YTKACEShortsRegularButtonAssociation);
    if (YTKACEFeatureEnabled(YTKACEShortsRegularKey) || YTKACEFeatureEnabled(YTKACEShortsLiveRegularKey)) {
        [YTKACEShortsRegularHosts addObject:host];
        UIScrollView *pager = YTKACEShortsRegularPager(host);
        if (pager != nil && objc_getAssociatedObject(pager, YTKACEShortsRegularPlaybackAssociation) == nil) {
            [pager.panGestureRecognizer addTarget:YTKACEShortsDownloadTarget.sharedTarget
                                           action:@selector(shortsPagerDragged:)];
            objc_setAssociatedObject(pager, YTKACEShortsRegularPlaybackAssociation, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    NSString *playingVideoID = objc_getAssociatedObject(host, YTKACEShortsRegularPlaybackAssociation);
    BOOL show = playingVideoID != nil && !YTKACEShortsNewFullscreenActive() &&
        YTKACEShortsRegularHostSettled(host) &&
        [YTKACEShortsRegularVideoID(host) isEqualToString:playingVideoID];
    if (show && button == nil) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.accessibilityIdentifier = @"YTKACE Shorts Regular Player";
        button.accessibilityLabel = YTKACELocalized(@"Open in Regular Player");
        button.tintColor = UIColor.whiteColor;
        button.imageView.layer.shadowColor = UIColor.blackColor.CGColor;
        button.imageView.layer.shadowOpacity = 0.55;
        button.imageView.layer.shadowRadius = 3.0;
        button.imageView.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        [button setImage:[UIImage systemImageNamed:@"play.rectangle"] forState:UIControlStateNormal];
        [button addTarget:YTKACEShortsDownloadTarget.sharedTarget action:@selector(openRegularTapped:)
         forControlEvents:UIControlEventTouchUpInside];
        [host addSubview:button];
        objc_setAssociatedObject(host, YTKACEShortsRegularButtonAssociation, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect safeArea = host.safeAreaLayoutGuide.layoutFrame;
    const CGFloat size = 44.0;
    const CGFloat margin = 12.0;
    CGRect range = CGRectInset(safeArea, margin + size / 2.0, margin + size / 2.0);
    button.hidden = !show || CGRectIsEmpty(range);
    if (button == nil || button.hidden) return;

    double horizontal = [YTKACEPreferenceObject(@"YTKACE.Preference.Shorts.RegularPlayerHorizontalPosition") doubleValue];
    double vertical = [YTKACEPreferenceObject(@"YTKACE.Preference.Shorts.RegularPlayerVerticalPosition") doubleValue];
    CGFloat x = CGRectGetMinX(range) + CGRectGetWidth(range) * MIN(100.0, MAX(0.0, horizontal)) / 100.0;
    CGFloat y = CGRectGetMinY(range) + CGRectGetHeight(range) * MIN(100.0, MAX(0.0, vertical)) / 100.0;
    button.bounds = CGRectMake(0, 0, size, size);
    button.center = CGPointMake(x, y);
    [host bringSubviewToFront:button];
}

static double YTKACEShortsDouble(id receiver, NSArray<NSString *> *names) {
    for (NSString *name in names) {
        SEL selector = NSSelectorFromString(name);
        if ([receiver respondsToSelector:selector]) {
            return ((double (*)(id, SEL))objc_msgSend)(receiver, selector);
        }
    }
    return 0.0;
}

static id YTKACEShortsParent(id receiver) {
    SEL selector = NSSelectorFromString(@"parentViewController");
    return [receiver respondsToSelector:selector]
        ? ((id (*)(id, SEL))objc_msgSend)(receiver, selector)
        : nil;
}

static id YTKACEFindShortsController(id receiver) {
    id current = receiver;
    for (NSInteger index = 0; current != nil && index < 10; index++) {
        NSString *name = NSStringFromClass([current class]).lowercaseString;
        if ([name containsString:@"shorts"] || [name containsString:@"reel"]) {
            return current;
        }
        id parent = YTKACEShortsParent(current);
        if (parent != nil && parent != current) {
            current = parent;
        } else if ([current isKindOfClass:UIResponder.class]) {
            current = ((UIResponder *)current).nextResponder;
        } else {
            break;
        }
    }
    return nil;
}

static BOOL YTKACEAdvanceShort(id controller, id sender) {
    for (NSString *name in @[
        @"reelContentViewRequestsAdvanceToNextVideo:",
        @"advanceToNextVideo:",
        @"advanceToNextVideo",
        @"scrollToNextVideo"
    ]) {
        SEL selector = NSSelectorFromString(name);
        Method method = class_getInstanceMethod([controller class], selector);
        if (method == NULL) {
            continue;
        }
        if (method_getNumberOfArguments(method) == 3) {
            ((void (*)(id, SEL, id))objc_msgSend)(controller, selector, sender);
        } else {
            ((void (*)(id, SEL))objc_msgSend)(controller, selector);
        }
        return YES;
    }
    SEL reelAdvance = NSSelectorFromString(@"advanceToNextReelWithTransitionType:");
    id current = controller;
    for (NSInteger depth = 0; current != nil && depth < 8; depth++) {
        Method method = class_getInstanceMethod([current class], reelAdvance);
        if (method != NULL) {
            char type[8] = {0};
            method_getArgumentType(method, 2, type, sizeof(type));
            if (strchr("qQiIlL", type[0]) != NULL && type[1] == 0) {
                ((void (*)(id, SEL, long long))objc_msgSend)(current, reelAdvance, 0);
                return YES;
            }
        }
        id parent = YTKACEShortsParent(current);
        current = parent != nil && parent != current ? parent
            : ([current isKindOfClass:UIResponder.class] ? ((UIResponder *)current).nextResponder : nil);
    }
    UIView *view = [controller isKindOfClass:UIViewController.class] ? ((UIViewController *)controller).view : nil;
    for (UIView *candidate = view.superview; candidate != nil; candidate = candidate.superview) {
        if (![candidate isKindOfClass:UIScrollView.class]) continue;
        UIScrollView *pager = (UIScrollView *)candidate;
        CGFloat page = CGRectGetHeight(pager.bounds);
        if (page < 100.0 || page < CGRectGetHeight(view.bounds) * 0.9) continue;
        CGFloat next = round(pager.contentOffset.y / page) * page + page;
        if (next > pager.contentSize.height - page + 1.0) break;
        [pager setContentOffset:CGPointMake(pager.contentOffset.x, next) animated:YES];
        return YES;
    }
    return NO;
}

static void YTKACEUpdateShortsProgress(void) {
    BOOL enabled = YTKACEFeatureEnabled(@"shortsProgress");
    CGFloat ratio = YTKACELastShortsDuration > 0.0
        ? (CGFloat)MIN(1.0, MAX(0.0, YTKACELastShortsTime / YTKACELastShortsDuration))
        : 0.0;
    for (UIView *view in YTKACEReelViews.allObjects) {
        CALayer *track = objc_getAssociatedObject(view, YTKACEShortsTrackAssociation);
        CALayer *fill = objc_getAssociatedObject(view, YTKACEShortsFillAssociation);
        track.hidden = !enabled;
        fill.hidden = !enabled;
        if (enabled) {
            CGFloat height = 3.0;
            track.frame = CGRectMake(0.0,
                                     MAX(0.0, CGRectGetHeight(view.bounds) - height),
                                     CGRectGetWidth(view.bounds),
                                     height);
            fill.frame = CGRectMake(0.0, 0.0,
                                    CGRectGetWidth(track.bounds) * ratio,
                                    height);
            YTKACEStyleProgressLayer(fill, CGRectGetWidth(track.bounds));
        }
    }
}

@interface YTKACEShortsPinchTarget : NSObject <UIGestureRecognizerDelegate>
@end

@implementation YTKACEShortsPinchTarget
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    if ([other isKindOfClass:UIPinchGestureRecognizer.class]) return NO;
    if ([other.view isKindOfClass:UIScrollView.class] &&
        other == ((UIScrollView *)other.view).panGestureRecognizer) return NO;
    return YES;
}

- (void)stopPagerUnder:(UIView *)view {
    UIScrollView *pager = nil;
    for (UIView *candidate = view.superview; candidate != nil; candidate = candidate.superview) {
        if ([candidate isKindOfClass:UIScrollView.class]) {
            pager = (UIScrollView *)candidate;
            break;
        }
    }
    if (pager == nil) return;
    CGFloat page = CGRectGetHeight(pager.bounds);
    CGPoint offset = pager.contentOffset;
    pager.panGestureRecognizer.enabled = NO;
    pager.panGestureRecognizer.enabled = YES;
    if (page > 1.0) {
        CGFloat snapped = round(offset.y / page) * page;
        if (fabs(snapped - offset.y) > 0.5) [pager setContentOffset:CGPointMake(offset.x, snapped) animated:YES];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    if (![other isKindOfClass:UIPinchGestureRecognizer.class] || other == gesture) return NO;
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    return YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.PinchFullscreen");
}

- (void)pinched:(UIPinchGestureRecognizer *)pinch {
    if (pinch.state == UIGestureRecognizerStateBegan) {
        [self stopPagerUnder:pinch.view];
        return;
    }
    if (pinch.state != UIGestureRecognizerStateEnded) return;
    BOOL active = YTKACEShortsNewFullscreenActive();
    if (pinch.scale > 1.0 && !active) {
        YTKACESetShortsNewFullscreen(pinch.view, YES);
    } else if (pinch.scale < 1.0 && active) {
        YTKACESetShortsNewFullscreen(pinch.view, NO);
    }
}
@end

static const void *YTKACEShortsPinchAssociation = &YTKACEShortsPinchAssociation;
static const void *YTKACEShortsRetryAssociation = &YTKACEShortsRetryAssociation;
static void YTKACEConfigureReelView(UIView *receiver, BOOL showDownload);
static IMP OriginalReelElementLayout;

// The Shorts top bar is its own element, so the Top Bar toggles for
// Messages and Search are applied here too. The buttons have no ids and
// localized labels, so they're matched by icon name.
extern "C" void YTKACEEnsureElementIconNames(void);

static UIView *YTKACEShortsTopBar(UIView *view, NSUInteger depth) {
    if ([view.accessibilityIdentifier isEqualToString:@"eml.top_bar"]) return view;
    if (depth >= 4) return nil;
    for (UIView *child in view.subviews) {
        UIView *bar = YTKACEShortsTopBar(child, depth + 1);
        if (bar != nil) return bar;
    }
    return nil;
}

static NSString *YTKACEShortsTopBarHideKey(UIView *icon) {
    NSString *name = YTKACEElementIconName(icon).lastPathComponent.lowercaseString;
    if ([name hasPrefix:@"bubble_stack"]) return @"YTKACE.Preference.Navigation.MessagesHidden";
    if ([name containsString:@"search"]) return @"YTKACE.Preference.Navigation.SearchHidden";
    return nil;
}

extern "C" void YTKACEApplyShortsTopBarView(UIView *bar) {
    if (bar == nil) return;
    NSMutableArray<UIView *> *icons = [NSMutableArray array];
    for (UIView *child in bar.subviews) {
        CGSize size = child.bounds.size;
        if (size.width > 0.0 && size.width <= 48.0 && size.height <= 48.0) [icons addObject:child];
    }
    [icons sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return a.center.x < b.center.x ? NSOrderedAscending
            : (a.center.x > b.center.x ? NSOrderedDescending : NSOrderedSame);
    }];
    NSMutableSet<UIView *> *removed = [NSMutableSet set];
    for (UIView *icon in icons) {
        NSString *key = YTKACEShortsTopBarHideKey(icon);
        if (key == nil) continue;
        BOOL hidden = YTKACEFeatureEnabled(key);
        YTKACESetShortsHidden(icon, hidden);
        if (hidden) [removed addObject:icon];
    }
    // Slide the buttons left of a hidden one over so there's no gap.
    CGFloat shift = 0.0;
    for (NSInteger i = (NSInteger)icons.count - 1; i >= 0; i--) {
        UIView *icon = icons[(NSUInteger)i];
        BOOL gone = [removed containsObject:icon];
        if (gone && (NSUInteger)i + 1 < icons.count) {
            shift += icons[(NSUInteger)i + 1].center.x - icon.center.x;
        }
        icon.transform = gone || shift == 0.0
            ? CGAffineTransformIdentity
            : CGAffineTransformMakeTranslation(shift, 0.0);
    }
}

// The buttons are often added after this layout, so the display view
// hook in ContentVisibilityHooks also calls in when one is added.
extern "C" void YTKACEShortsTopBarChildMoved(UIView *view) {
    UIView *bar = [view.accessibilityIdentifier isEqualToString:@"eml.top_bar"]
        ? view
        : ([view.superview.accessibilityIdentifier isEqualToString:@"eml.top_bar"] ? view.superview : nil);
    if (bar == nil) return;
    __weak UIView *weakBar = bar;
    [NSOperationQueue.mainQueue addOperationWithBlock:^{
        YTKACEApplyShortsTopBarView(weakBar);
    }];
}

static void YTKACEReelElementLayout(UIView *receiver, SEL selector) {
    if (OriginalReelElementLayout != NULL) ((void (*)(id, SEL))OriginalReelElementLayout)(receiver, selector);
    YTKACEApplyShortsTopBarView(YTKACEShortsTopBar(receiver, 0));
    if (!YTKACEShortsNewFullscreenActive() || receiver.alpha <= 0.01 || receiver.window == nil) return;
    Class containerClass = NSClassFromString(@"YTReelContainerView");
    UIView *container = receiver.superview;
    for (NSUInteger depth = 0; container != nil && depth < 8 && ![container isKindOfClass:containerClass]; depth++) {
        container = container.superview;
    }
    if (![container isKindOfClass:containerClass]) return;
    YTKACERegisterFadedShortsContainer(container);
    YTKACEFadeShortsElement(receiver);
}

static void YTKACEPrepareNewShortsContainer(UIView *receiver) {
    if (![NSStringFromClass(receiver.class) isEqualToString:@"YTReelContainerView"]) return;
    if (objc_getAssociatedObject(receiver, YTKACEShortsPinchAssociation) == nil) {
        static YTKACEShortsPinchTarget *target;
        if (target == nil) target = [YTKACEShortsPinchTarget new];
        UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:target
                                                                                    action:@selector(pinched:)];
        pinch.delegate = target;
        pinch.cancelsTouchesInView = NO;
        [receiver addGestureRecognizer:pinch];
        objc_setAssociatedObject(receiver, YTKACEShortsPinchAssociation, pinch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void YTKACEConfigureReelView(UIView *receiver, BOOL showDownload) {
    [YTKACEReelViews addObject:receiver];
    YTKACEPrepareNewShortsContainer(receiver);
    CALayer *track = objc_getAssociatedObject(receiver, YTKACEShortsTrackAssociation);
    CALayer *fill = objc_getAssociatedObject(receiver, YTKACEShortsFillAssociation);
    if (track == nil) {
        track = [CALayer layer];
        track.backgroundColor = [UIColor colorWithWhite:0.45 alpha:0.55].CGColor;
        track.zPosition = 10000.0;
        fill = [CALayer layer];
        fill.backgroundColor = UIColor.redColor.CGColor;
        objc_setAssociatedObject(receiver, YTKACEShortsFillAssociation,
                                 fill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [track addSublayer:fill];
        [receiver.layer addSublayer:track];
        objc_setAssociatedObject(receiver, YTKACEShortsTrackAssociation,
                                 track, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(receiver, YTKACEShortsFillAssociation,
                                 fill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (showDownload) {
        YTKACERefreshShortsRail(receiver);
    }
    BOOL visibleHost = receiver.window != nil && !receiver.hidden &&
        receiver.alpha > 0.05 && CGRectGetWidth(receiver.bounds) > 200.0 &&
        CGRectGetHeight(receiver.bounds) > 300.0;
    UIView *action = showDownload && visibleHost
        ? YTKACEVisibleShortsAction(receiver)
        : nil;
    UIView *downloadHost = action == nil
        ? YTKACECurrentShortsPlaybackOverlay(receiver)
        : YTKACEShortsPlaybackOverlay(action, receiver);
    if (![NSStringFromClass(downloadHost.class) containsString:@"ReelWatchPlaybackOverlayView"]) {
        Class containerClass = NSClassFromString(@"YTReelContainerView");
        UIView *container = nil;
        for (UIView *candidate = action ?: receiver; candidate != nil; candidate = candidate.superview) {
            if (containerClass != Nil && [candidate isKindOfClass:containerClass]) {
                container = candidate;
                break;
            }
        }
        if (container == nil && containerClass != Nil && [receiver isKindOfClass:containerClass]) container = receiver;
        if (container != nil && showDownload && visibleHost) downloadHost = container;
        else if (container == nil && downloadHost != nil &&
                 ![NSStringFromClass(downloadHost.class) containsString:@"ReelWatchPlaybackOverlayView"]) downloadHost = nil;
    }
    if (showDownload && visibleHost) YTKACEConfigureShortsRegularButton(downloadHost);
    UIButton *download = objc_getAssociatedObject(
        downloadHost, YTKACEShortsDownloadAssociation);
    if (showDownload && visibleHost && downloadHost != nil &&
        download == nil) {
        download = [UIButton buttonWithType:UIButtonTypeSystem];
        download.tag = YTKACEShortsDownloadTag;
        download.accessibilityIdentifier = @"YTKACE Shorts Download";
        download.accessibilityLabel = YTKACELocalized(@"Download Short");
        download.tintColor = UIColor.whiteColor;
        [download setImage:YTKACEDownloadGlyphImage()
                  forState:UIControlStateNormal];
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:20.0
                                                            weight:UIImageSymbolWeightMedium];
        [download setPreferredSymbolConfiguration:configuration
                                  forImageInState:UIControlStateNormal];
        download.layer.shadowColor = UIColor.blackColor.CGColor;
        download.layer.shadowOpacity = 0.55;
        download.layer.shadowRadius = 4.0;
        download.layer.shadowOffset = CGSizeMake(0.0, 2.0);
        download.translatesAutoresizingMaskIntoConstraints = NO;
        [download addTarget:YTKACEShortsDownloadTarget.sharedTarget
                     action:@selector(downloadTapped:)
           forControlEvents:UIControlEventTouchUpInside];
        [downloadHost addSubview:download];
        objc_setAssociatedObject(downloadHost, YTKACEShortsDownloadAssociation,
            download, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (download != nil && download.superview == downloadHost) {
        if (action != nil) {
            objc_setAssociatedObject(download,
                YTKACEShortsDownloadAnchoredAssociation, @YES,
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        BOOL railMode = [NSUserDefaults.standardUserDefaults
            integerForKey:@"YTKACE.Preference.Shorts.DownloadPosition"] != 0;
        BOOL anchored = [objc_getAssociatedObject(download,
            YTKACEShortsDownloadAnchoredAssociation) boolValue];
        BOOL legacyHost = [NSStringFromClass(downloadHost.class) containsString:@"ReelWatchPlaybackOverlayView"];
        download.hidden = !YTKACEDownloadsEnabled() ||
            (railMode && !anchored && (legacyHost || !YTKACEShortsNewFullscreenActive()));
        YTKACEPositionShortsDownload(downloadHost, action, download);
        [downloadHost bringSubviewToFront:download];
        NSMutableArray<UIView *> *stack =
            [NSMutableArray arrayWithObject:downloadHost];
        NSUInteger duplicates = 0;
        while (stack.count != 0) {
            UIView *candidate = stack.lastObject;
            [stack removeLastObject];
            for (UIView *subview in candidate.subviews) {
                if (subview.tag == YTKACEShortsDownloadTag &&
                    subview != download) {
                    duplicates++;
                    [subview removeFromSuperview];
                } else {
                    [stack addObject:subview];
                }
            }
        }
        (void)duplicates;
    }
    if (showDownload && download != nil && download.hidden && YTKACEDownloadsEnabled() && action == nil &&
        downloadHost != nil) {
        NSUInteger retries = [objc_getAssociatedObject(downloadHost, YTKACEShortsRetryAssociation) unsignedIntegerValue];
        if (retries < 4) {
            objc_setAssociatedObject(downloadHost, YTKACEShortsRetryAssociation, @(retries + 1),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            static const double delays[] = {0.3, 0.7, 1.5, 3.0};
            __weak UIView *weakReceiver = receiver;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[retries] * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIView *strongReceiver = weakReceiver;
                if (strongReceiver.window != nil) YTKACEConfigureReelView(strongReceiver, YES);
            });
        }
    } else if (download != nil && !download.hidden) {
        objc_setAssociatedObject(downloadHost, YTKACEShortsRetryAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    static NSTimeInterval lastResolve = 0.0;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (YTKACELatestShortsPlayerResponse == nil || now - lastResolve > 0.5) {
        lastResolve = now;
        id response = YTKACEShortsPlayerResponseFromObject(receiver);
        if (response != nil) {
            YTKACELatestShortsPlayerResponse = response;
        }
    }
    YTKACEUpdateShortsProgress();
}

static void YTKACEReelLayout(UIView *receiver, SEL selector) {
    YTKACEInvokeShortsOriginal(receiver, selector);
    YTKACEConfigureReelView(receiver, NO);
}

static void YTKACEReelOverlayLayout(UIView *receiver, SEL selector) {
    YTKACEInvokeShortsOriginal(receiver, selector);
    YTKACEConfigureReelView(receiver, YES);
}

static void YTKACEShortsControllerLayout(UIViewController *receiver,
                                         SEL selector) {
    YTKACEInvokeShortsOriginal(receiver, selector);
    YTKACEConfigureReelView(receiver.view, YES);
    if (![objc_getAssociatedObject(receiver,
            YTKACEShortsInitialRefreshAssociation) boolValue]) {
        objc_setAssociatedObject(receiver,
            YTKACEShortsInitialRefreshAssociation, @YES,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIViewController *weakReceiver = receiver;
        for (NSNumber *delay in @[@0.08, @0.30]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                    UIViewController *controller = weakReceiver;
                    if (controller.view.window != nil) {
                        YTKACEConfigureReelView(controller.view, YES);
                    }
                });
        }
    }
}

static void YTKACEPausedLayout(UIView *receiver, SEL selector) {
    YTKACEInvokeShortsOriginal(receiver, selector);
    BOOL hidden = YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.PauseCardHidden");
    YTKACESetShortsHidden(receiver, hidden);
}

static void YTKACEInteractiveStickerLayout(UIView *receiver, SEL selector) {
    YTKACEInvokeShortsOriginal(receiver, selector);
    NSString *token = [NSString stringWithFormat:@"%@ %@ %@",
        NSStringFromClass(receiver.class).lowercaseString,
        receiver.accessibilityIdentifier.lowercaseString ?: @"",
        receiver.description.lowercaseString ?: @""];
    BOOL product = YTKACEFeatureEnabled(@"YTKACE.Preference.Overlay.ProductsHidden") &&
        ([token containsString:@"product"] ||
         [token containsString:@"shopping"]);
    BOOL stickerAd = YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.StickerAdsHidden") &&
        (([token containsString:@"sticker"] &&
          ([token containsString:@"sponsor"] ||
           [token containsString:@"promot"] ||
           [token containsString:@"brand"] ||
           [token containsString:@"product"])) ||
         [token containsString:@"shorts_ads_shopping"]);
    YTKACESetShortsHidden(receiver, product || stickerAd);
}

static void YTKACEInstallShortsLayout(NSString *className, IMP replacement) {
    Class cls = NSClassFromString(className);
    SEL selector = @selector(layoutSubviews);
    if (YTKACEShortsDirectMethod(cls, selector) == NULL) return;
    NSString *key = YTKACEShortsHookKey(cls, selector);
    if ([YTKACEShortsInstalledHooks containsObject:key]) return;
    IMP current = method_getImplementation(class_getInstanceMethod(cls, selector));
    if (YTKACEShortsIsReplacement(current)) return;
    IMP original = NULL;
    if (YTKACEInstallInstanceHook(className, @"layoutSubviews",
                                  replacement, &original) &&
        original != NULL && !YTKACEShortsIsReplacement(original)) {
        YTKACEShortsOriginals[key] =
            [NSValue valueWithPointer:(const void *)original];
        [YTKACEShortsInstalledHooks addObject:key];
    }
}

static void YTKACEInstallShortsController(NSString *className) {
    SEL selector = @selector(viewDidLayoutSubviews);
    Class cls = NSClassFromString(className);
    if (YTKACEShortsDirectMethod(cls, selector) == NULL) return;
    NSString *key = YTKACEShortsHookKey(cls, selector);
    if ([YTKACEShortsInstalledHooks containsObject:key]) return;
    IMP current = method_getImplementation(class_getInstanceMethod(cls, selector));
    if (YTKACEShortsIsReplacement(current)) return;
    IMP original = NULL;
    if (YTKACEInstallInstanceHook(className,
                                  NSStringFromSelector(selector),
                                  (IMP)YTKACEShortsControllerLayout,
                                  &original) && original != NULL &&
        !YTKACEShortsIsReplacement(original)) {
        YTKACEShortsOriginals[key] =
            [NSValue valueWithPointer:(const void *)original];
        [YTKACEShortsInstalledHooks addObject:key];
    }
}

static const void *YTKACEShortsLoopAssociation = &YTKACEShortsLoopAssociation;

// Comments (or the description) are open over the Short.
static BOOL YTKACEShortsPanelOpen(id shorts) {
    if (!YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.AutoScrollWaitForComments")) return NO;
    UIWindow *window = [shorts isKindOfClass:UIViewController.class]
        ? ((UIViewController *)shorts).view.window : nil;
    if (window == nil) return NO;
    static Class panelClass;
    if (panelClass == Nil) panelClass = NSClassFromString(@"YTEngagementPanelView");
    if (panelClass == Nil) return NO;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:window];
    while (stack.count != 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if (view.hidden || view.alpha < 0.01) continue;
        if ([view isKindOfClass:panelClass]) {
            CGRect frame = [view convertRect:view.bounds toView:nil];
            if (CGRectGetHeight(CGRectIntersection(frame, window.bounds)) > 40.0) return YES;
            continue;
        }
        [stack addObjectsFromArray:view.subviews];
    }
    return NO;
}

static void YTKACEShortsTimeChanged(NSNotification *notification) {
    id player = notification.object;
    id shorts = YTKACEFindShortsController(player);
    if (shorts == nil) {
        return;
    }
    static CFTimeInterval lastLookup = 0.0;
    if (YTKACELatestShortsPlayerResponse == nil ||
        CACurrentMediaTime() - lastLookup > 1.0) {
        lastLookup = CACurrentMediaTime();
        id response = YTKACEShortsPlayerResponseFromObject(player) ?:
            YTKACEShortsPlayerResponseFromObject(shorts);
        if (response != nil) {
            YTKACELatestShortsPlayerResponse = response;
        }
    }
    double time = [notification.userInfo[@"time"] doubleValue];
    NSString *playingVideoID = notification.userInfo[@"videoID"];
    if (playingVideoID.length == 11 && isfinite(time) && time >= 0.0) {
        for (UIView *host in YTKACEShortsRegularHosts.allObjects) {
            // One matching playback update is enough. Layout still controls
            // visibility so an incoming card cannot show the button mid-swipe.
            NSString *confirmedID = [YTKACEShortsRegularVideoID(host) isEqualToString:playingVideoID]
                ? playingVideoID : nil;
            objc_setAssociatedObject(host, YTKACEShortsRegularPlaybackAssociation,
                                     confirmedID, OBJC_ASSOCIATION_COPY_NONATOMIC);
            YTKACEConfigureShortsRegularButton(host);
        }
    }
    double duration = YTKACEShortsDouble(player, @[
        @"currentVideoTotalMediaTime",
        @"currentVideoTotalTime",
        @"currentVideoDuration",
        @"totalMediaTime"
    ]);
    YTKACELastShortsTime = time;
    YTKACELastShortsDuration = duration;
    YTKACEUpdateShortsProgress();

    if (YTKACEShortsLimitReached()) {
        return;
    }
    if (!YTKACEFeatureEnabled(@"autoSkipShorts") && YTKACEFeatureEnabled(@"YTKACE.Preference.Shorts.LoopDisabled") &&
        duration > 1.0) {
        if (time < duration * 0.5) {
            objc_setAssociatedObject(shorts, YTKACEShortsLoopAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else if (time >= duration - 0.3 &&
                   ![objc_getAssociatedObject(shorts, YTKACEShortsLoopAssociation) boolValue]) {
            objc_setAssociatedObject(shorts, YTKACEShortsLoopAssociation, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            SEL pause = NSSelectorFromString(@"pause");
            if ([player respondsToSelector:pause]) ((void (*)(id, SEL))objc_msgSend)(player, pause);
        }
        return;
    }
    if (!YTKACEFeatureEnabled(@"autoSkipShorts") || duration <= 1.0) {
        return;
    }
    const double previous =
        [objc_getAssociatedObject(shorts, YTKACEShortsLastTimeAssociation) doubleValue];
    objc_setAssociatedObject(shorts, YTKACEShortsLastTimeAssociation, @(time),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Wait for the real end: either the last frames, or the jump back to the
    // start when the Short loops.
    const BOOL ended = time >= duration - 0.08 ||
        (previous >= duration - 1.0 && time < 1.0);
    if (!ended) {
        if (time < duration * 0.5 && time >= 1.0) {
            objc_setAssociatedObject(shorts, YTKACEShortsSkipAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if ([objc_getAssociatedObject(shorts, YTKACEShortsSkipAssociation) boolValue]) {
        return;
    }
    // Hold off while comments are open; the next loop end tries again.
    if (YTKACEShortsPanelOpen(shorts)) return;
    objc_setAssociatedObject(shorts, YTKACEShortsSkipAssociation, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    id delayValue = YTKACEPreferenceObject(@"YTKACE.Preference.Shorts.AutoScrollDelay");
    const double delay = [delayValue respondsToSelector:@selector(doubleValue)]
        ? MAX(0.0, MIN([delayValue doubleValue], 5.0)) : 0.0;
    if (delay <= 0.0) {
        if (!YTKACEAdvanceShort(shorts, player)) {
            objc_setAssociatedObject(shorts, YTKACEShortsSkipAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    __weak id weakShorts = shorts;
    __weak id weakPlayer = player;
    SEL videoGetter = NSSelectorFromString(@"currentVideoID");
    id videoID = [player respondsToSelector:videoGetter]
        ? ((id (*)(id, SEL))objc_msgSend)(player, videoGetter) : nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id strongShorts = weakShorts;
        id strongPlayer = weakPlayer;
        if (strongShorts == nil || strongPlayer == nil ||
            !YTKACEFeatureEnabled(@"autoSkipShorts")) {
            return;
        }
        // Skip if the user already moved to another Short.
        id nowID = [strongPlayer respondsToSelector:videoGetter]
            ? ((id (*)(id, SEL))objc_msgSend)(strongPlayer, videoGetter) : nil;
        if (videoID != nil && ![videoID isEqual:nowID]) return;
        if (YTKACEShortsPanelOpen(strongShorts)) {
            objc_setAssociatedObject(strongShorts, YTKACEShortsSkipAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        if (!YTKACEAdvanceShort(strongShorts, strongPlayer)) {
            objc_setAssociatedObject(strongShorts, YTKACEShortsSkipAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    });
}

void YTKACEInstallShortsHooks(void) {
    YTKACEEnsureElementIconNames();
    if (YTKACEReelViews == nil) {
        YTKACEReelViews = [NSHashTable weakObjectsHashTable];
        YTKACEShortsRegularHosts = [NSHashTable weakObjectsHashTable];
        YTKACEShortsOriginals = [NSMutableDictionary dictionary];
        YTKACEShortsInstalledHooks = [NSMutableSet set];
        [NSNotificationCenter.defaultCenter
            addObserverForName:@"YTKACEPlaybackTimeDidChange"
            object:nil
            queue:NSOperationQueue.mainQueue
            usingBlock:^(NSNotification *notification) {
                YTKACEShortsTimeChanged(notification);
            }];
    }
    for (NSString *className in @[
        @"YTReelContentView",
        @"YTReelPlayerView",
        @"YTShortsPlayerView",
        @"YTShortsPlayerViewControllerView",
        @"YTShortsPlayerViewSwift"
    ]) {
        YTKACEInstallShortsLayout(className, (IMP)YTKACEReelLayout);
    }
    YTKACEInstallInstanceHook(@"YTReelElementAsyncComponentView", @"layoutSubviews",
                              (IMP)YTKACEReelElementLayout, &OriginalReelElementLayout);
    YTKACEInstallShortsLayout(@"YTReelWatchPlaybackOverlayView",
                              (IMP)YTKACEReelOverlayLayout);
    for (NSString *className in @[
        @"YTAppReelWatchRootViewController",
        @"YTReelWatchRootViewController",
        @"YTReelContainerViewController",
        @"YTReelPlaybackViewController",
        @"YTReelPlayerViewController",
        @"YTShortsPlayerViewController"
    ]) {
        YTKACEInstallShortsController(className);
    }
    for (NSString *className in @[
        @"YTReelPausedStateCarouselView",
        @"YTReelPlayerPausedStateView"
    ]) {
        YTKACEInstallShortsLayout(className, (IMP)YTKACEPausedLayout);
    }
    for (NSString *className in @[
        @"YTReelInteractiveStickerView",
        @"YTShortsStickersView",
        @"YTShortsStickersViewSwift"
    ]) {
        YTKACEInstallShortsLayout(className,
                                  (IMP)YTKACEInteractiveStickerLayout);
    }
}
