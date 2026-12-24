#import "StdPatch/StdPatch.h"
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>

// With Hide Toolbar on, a link Peek loses its Close / Open as tab / Split buttons, because Dia puts them in the Peek's
// URL bar. This puts round buttons beside the Peek card, like Arc, that press the hidden ones, dims the page behind
// the Peek, and keeps each Split View pane's own slim URL bar, as Arc does.

extern DPPatch DPArcPeekButtons;
static char DPPeekButtonsKey, DPPeekDimKey;

static NSView *DPPeekBarButton(NSView *card, NSString *label) {
    NSView *bar = DPFindView(card, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaToolbar); });
    return DPFindView(bar, ^BOOL(NSView *view) { return DPHasLabel(view, label) && ![view isKindOfClass:NSImageView.class]; });
}

// Dia's controls are not all NSButtons, so send their action if they have one, else click them.
static void DPPress(NSView *control) {
    if (!control || !control.window) return;
    if ([control respondsToSelector:@selector(accessibilityPerformPress)] && [control accessibilityPerformPress]) return;
    if ([control isKindOfClass:NSControl.class]) {
        NSControl *c = (NSControl *)control;
        if (c.action && [NSApp sendAction:c.action to:c.target from:c]) return;
    }
    NSPoint p = [control convertPoint:NSMakePoint(NSMidX(control.bounds), NSMidY(control.bounds)) toView:nil];
    NSInteger win = control.window.windowNumber;
    NSEvent *down = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:p modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                   windowNumber:win context:nil eventNumber:0 clickCount:1 pressure:1];
    NSEvent *up = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:p modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                 windowNumber:win context:nil eventNumber:0 clickCount:1 pressure:0];
    [control mouseDown:down];
    [control mouseUp:up];
}

@interface DPPeekRoundButton : NSButton
@property (nonatomic, assign) BOOL hovering;
@end
@implementation DPPeekRoundButton
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)updateTrackingAreas {
    for (NSTrackingArea *area in self.trackingAreas.copy) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];
    [super updateTrackingAreas];
}
- (void)mouseEntered:(NSEvent *)event { self.hovering = YES; [self updateLayer]; }
- (void)mouseExited:(NSEvent *)event { self.hovering = NO; [self updateLayer]; }
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    self.layer.cornerRadius = NSHeight(self.bounds) / 2;
    self.layer.backgroundColor = [NSColor colorWithCalibratedRed:0.05 green:0.06 blue:0.16 alpha:self.hovering ? 1 : 0.9].CGColor;
    self.layer.shadowOpacity = 0.25;
    self.layer.shadowRadius = 6;
    self.layer.shadowOffset = CGSizeMake(0, -2);
}
@end

// Arc dims the page behind a Peek so the card stands apart. Clicks go through to Dia, which closes the Peek.
@interface DPPeekDim : NSView
@end
@implementation DPPeekDim
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer { self.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:0.4].CGColor; }
@end

@interface DPPeekButtons : NSView
@property (nonatomic, weak) NSView *card;
@end
@implementation DPPeekButtons
- (instancetype)init {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 36, 36 * 3 + 2 * 10)])) return nil;
    NSArray *specs = @[ @[ @"xmark", @"Close Peek", @"closePeek:" ],
                        @[ @"arrow.up.left.and.arrow.down.right", @"Open as a tab", @"openTab:" ],
                        @[ @"rectangle.split.2x1", @"Open in Split View", @"openSplit:" ] ];
    for (NSUInteger i = 0; i < specs.count; i++) {
        DPPeekRoundButton *b = [[DPPeekRoundButton alloc] initWithFrame:NSMakeRect(0, i * 46, 36, 36)];
        b.wantsLayer = YES;
        b.bordered = NO;
        b.title = @"";
        NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightSemibold];
        b.image = [[NSImage imageWithSystemSymbolName:specs[i][0] accessibilityDescription:specs[i][1]] imageWithSymbolConfiguration:config];
        b.contentTintColor = NSColor.whiteColor;
        b.toolTip = specs[i][1];
        b.target = self;
        b.action = NSSelectorFromString(specs[i][2]);
        [self addSubview:b];
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)closePeek:(id)sender { DPPress(DPPeekBarButton(self.card, @"Close")); }
- (void)openTab:(id)sender { DPPress(DPPeekBarButton(self.card, @"Expand into new tab")); }
- (void)openSplit:(id)sender { DPPress(DPPeekBarButton(self.card, @"Expand into Split View")); }
@end

// The card is the host's visible child that holds a content pane; skip Peeks where Dia already shows its own side buttons.
static void DPPlacePeekButtons(NSView *host) {
    DPPeekButtons *buttons = DPGet(host, &DPPeekButtonsKey);
    NSView *card = nil;
    (void)0;
    for (NSView *sub in host.subviews)
        if (sub != buttons && ![sub isKindOfClass:DPPeekDim.class] && !sub.hidden && DPFindView(sub, ^BOOL(NSView *v) { return DPIsKind(v, DPDiaContentPane); })) { card = sub; break; }
    NSView *close = card ? DPPeekBarButton(card, @"Close") : nil;
    NSView *bar = close ? DPFindView(card, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaToolbar); }) : nil;
    BOOL show = DPArcPeekButtons.on && close && !close.hidden && bar.alphaValue < 0.5;
    DPPeekDim *dim = DPGet(host, &DPPeekDimKey);
    BOOL dimIt = DPArcPeekButtons.on && card && !host.hiddenOrHasHiddenAncestor;
    if (dimIt && !dim) {
        dim = [[DPPeekDim alloc] initWithFrame:host.bounds];
        dim.wantsLayer = YES;
        dim.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:0.4].CGColor;
        dim.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        DPSet(host, &DPPeekDimKey, dim);
    }
    if (dimIt) {
        if (dim.superview != host) { [host addSubview:dim positioned:NSWindowBelow relativeTo:card]; dim.alphaValue = 0; }
        else if ([host.subviews indexOfObject:dim] > [host.subviews indexOfObject:card]) [host addSubview:dim positioned:NSWindowBelow relativeTo:card];
        if (!NSEqualRects(dim.frame, host.bounds)) dim.frame = host.bounds;
        if (dim.hidden || dim.alphaValue < 1) { dim.hidden = NO; [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) { ctx.duration = 0.2; dim.animator.alphaValue = 1; }]; }
    } else if (dim && !dim.hidden) { dim.hidden = YES; dim.alphaValue = 0; }
    if (!show) { buttons.hidden = YES; return; }
    if (!buttons) {
        buttons = [DPPeekButtons new];
        DPSet(host, &DPPeekButtonsKey, buttons);
    }
    buttons.card = card;
    if (buttons.superview != host) [host addSubview:buttons positioned:NSWindowAbove relativeTo:nil];
    buttons.hidden = NO;
    NSRect c = card.frame;
    CGFloat x = MIN(NSMaxX(c) + 14, NSWidth(host.bounds) - NSWidth(buttons.frame) - 8);
    CGFloat y = host.isFlipped ? NSMinY(c) + 8 : NSMaxY(c) - 8 - NSHeight(buttons.frame);
    NSRect frame = NSMakeRect(x, y, NSWidth(buttons.frame), NSHeight(buttons.frame));
    if (!NSEqualRects(buttons.frame, frame)) buttons.frame = frame;
}

static void DPPeekHost_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPeekHost_layout, self);
    DPPlacePeekButtons(self);
}

// The host may treat clicks beside the card as "close Peek", so let our buttons answer first.
static NSView *DPPeekHost_hitTest(NSView *self, SEL _cmd, NSPoint point) {
    DPPeekButtons *buttons = DPGet(self, &DPPeekButtonsKey);
    if (buttons && !buttons.hidden && buttons.superview == self) {
        NSView *hit = [buttons hitTest:[self convertPoint:point fromView:self.superview]];
        if (hit && hit != buttons) return hit;
    }
    return DPCallOriginal(DPPeekHost_hitTest, self, point);
}

static BOOL DPInPeek(NSView *pane) {
    for (NSView *v = pane.superview; v; v = v.superview) if (DPIsKind(v, DPPeekHostViewName())) return YES;
    return NO;
}

// Like Arc, each Split View pane keeps its own slim URL bar: tell Hide Toolbar to keep split panes' bars in place.
static BOOL DPPaneInSplit(NSView *pane) {
    if (!pane.window || pane.hiddenOrHasHiddenAncestor || DPInPeek(pane)) return NO;
    NSUInteger count = 0;
    for (NSView *other in DPFindViews(DPDiaContentPane))
        if (other.window == pane.window && !other.hiddenOrHasHiddenAncestor && !DPInPeek(other)) count++;
    return count > 1;
}

static void DPHover_updateForBar(id self, SEL _cmd, NSView *bar, NSView *bookmarks) {
    DPCallOriginal(DPHover_updateForBar, self, bar, bookmarks);
    NSView *pane = [self valueForKey:@"pane"];
    if (DPArcPeekButtons.on && DPPaneInSplit(pane) && ![[self valueForKey:@"inPlace"] boolValue])
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self, @selector(setInPlace:), YES);
}

// A pane's bar is only re-checked when Dia lays it out, so a pane that joins or leaves a split can miss it: check them all.
static void DPSyncSplitBars(void) {
    Class hoverClass = objc_getClass("DPToolbarHover");
    static BOOL (*keptInPlace)(NSView *);
    if (!keptInPlace) keptInPlace = (BOOL (*)(NSView *))dlsym(RTLD_DEFAULT, "DPKeptInPlace");
    if (!hoverClass || !keptInPlace) return;
    for (NSView *pane in DPFindViews(DPDiaContentPane)) {
        id hover = ((id (*)(id, SEL, NSView *))objc_msgSend)(hoverClass, @selector(forPane:), pane);
        if (!hover) continue;
        BOOL want = (DPArcPeekButtons.on && DPPaneInSplit(pane)) || keptInPlace(pane);
        if ([[hover valueForKey:@"inPlace"] boolValue] != want)
            ((void (*)(id, SEL, BOOL))objc_msgSend)(hover, @selector(setInPlace:), want);
    }
}

// Dia puts a strip above Split View with the tab title and "+ Add". With a bar in each pane, Arc has none: hide its
// contents and move the panes up into its place.
static char DPStripHidKey;
static BOOL DPIsSplitStripPart(NSView *view) {
    NSString *name = NSStringFromClass(view.class);
    return [name isEqualToString:@"TabToolbar.TabToolbarTitleView"] || [name isEqualToString:@"PaneControls.TabPaneControlsView"];
}

static void DPCollapseSplitStrip(NSView *drop) {
    NSView *strip = nil;
    for (NSView *sub in drop.subviews)
        if (DPIsKind(sub, "_TtC5ARCUI19WindowDraggableView") && DPFindView(sub, ^BOOL(NSView *v) { return DPIsSplitStripPart(v); })) { strip = sub; break; }
    if (!strip) return;
    NSUInteger panes = 0;
    for (NSView *pane in DPFindViews(DPDiaContentPane))
        if ([pane isDescendantOf:drop] && !pane.hiddenOrHasHiddenAncestor && !DPInPeek(pane)) panes++;
    BOOL collapse = DPArcPeekButtons.on && panes > 1;
    for (NSView *part in strip.subviews) {
        if (!DPIsSplitStripPart(part)) continue;
        if (collapse && !part.hidden) { DPSet(part, &DPStripHidKey, @YES); part.hidden = YES; }
        else if (!collapse && DPGet(part, &DPStripHidKey)) { DPSet(part, &DPStripHidKey, nil); part.hidden = NO; }
    }
    // The strip still sits over the panes' bars and would take their clicks (it drags the window), so hide it too.
    if (collapse && !strip.hidden) { DPSet(strip, &DPStripHidKey, @YES); strip.hidden = YES; }
    else if (!collapse && DPGet(strip, &DPStripHidKey)) { DPSet(strip, &DPStripHidKey, nil); strip.hidden = NO; }
    if (!collapse) return;
    for (NSView *sub in drop.subviews) {
        if (sub == strip || sub.hidden || !DPFindView(sub, ^BOOL(NSView *v) { return DPIsKind(v, DPDiaContentPane); })) continue;
        NSRect frame = sub.frame;
        CGFloat top = NSMinX(frame);  // The same gap as at the sides.
        if (!drop.isFlipped || fabs(NSMinY(frame) - NSMaxY(strip.frame)) > 0.5 || NSMinY(frame) <= top) continue;
        frame.size.height += NSMinY(frame) - top;
        frame.origin.y = top;
        sub.frame = frame;
        sub.needsLayout = YES;
    }
}

static void DPDrop_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPDrop_layout, self);
    DPCollapseSplitStrip(self);
}

static void DPApplyArcPeekButtons(DPPatch *patch) {
    for (NSView *drop in DPFindAllViews("_TtC15TabPresentation24TabPaneDropContainerView")) { drop.needsLayout = YES; DPCollapseSplitStrip(drop); }
    DPSyncSplitBars();
    for (NSView *host in DPFindAllViews(DPPeekHostViewName())) DPPlacePeekButtons(host);
}

static void DPInstallArcPeekButtons(void) {
    DPHook(DPPeekHostViewName(), @selector(layout), (IMP)DPPeekHost_layout);
    DPHook("_TtC15TabPresentation24TabPaneDropContainerView", @selector(layout), (IMP)DPDrop_layout);
    Class hover = objc_getClass("DPToolbarHover");
    if (hover) DPHookClass(hover, @selector(updateForBar:bookmarks:), (IMP)DPHover_updateForBar);
    DPHook(DPPeekHostViewName(), @selector(hitTest:), (IMP)DPPeekHost_hitTest);
    // Layout doesn't always run as a Peek opens or the card animates, so check again now and then.
    [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
        if (!DPArcPeekButtons.on) return;
        for (NSView *host in DPFindViews(DPPeekHostViewName())) DPPlacePeekButtons(host);
        // A split made from a Peek is laid out while its new pane is still in the Peek, so the strip and bars are
        // judged too early. When the number of panes changes, check again for a moment while it settles.
        static NSUInteger lastPanes, settle;
        NSUInteger panes = 0;
        for (NSView *pane in DPFindViews(DPDiaContentPane)) if (!pane.hiddenOrHasHiddenAncestor && !DPInPeek(pane)) panes++;
        if (panes != lastPanes) { lastPanes = panes; settle = 8; }
        if (settle) {
            settle--;
            for (NSView *drop in DPFindViews("_TtC15TabPresentation24TabPaneDropContainerView")) DPCollapseSplitStrip(drop);
            DPSyncSplitBars();
        }
        }];
}

DP_PATCH(DPArcPeekButtons) {
    .key = @"arcPeekButtons",
    .defaultOn = YES,
    .title = @"Arc-Style Peek and Split View",
    .detail = @"With Hide Toolbar on: Close, Open as Tab and Split View buttons beside a Peek, a dimmed page behind it, and a URL bar per Split View pane, like Arc.",
    .symbol = @"rectangle.on.rectangle",
    .tint = @"systemIndigoColor",
    .section = @"Toolbar",
    .requires = @"hideToolbar",
    .install = DPInstallArcPeekButtons,
    .apply = DPApplyArcPeekButtons,
};
