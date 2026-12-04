#import <UIKit/UIKit.h>

// Adds the hold-to-open-a-link gesture to the top bar's search button (once).
void YTKACEAttachOpenLink(UIView *searchButton);
void YTKACEUpdateHomeOpenLinkMenu(UIView *tabItem, BOOL isHome);
BOOL YTKACEOpenRegularVideo(NSString *videoID, UIView *view);
