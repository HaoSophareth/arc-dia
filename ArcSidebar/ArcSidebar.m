#import "StdPatch/StdPatch.h"
#import <objc/runtime.h>

// Arc Sidebar: with Hide Toolbar on, puts back / forward / reload, the address and an extensions button
// in a row under the sidebar header, like Arc. The real toolbar stays (hidden) and does the actual work.

extern DPPatch DPArcSidebar;
static void DPTidyHeader(NSView *header, BOOL tidy);
static void DPApplyCorners(void);
static const CGFloat DPSideInset = 4, DPRowHeight = 46, DPRowInset = 10, DPPillHeight = 36;
static NSHashTable<NSView *> *DPRoots;
static NSHashTable *DPShiftedClasses;
static NSMapTable<NSWindow *, id> *DPBrowsers;
static char DPRowKey, DPChildKey, DPRootKey, DPNavKey, DPWeHidKey;

#pragma mark - Talking to Dia

// The pane the user is in: the one holding the first responder, else the first one in the window.
static NSView *DPActivePane(NSWindow *window) {
    NSArray<NSView *> *panes = [DPFindViews(DPDiaContentPane) filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(NSView *pane, id bindings) { return pane.window == window && !pane.hiddenOrHasHiddenAncestor; }]];
    id responder = window.firstResponder;
    for (NSView *pane in panes)
        if ([responder isKindOfClass:NSView.class] && [(NSView *)responder isDescendantOf:pane]) return pane;
    return panes.firstObject;
}

static NSView *DPToolbarControl(NSWindow *window, NSString *label) {
    NSView *bar = DPSubview(DPActivePane(window), DPDiaToolbar);
    return DPFindView(bar, ^BOOL(NSView *view) { return DPHasLabel(view, label); });
}

static NSString *DPAddressText(NSWindow *window) {
    NSView *bar = DPSubview(DPActivePane(window), DPDiaToolbar);
    NSView *text = DPFindView(bar, ^BOOL(NSView *view) { return DPIsKind(view, "NavigationBar.TextView") || [NSStringFromClass(view.class) hasSuffix:@"NavigationBar.TextView"]; });
    if (!text) text = DPFindView(bar, ^BOOL(NSView *view) { return [NSStringFromClass(view.class) isEqualToString:@"NavigationBar.TextView"]; });
    id value = text.accessibilityValue;
    if ([value isKindOfClass:NSAttributedString.class]) value = [value string];
    if (![value isKindOfClass:NSString.class]) return @"";
    NSRange slash = [value rangeOfString:@" / "];  // Dia shows "host / page title"; Arc shows just the host.
    return slash.location == NSNotFound ? value : [value substringToIndex:slash.location];
}

static NSMenuItem *DPMenuItemWithKey(NSMenu *menu, NSString *key, NSEventModifierFlags mods) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.hasSubmenu) {
            NSMenuItem *found = DPMenuItemWithKey(item.submenu, key, mods);
            if (found) return found;
        } else if ([item.keyEquivalent isEqualToString:key] && (item.keyEquivalentModifierMask & NSEventModifierFlagDeviceIndependentFlagsMask) == mods) {
            return item;
        }
    }
    return nil;
}

static BOOL DPPerformMenuKey(NSString *key, NSEventModifierFlags mods) {
    NSMenuItem *item = DPMenuItemWithKey(NSApp.mainMenu, key, mods);
    if (!item || !item.menu) return NO;
    [item.menu update];
    NSInteger index = [item.menu indexOfItem:item];
    if (index < 0 || !item.isEnabled) return NO;
    [item.menu performActionForItemAtIndex:index];
    return YES;
}

static void DPClickToolbar(NSWindow *window, NSString *label, NSString *key) {
    [window makeKeyWindow];
    if (DPPerformMenuKey(key, NSEventModifierFlagCommand)) return;
    NSView *control = DPToolbarControl(window, label);
    if ([control isKindOfClass:NSControl.class]) [(NSControl *)control performClick:nil];
}

static void DPFocusAddress(NSWindow *window) {
    [window makeKeyWindow];
    if (DPPerformMenuKey(@"l", NSEventModifierFlagCommand)) return;
    NSView *bar = DPSubview(DPActivePane(window), DPDiaToolbar);
    NSView *text = DPFindView(bar, ^BOOL(NSView *view) { return [NSStringFromClass(view.class) isEqualToString:@"NavigationBar.TextView"]; });
    if (text) [window makeFirstResponder:text];
}

static NSMenuItem *DPMenuItemWithTitlePrefix(NSMenu *menu, NSString *prefix) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title hasPrefix:prefix] && item.action) return item;
        NSMenuItem *found = item.submenu ? DPMenuItemWithTitlePrefix(item.submenu, prefix) : nil;
        if (found) return found;
    }
    return nil;
}

static void DPOpenInDia(NSString *address) {
    NSURL *url = [NSURL URLWithString:address];
    if (!url) return;
    [NSWorkspace.sharedWorkspace openURLs:@[url] withApplicationAtURL:NSBundle.mainBundle.bundleURL
                            configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
}

static NSString *DPExtensionName(id info) {
    id name = DPValueForKey(info, @"name");
    return [name isKindOfClass:NSString.class] ? name : @"";
}

static NSMenu *DPExtensionsMenu(NSWindow *window) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Extensions"];
    id browser = [DPBrowsers objectForKey:window];
    id context = [browser respondsToSelector:@selector(context)] ? [browser performSelector:@selector(context)] : nil;
    id extensions = [context respondsToSelector:@selector(extensions)] ? [context performSelector:@selector(extensions)] : nil;
    id raw = [extensions respondsToSelector:@selector(listExtensions)] ? [extensions performSelector:@selector(listExtensions)] : nil;
    NSArray *all = [raw isKindOfClass:NSArray.class] ? [raw sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        return [DPExtensionName(a) localizedCaseInsensitiveCompare:DPExtensionName(b)];
    }] : @[];
    for (id info in all) {
        if (![DPValueForKey(info, @"enabled") boolValue] || ![DPValueForKey(info, @"hasAction") boolValue]) continue;
        NSString *extensionID = DPValueForKey(info, @"id"), *name = DPExtensionName(info);
        NSMenuItem *item = DPMenuItem(name, ^{
            if (extensionID && [browser respondsToSelector:@selector(executeExtensionAction:)])
                [browser performSelector:@selector(executeExtensionAction:) withObject:extensionID];
        });
        NSView *pinned = DPFindView(window.contentView.superview, ^BOOL(NSView *view) {
            return DPIsKind(view, DPDiaPinnedExtension) && [view.accessibilityLabel isEqualToString:name];
        });
        NSImage *icon = ((NSImageView *)DPFindView(pinned, ^BOOL(NSView *view) { return [view isKindOfClass:NSImageView.class]; })).image;
        id rawIcon = DPValueForKey(info, @"icon");
        icon = [icon ?: ([rawIcon isKindOfClass:NSImage.class] ? rawIcon : nil) ?: [NSImage imageWithSystemSymbolName:@"puzzlepiece.extension" accessibilityDescription:nil] copy];
        icon.size = NSMakeSize(16, 16);
        item.image = icon;
        [menu addItem:item];
    }
    if (!menu.numberOfItems) [menu addItemWithTitle:@"No Extensions" action:nil keyEquivalent:@""];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *manage = DPMenuItem(@"Manage Extensions…", ^{
        [window makeKeyWindow];
        NSMenuItem *dia = DPMenuItemWithTitlePrefix(NSApp.mainMenu, @"Manage Extensions");
        NSInteger index = dia ? [dia.menu indexOfItem:dia] : -1;
        if (index >= 0) [dia.menu performActionForItemAtIndex:index];
        else DPOpenInDia(@"chrome://extensions");
    });
    manage.image = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil];
    [menu addItem:manage];
    NSMenuItem *store = DPMenuItem(@"Get More Extensions…", ^{ DPOpenInDia(@"https://chromewebstore.google.com"); });
    store.image = [NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:nil];
    [menu addItem:store];
    return menu;
}

static void DPBrowser_setWindow(id self, SEL _cmd, NSWindow *window) {
    DPCallOriginal(DPBrowser_setWindow, self, window);
    if (window) [DPBrowsers setObject:self forKey:window];
}

#pragma mark - The row

@interface DPArcButton : NSButton
@end
@implementation DPArcButton
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
@end

@interface DPArcPill : NSView
@property (nonatomic, strong) NSTextField *label;
@property (nonatomic, copy) void (^onClick)(void);
@property (nonatomic) BOOL hovered;
@property (nonatomic) CGFloat labelInset;
@end
@implementation DPArcPill
- (instancetype)init {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 8;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    _label = [NSTextField labelWithString:@""];
    _label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    _label.lineBreakMode = NSLineBreakByTruncatingTail;
    _label.cell.usesSingleLineMode = YES;
    [self addSubview:_label];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)mouseDown:(NSEvent *)event { if (self.onClick) self.onClick(); }
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    return [hit isKindOfClass:NSButton.class] ? hit : (hit ? self : nil);
}
- (void)resetCursorRects { [self addCursorRect:self.bounds cursor:NSCursor.IBeamCursor]; }
- (void)updateTrackingAreas {
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                       options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                         owner:self userInfo:nil]];
    [super updateTrackingAreas];
}
- (void)mouseEntered:(NSEvent *)event { self.hovered = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovered = NO; self.needsDisplay = YES; }
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:self.hovered ? 0.12 : 0.07].CGColor;
    }];
}
- (void)layout {
    [super layout];
    CGFloat h = ceil(self.label.fittingSize.height);
    self.label.frame = NSMakeRect(12, round((NSHeight(self.bounds) - h) / 2), MAX(0, NSWidth(self.bounds) - 12 - MAX(10, self.labelInset)), h);
}
@end

static DPArcButton *DPMakeButton(NSString *symbol, NSString *label, id target, SEL action, CGFloat size) {
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightSemibold];
    NSImage *image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label] imageWithSymbolConfiguration:config];
    DPArcButton *button = [DPArcButton buttonWithImage:image target:target action:action];
    button.bordered = NO;
    button.toolTip = label;
    button.contentTintColor = NSColor.secondaryLabelColor;
    return button;
}

// Back / forward / reload, on the header's row at the right, as in Arc.
@interface DPArcNav : NSView
@property (nonatomic, strong) DPArcButton *back, *forward, *reload;
@end
@implementation DPArcNav
- (instancetype)init {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    _back = DPMakeButton(@"arrow.left", @"Back", self, @selector(goBack:), 14);
    _forward = DPMakeButton(@"arrow.right", @"Forward", self, @selector(goForward:), 14);
    _reload = DPMakeButton(@"arrow.clockwise", @"Reload", self, @selector(doReload:), 14);
    for (NSView *view in @[_back, _forward, _reload]) [self addSubview:view];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)layout {
    [super layout];
    CGFloat b = NSHeight(self.bounds), x = 0;
    for (NSButton *button in @[self.back, self.forward, self.reload]) { button.frame = NSMakeRect(x, 0, b, b); x += b; }
}
- (void)refresh {
    if (!self.window) return;
    NSControl *back = (NSControl *)DPToolbarControl(self.window, @"Go back");
    NSControl *forward = (NSControl *)DPToolbarControl(self.window, @"Go forward");
    self.back.enabled = ![back isKindOfClass:NSControl.class] || back.isEnabled;
    self.forward.enabled = ![forward isKindOfClass:NSControl.class] || forward.isEnabled;
}
- (void)goBack:(id)sender { DPClickToolbar(self.window, @"Go back", @"["); }
- (void)goForward:(id)sender { DPClickToolbar(self.window, @"Go forward", @"]"); }
- (void)doReload:(id)sender { DPClickToolbar(self.window, @"Reload this page", @"r"); }
@end

// Arc opens the address editor where the address is: when the command bar opens from the pill, pin it to the pill's
// top-left instead of the middle of the window. ⌘T and New still open it in the middle.
static __weak NSView *DPClickedPill, *DPAnchoredOverlay;
static CFTimeInterval DPPillClickedAt;

static void DPNotePillClick(NSView *pill) {
    DPClickedPill = pill;
    DPPillClickedAt = CACurrentMediaTime();
    DPAnchoredOverlay = nil;
}

static NSRect DPOverlay_frameForPanelSize(NSView *self, SEL _cmd, NSSize size) {
    NSRect frame = DPCallOriginal(DPOverlay_frameForPanelSize, self, size);
    if (!DPArcSidebar.on) return frame;
    NSView *pill = DPClickedPill;
    if (self != DPAnchoredOverlay) {
        BOOL fresh = CACurrentMediaTime() - DPPillClickedAt < 1.5;
        if (!fresh || !pill || pill.window != self.window || !self.superview) return frame;
        DPAnchoredOverlay = self;
    }
    if (!pill || pill.window != self.window || pill.hiddenOrHasHiddenAncestor) return frame;
    NSRect r = [self convertRect:pill.bounds fromView:pill];
    CGFloat x = NSMinX(r) - 6;
    CGFloat y = self.isFlipped ? NSMinY(r) - 6 : NSMaxY(r) + 6 - size.height;
    NSRect inside = NSInsetRect(self.bounds, 8, 8);
    x = MAX(MIN(x, NSMaxX(inside) - size.width), NSMinX(inside));
    y = MAX(MIN(y, NSMaxY(inside) - size.height), NSMinY(inside));
    return NSMakeRect(round(x), round(y), size.width, size.height);
}

static void DPOverlay_viewDidMoveToSuperview(NSView *self, SEL _cmd) {
    DPCallOriginal(DPOverlay_viewDidMoveToSuperview, self);
    if (!self.superview && self == DPAnchoredOverlay) DPAnchoredOverlay = nil;
    // Keep the address panel above the sidebar, which is raised over full screen videos.
    if (self.superview) { self.wantsLayer = YES; self.layer.zPosition = 2000; }
}

// The address pill under the header, with copy link and extensions inside it.
@interface DPArcRow : NSView
@property (nonatomic, strong) DPArcButton *linkButton, *extensions;
@property (nonatomic, strong) DPArcPill *pill;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, weak) DPArcNav *nav;
@end

@implementation DPArcRow
- (instancetype)init {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    _pill = [DPArcPill new];
    __weak DPArcRow *weakSelf = self;
    _pill.onClick = ^{
        if (!weakSelf.window) return;
        DPNotePillClick(weakSelf.pill);
        DPFocusAddress(weakSelf.window);
    };
    _linkButton = DPMakeButton(@"link", @"Copy link", self, @selector(copyLink:), 12);
    _extensions = DPMakeButton(@"puzzlepiece.extension", @"Extensions", self, @selector(showExtensions:), 12);
    [self addSubview:_pill];
    [_pill addSubview:_linkButton];
    [_pill addSubview:_extensions];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self.timer invalidate];
    self.timer = nil;
    if (!self.window) return;
    __weak DPArcRow *weakSelf = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *timer) { [weakSelf refresh]; }];
    [self refresh];
}
- (void)refresh {
    if (!self.window) return;
    NSString *address = DPAddressText(self.window);
    NSString *shown = address.length ? address : @"Search or enter address";
    if (![self.pill.label.stringValue isEqualToString:shown]) self.pill.label.stringValue = shown;
    self.pill.label.textColor = address.length ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor;
    [self.nav refresh];
    NSView *header = self.nav.superview;
    if (header && DPArcSidebar.on) DPTidyHeader(header, YES);
    if (DPArcSidebar.on) DPApplyCorners();
}
- (void)layout {
    [super layout];
    self.pill.frame = NSMakeRect(0, 0, NSWidth(self.bounds), DPPillHeight);
    CGFloat h = DPPillHeight, w = NSWidth(self.bounds), b = 26;
    self.extensions.frame = NSMakeRect(w - b - 5, round((h - b) / 2), b, b);
    self.linkButton.frame = NSMakeRect(w - 2 * b - 5, round((h - b) / 2), b, b);
    self.pill.labelInset = 2 * b + 10;
    self.pill.needsLayout = YES;
}
- (void)copyLink:(id)sender {
    if (DPPerformMenuKey(@"c", NSEventModifierFlagCommand | NSEventModifierFlagShift)) return;
    NSString *address = DPAddressText(self.window);
    if (!address.length) return;
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:address forType:NSPasteboardTypeString];
}
- (void)showExtensions:(id)sender {
    [DPExtensionsMenu(self.window) popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(self.extensions.bounds) + 4) inView:self.extensions];
}
@end

// Arc's top row has only the window buttons, the sidebar toggle and back / forward / reload: hide Dia's profile switcher,
// recent tabs and downloads there. Only views we hid are shown again when the tweak goes off.
static BOOL DPIsHeaderClutter(NSView *view) {
    return DPIsKind(view, "_TtC10TabSidebarP33_A5F3A8A897E2A4EF3CD6E432ADFF7F2727ProfileIndicatorWrapperView")
        || [NSStringFromClass(view.class) hasSuffix:@"ProfileIndicatorWrapperView"]
        || DPHasLabel(view, @"Recent tabs") || [NSStringFromClass(view.class) isEqualToString:@"TabSurface.DownloadsButtonView"];
}

static void DPTidyHeader(NSView *header, BOOL tidy) {
    NSStackView *stack = nil;
    for (NSView *sub in header.subviews) if ([sub isKindOfClass:NSStackView.class]) { stack = (NSStackView *)sub; break; }
    for (NSView *view in stack.arrangedSubviews) {
        if (!DPIsHeaderClutter(view)) continue;
        if (tidy && !view.hidden) { DPSet(view, &DPWeHidKey, @YES); view.hidden = YES; }
        else if (!tidy && DPGet(view, &DPWeHidKey)) { DPSet(view, &DPWeHidKey, nil); view.hidden = NO; }
    }
}

static BOOL DPIsSidebarHeader(NSView *header) { return DPIsKind(header.superview, DPDiaSidebarContainerRoot); }

static void DPHeader_layout(NSView *self, SEL _cmd) {
    if (DPIsSidebarHeader(self)) DPTidyHeader(self, DPArcSidebar.on);
    DPCallOriginal(DPHeader_layout, self);
}

// With the sidebar closed Dia puts the window buttons and sidebar toggle over the page's top left corner; Arc shows nothing.
static BOOL DPSidebarOpen(NSWindow *window) {
    for (NSView *root in DPFindViews(DPDiaSidebarContainerRoot))
        if (root.window == window && !root.hiddenOrHasHiddenAncestor && NSMaxX([root convertRect:root.bounds toView:nil]) > 1) return YES;
    return NO;
}

static BOOL DPHideCorner(NSView *corner) { return DPArcSidebar.on && corner.window && !DPSidebarOpen(corner.window); }

static NSView *DPCorner_hitTest(NSView *self, SEL _cmd, NSPoint point) {
    return DPHideCorner(self) ? nil : DPCallOriginal(DPCorner_hitTest, self, point);
}
static void DPApplyCorners(void) {
    for (NSView *corner in DPFindAllViews(DPDiaSidebarCorner)) {
        BOOL hide = DPHideCorner(corner);
        if (hide && !corner.hidden) { DPSet(corner, &DPWeHidKey, @YES); corner.hidden = YES; }
        else if (!hide && DPGet(corner, &DPWeHidKey)) { DPSet(corner, &DPWeHidKey, nil); corner.hidden = NO; }
    }
}

// The sidebar sliding in or out moves or hides its root view: follow it at once rather than on the next refresh.
// In full screen Dia slides the sidebar out when the pointer reaches the top of the screen (where the menu bar drops
// down). Arc only does that at the left edge: keep it hidden until the pointer gets there, or until Dia closes it.
static __weak NSView *DPHeldSidebar;
static NSTimer *DPHoldTimer;

static NSView *DPFloatingOf(NSView *root) {
    for (NSView *v = root.superview; v; v = v.superview) if (DPIsKind(v, DPDiaFloatingSidebar)) return v;
    return nil;
}

static void DPReleaseSidebar(void) {
    NSView *held = DPHeldSidebar;
    DPHeldSidebar = nil;
    if (held && DPGet(held, &DPWeHidKey)) { DPSet(held, &DPWeHidKey, nil); held.hidden = NO; }
    [DPHoldTimer invalidate];
    DPHoldTimer = nil;
}

// Where the pointer last touched a screen edge. Dia opens the sidebar a beat after the pointer reaches the left edge,
// by which time the pointer may have moved right, so judge by where it has been, not only where it is now.
static CFAbsoluteTime DPLastLeftEdge, DPLastTopEdge;
static BOOL DPHidingOurselves;
static NSTimer *DPEdgeTimer;

static void DPTrackEdges(void) {
    NSPoint mouse = NSEvent.mouseLocation;
    for (NSScreen *screen in NSScreen.screens) {
        NSRect f = screen.frame;
        if (!NSPointInRect(mouse, NSInsetRect(f, -1, -1))) continue;
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (mouse.x - NSMinX(f) < 3) { DPLastLeftEdge = now; }
        if (NSMaxY(f) - mouse.y < 3) DPLastTopEdge = now;
        return;
    }
}

static void DPCheckTopReveal(NSView *floating) {
    NSWindow *window = floating.window;
    if (!DPArcSidebar.on || !floating || !(window.styleMask & NSWindowStyleMaskFullScreen)) return;
    NSPoint mouse = NSEvent.mouseLocation;
    if (mouse.x - NSMinX(window.screen.frame) < 40) return;  // At the left edge: that's how it should open.
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - DPLastLeftEdge < 1.0) return;  // It was just at the left edge: an Arc-style open.
    // Dia opens it as soon as the pointer enters the menu bar band at the top, before it reaches the very edge.
    BOOL atTop = NSMaxY(window.screen.frame) - mouse.y < 40;
    if (!atTop && now - DPLastTopEdge > 1.0) return;  // Not a top-of-screen reveal (shortcut, Dia itself): leave it to Dia.
    if (DPHeldSidebar && DPHeldSidebar != floating) DPReleaseSidebar();
    if (!floating.hidden) { DPSet(floating, &DPWeHidKey, @YES); DPHidingOurselves = YES; floating.hidden = YES; DPHidingOurselves = NO; }
    DPHeldSidebar = floating;
    __block BOOL wasOut = NO;
    [DPHoldTimer invalidate];
    DPHoldTimer = [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
        NSView *held = DPHeldSidebar;
        if (!held || !held.window || !DPArcSidebar.on) return DPReleaseSidebar();
        CGFloat right = NSMaxX([held convertRect:held.bounds toView:nil]);
        // Dia put it away again (it slides in from off-screen, so only count that once it was out).
        if (right > 100) wasOut = YES;
        else if (wasOut && right <= 1) return DPReleaseSidebar();
        if (NSEvent.mouseLocation.x - NSMinX(held.window.screen.frame) < 3) DPReleaseSidebar();  // Pointer reached the left edge.
    }];
}

// Dia shows the sidebar again a moment after it slides in, so keep it hidden while we hold it.
static void DPFloat_setHidden(NSView *self, SEL _cmd, BOOL hidden) {
    if (hidden && !DPHidingOurselves && self == DPHeldSidebar && DPGet(self, &DPWeHidKey)) {
        // Dia is putting it away itself: stop holding it, and don't show it again on the way out.
        DPSet(self, &DPWeHidKey, nil);
        DPReleaseSidebar();
    }
    if (!hidden && self == DPHeldSidebar) hidden = YES;
    DPCallOriginal(DPFloat_setHidden, self, hidden);
}

// In full screen a full-screen video (or any page in element full screen) is drawn above the floating sidebar, so it
// slides out behind the video and can't be seen. Put it back on top of its siblings whenever it comes out.
static void DPRaiseSidebar(NSView *floating) {
    NSView *parent = floating.superview;
    if (!parent) return;
    // Only while a video (or page) is in element full screen: Dia then lifts the page pane out of the content container
    // to sit beside the sidebar. Otherwise leave the stacking alone, or the sidebar covers the address panel.
    BOOL video = NO;
    for (NSView *v in parent.subviews) if (v != floating && DPIsKind(v, "ContentPane.ContentPaneView")) { video = YES; break; }
    floating.wantsLayer = YES;
    floating.layer.zPosition = video ? 1000 : 0;
}

// Raising it only changes what is drawn: clicks still go to the full screen page, which sits after the sidebar among
// their siblings. Let clicks over the raised sidebar fall through the page to the sidebar.
static NSView *DPPane_hitTest(NSView *self, SEL _cmd, NSPoint point) {
    for (NSView *v in self.superview.subviews) {
        if (v == self || !DPIsKind(v, DPDiaFloatingSidebar)) continue;
        if (!v.hidden && v.layer.zPosition > 0 && NSPointInRect(point, v.frame)) return nil;
    }
    return DPCallOriginal(DPPane_hitTest, self, point);
}

static void DPFloat_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    NSRect was = self.frame;
    if (NSMaxX(was) <= 1 && NSMaxX(frame) > 1 && (self.window.styleMask & NSWindowStyleMaskFullScreen)) DPRaiseSidebar(self);
    DPCallOriginal(DPFloat_setFrame, self, frame);
    if (NSMaxX(was) <= 1 && NSMaxX(frame) > 1) DPCheckTopReveal(self);
}

static void DPRoot_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    NSRect was = self.frame;
    DPCallOriginal(DPRoot_setFrame, self, frame);
    if (NSMaxX(was) <= 1 && NSMaxX(frame) > 1) DPCheckTopReveal(DPFloatingOf(self));
    if (DPArcSidebar.on || DPGet(self, &DPRootKey)) DPApplyCorners();
}
static void DPRoot_setHidden(NSView *self, SEL _cmd, BOOL hidden) {
    DPCallOriginal(DPRoot_setHidden, self, hidden);
    DPApplyCorners();
}

#pragma mark - Making room in the sidebar

static NSView *DPHeaderOf(NSView *root) {
    for (NSView *sub in root.subviews)
        if (DPIsKind(sub, DPDiaSidebarHeader)) return sub;
    return nil;
}

static BOOL DPRowShowing(NSView *root) {
    return DPArcSidebar.on && root.window && DPHeaderOf(root);
}

// Sidebar content laid out flush under the header moves down by the row's height. Hooks setFrame: like Compact Sidebar Header
// does, so there's no second layout pass; views of the hooked classes that aren't sidebar children bail out at once.
static void DPChild_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    if (DPArcSidebar.on && DPGet(self, &DPChildKey)) {
        NSView *root = self.superview;
        NSView *header = DPGet(root, &DPRootKey) ? DPHeaderOf(root) : nil;
        if (header && !header.hidden && fabs(NSMinY(frame) - NSMaxY(header.frame)) < 0.5) {
            frame.origin.y += DPRowHeight;
            frame.size.height = MAX(0, frame.size.height - DPRowHeight);
            // Dia's grid and rows sit about 6pt from the edge, the pill 10pt: inset the content so they line up, as in Arc.
            if (fabs(NSMinX(frame)) < 0.5 && fabs(NSWidth(frame) - NSWidth(root.bounds)) < 0.5) {
                frame.origin.x += DPSideInset;
                frame.size.width = MAX(0, frame.size.width - 2 * DPSideInset);
            }
        }
    }
    DPCallOriginal(DPChild_setFrame, self, frame);
}

static void DPMarkChildren(NSView *root) {
    DPSet(root, &DPRootKey, @YES);
    for (NSView *sub in root.subviews) {
        if (DPIsKind(sub, DPDiaSidebarHeader) || [sub isKindOfClass:DPArcRow.class]) continue;
        DPSet(sub, &DPChildKey, @YES);
        Class cls = sub.class;
        if ([DPShiftedClasses containsObject:cls]) continue;
        [DPShiftedClasses addObject:cls];
        DPHookClass(cls, @selector(setFrame:), (IMP)DPChild_setFrame);
    }
}

// Puts back / forward / reload at the right of the header's buttons row (window buttons, sidebar toggle).
static void DPPlaceNav(NSView *header, DPArcRow *row) {
    DPArcNav *nav = row.nav;
    if (!nav) {
        nav = [DPArcNav new];
        DPSet(header, &DPNavKey, nav);
        row.nav = nav;
    }
    if (nav.superview != header) [header addSubview:nav positioned:NSWindowAbove relativeTo:nil];
    nav.hidden = NO;
    NSView *stack = nil;
    for (NSView *sub in header.subviews) if ([sub isKindOfClass:NSStackView.class]) { stack = sub; break; }
    CGFloat b = 30, y;
    // Centre on the sidebar toggle (level with the window buttons), not on the stack, whose box is taller than its buttons.
    NSView *toggle = DPFindView(stack, ^BOOL(NSView *view) { return [view isKindOfClass:NSControl.class] && NSHeight(view.frame) > 8; });
    NSView *ref = toggle ?: stack;
    if (ref) {
        NSRect r = [header convertRect:ref.bounds fromView:ref];
        y = round(NSMidY(r) - b / 2);
    } else {
        y = round((NSHeight(header.bounds) - b) / 2);
    }
    NSRect frame = NSMakeRect(NSWidth(header.bounds) - DPRowInset - 3 * b, y, 3 * b, b);
    if (!NSEqualRects(nav.frame, frame)) nav.frame = frame;
}

static void DPPlaceRow(NSView *root) {
    DPArcRow *row = DPGet(root, &DPRowKey);
    NSView *header = DPHeaderOf(root);
    if (!DPRowShowing(root) || !header || header.hidden) {
        row.hidden = YES;
        row.nav.hidden = YES;
        return;
    }
    if (!row) {
        row = [DPArcRow new];
        DPSet(root, &DPRowKey, row);
    }
    if (row.superview != root) [root addSubview:row positioned:NSWindowAbove relativeTo:header];
    row.hidden = NO;
    CGFloat top = NSMaxY(header.frame);
    NSRect frame = root.isFlipped ? NSMakeRect(DPRowInset, top, NSWidth(root.bounds) - 2 * DPRowInset, DPRowHeight)
                                  : NSMakeRect(DPRowInset, NSMinY(header.frame) - DPRowHeight, NSWidth(root.bounds) - 2 * DPRowInset, DPRowHeight);
    if (!NSEqualRects(row.frame, frame)) row.frame = frame;
    DPPlaceNav(header, row);
    [row refresh];
}

static void DPRoot_layout(NSView *self, SEL _cmd) {
    if (!DPGet(self, &DPRootKey)) [DPRoots addObject:self];
    if (DPArcSidebar.on) DPMarkChildren(self);
    DPCallOriginal(DPRoot_layout, self);
    // Dia skips setFrame: when a frame hasn't changed, so push the shift through for any child still flush under the header.
    NSView *header = DPHeaderOf(self);
    if (DPArcSidebar.on && header && !header.hidden)
        for (NSView *sub in self.subviews)
            if (DPGet(sub, &DPChildKey) && fabs(NSMinY(sub.frame) - NSMaxY(header.frame)) < 0.5) sub.frame = sub.frame;
    DPPlaceRow(self);
}

static void DPRelayoutRoots(void) {
    for (NSView *root in DPRoots.allObjects) {
        if (DPArcSidebar.on) DPMarkChildren(root);
        for (NSView *sub in root.subviews) sub.needsLayout = YES;
        root.needsLayout = YES;
        // Re-send each child's frame so the shift is applied or undone.
        for (NSView *sub in root.subviews) {
            if (!DPGet(sub, &DPChildKey)) continue;
            NSView *header = DPHeaderOf(root);
            if (!header) continue;
            NSRect frame = sub.frame;
            CGFloat bottom = NSMaxY(header.frame);
            if (DPArcSidebar.on && fabs(NSMinY(frame) - bottom) < 0.5) sub.frame = frame;
            else if (!DPArcSidebar.on && fabs(NSMinY(frame) - bottom - DPRowHeight) < 0.5)
                sub.frame = NSMakeRect(frame.origin.x, bottom, frame.size.width, frame.size.height + DPRowHeight);
        }
        DPPlaceRow(root);
    }
}

static void DPApplyArcSidebar(DPPatch *patch) {
    for (NSView *root in DPFindAllViews(DPDiaSidebarContainerRoot)) [DPRoots addObject:root];
    for (NSView *header in DPFindAllViews(DPDiaSidebarHeader)) if (DPIsSidebarHeader(header)) { DPTidyHeader(header, patch->on); header.needsLayout = YES; }
    DPApplyCorners();
    DPRelayoutRoots();
}

static void DPInstallArcSidebar(void) {
    DPRoots = [NSHashTable weakObjectsHashTable];
    DPShiftedClasses = [NSHashTable hashTableWithOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsObjectPointerPersonality];
    DPBrowsers = [NSMapTable weakToWeakObjectsMapTable];
    DPHook(DPDiaSidebarContainerRoot, @selector(layout), (IMP)DPRoot_layout);
    DPHook(DPDiaBrowser, @selector(setWindow:), (IMP)DPBrowser_setWindow);
    DPHook(DPDiaSidebarHeader, @selector(layout), (IMP)DPHeader_layout);
    DPHook(DPDiaSidebarCorner, @selector(hitTest:), (IMP)DPCorner_hitTest);
    DPHook(DPDiaFloatingSidebar, @selector(setFrame:), (IMP)DPFloat_setFrame);
    DPHook(DPDiaFloatingSidebar, @selector(setHidden:), (IMP)DPFloat_setHidden);
    DPHook("ContentPane.ContentPaneView", @selector(hitTest:), (IMP)DPPane_hitTest);
    Class overlay = objc_getClass("DPCommandBarOverlay");
    if (overlay) {
        DPHookClass(overlay, @selector(frameForPanelSize:), (IMP)DPOverlay_frameForPanelSize);
        DPHookClass(overlay, @selector(viewDidMoveToSuperview), (IMP)DPOverlay_viewDidMoveToSuperview);
    }
    DPHook(DPDiaSidebarContainerRoot, @selector(setFrame:), (IMP)DPRoot_setFrame);
    DPHook(DPDiaSidebarContainerRoot, @selector(setHidden:), (IMP)DPRoot_setHidden);
    DPOnLaunch(^{ DPApplyCorners(); });
    // Local tweaks can load after launch has finished, when DPOnLaunch never fires: start the edge tracker directly.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (DPEdgeTimer) return;
        DPEdgeTimer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) { DPTrackEdges(); }];
        [NSRunLoop.mainRunLoop addTimer:DPEdgeTimer forMode:NSRunLoopCommonModes];
    });
}

DP_PATCH(DPArcSidebar) {
    .key = @"arcSidebar",
    .defaultOn = YES,
    .title = @"Arc-Style Sidebar Controls",
    .detail = @"Put back, forward, reload, the address and extensions at the top of the sidebar, like Arc. Pairs with Hide Toolbar.",
    .symbol = @"sidebar.left",
    .tint = @"systemIndigoColor",
    .section = @"Toolbar",
    .requires = @"hideToolbar",
    .classes = DPClasses(DPDiaSidebarContainerRoot, DPDiaSidebarHeader),
    .install = DPInstallArcSidebar,
    .apply = DPApplyArcSidebar,
};
