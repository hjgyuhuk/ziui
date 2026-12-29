#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#define ZIUI_IME_BUF_CAP 256

/// Returns the largest byte count <= max_len that does not split a UTF-8 codepoint.
static size_t clamp_utf8_len(const char *utf8, size_t len, size_t max_len) {
    if (len <= max_len) return len;
    size_t n = max_len;
    while (n > 0 && (((uint8_t)utf8[n]) & 0xC0) == 0x80) {
        n--;
    }
    return n;
}

@interface ZiuiImeView : NSView <NSTextInputClient> {
    @public
    char commit_buf[ZIUI_IME_BUF_CAP];
    size_t commit_len;
    char preedit_buf[ZIUI_IME_BUF_CAP];
    size_t preedit_len;
    bool pending_backspace;
    bool pending_delete;
    bool pending_enter;
    bool pending_escape;
    bool pending_left;
    bool pending_right;
    bool pending_up;
    bool pending_down;
    bool pending_tab;
    bool pending_home;
    bool pending_end;
    bool pending_select_all;
    bool pending_copy;
    bool pending_paste;
    bool pending_cut;
    bool pending_shift;
    bool current_shift_down;
    bool forward_ctrl_keys;
    float caret_x;
    float caret_y;
    float caret_h;
    NSRange marked_range;   // UTF-16 code units per NSTextInputClient spec
    NSRange selected_range; // UTF-16 code units per NSTextInputClient spec
}
@end

@implementation ZiuiImeView

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (NSView *)hitTest:(NSPoint)point {
    (void)point;
    return nil;
}

- (void)keyDown:(NSEvent *)event {
    NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    self->current_shift_down = (mods & NSEventModifierFlagShift) != 0;

    // _sapp_macos_view.performKeyEquivalent: returns NO without calling super,
    // so Command shortcuts fall through to firstResponder's keyDown:.
    if ((mods & NSEventModifierFlagCommand) != 0) {
        if ((mods & (NSEventModifierFlagControl | NSEventModifierFlagOption)) == 0) {
            NSString *chars = [event.charactersIgnoringModifiers lowercaseString];
            if ([chars isEqualToString:@"a"]) { self->pending_select_all = true; return; }
            if ([chars isEqualToString:@"c"]) { self->pending_copy = true; return; }
            if ([chars isEqualToString:@"v"]) { self->pending_paste = true; return; }
            if ([chars isEqualToString:@"x"]) { self->pending_cut = true; return; }
        }
        // Forward other Command shortcuts (e.g. Cmd+`, Cmd+N, Cmd+Option+I) to sokol view.
        if (self->marked_range.location == NSNotFound && [self superview]) {
            [[self superview] keyDown:event];
            return;
        }
    }

    // Optionally forward Control+<key> combinations (e.g. Ctrl+C, Ctrl+D, Ctrl+L) to sokol view
    // when not composing IME text so embedded terminals receive raw control keys without breaking
    // standard Cocoa/Emacs Control editing shortcuts in normal text inputs.
    if (self->forward_ctrl_keys &&
        (mods & NSEventModifierFlagControl) != 0 &&
        (mods & NSEventModifierFlagCommand) == 0 &&
        self->marked_range.location == NSNotFound &&
        [self superview]) {
        [[self superview] keyDown:event];
        return;
    }

    [self interpretKeyEvents:@[event]];
}

- (void)flagsChanged:(NSEvent *)event {
    self->current_shift_down = (event.modifierFlags & NSEventModifierFlagShift) != 0;
    [super flagsChanged:event];
}

// Standard NSResponder Edit menu actions (for host apps with an Edit NSMenu)
- (void)selectAll:(id)sender { (void)sender; self->pending_select_all = true; }
- (void)copy:(id)sender      { (void)sender; self->pending_copy = true; }
- (void)paste:(id)sender     { (void)sender; self->pending_paste = true; }
- (void)cut:(id)sender       { (void)sender; self->pending_cut = true; }

- (void)appendCommitUTF8:(const char *)utf8 len:(size_t)len {
    if (!utf8 || len == 0) return;
    size_t avail = ZIUI_IME_BUF_CAP - self->commit_len;
    size_t n = clamp_utf8_len(utf8, len, avail);
    if (n > 0) {
        memcpy(self->commit_buf + self->commit_len, utf8, n);
        self->commit_len += n;
    }
}

- (void)setPreeditString:(NSString *)str {
    if (!str || str.length == 0) {
        self->preedit_len = 0;
        self->marked_range = NSMakeRange(NSNotFound, 0);
        return;
    }
    const char *utf8 = [str UTF8String];
    if (!utf8) {
        self->preedit_len = 0;
        self->marked_range = NSMakeRange(NSNotFound, 0);
        return;
    }
    size_t n = clamp_utf8_len(utf8, strlen(utf8), ZIUI_IME_BUF_CAP);
    memcpy(self->preedit_buf, utf8, n);
    self->preedit_len = n;
    self->marked_range = NSMakeRange(0, str.length); // UTF-16 code units
}

- (void)insertText:(id)string replacementRange:(NSRange)replacementRange {
    (void)replacementRange;
    NSString *str = [string isKindOfClass:[NSAttributedString class]]
        ? [(NSAttributedString *)string string]
        : (NSString *)string;
    if (str && str.length > 0) {
        const char *utf8 = [str UTF8String];
        if (utf8) {
            [self appendCommitUTF8:utf8 len:strlen(utf8)];
        }
    }
    [self setPreeditString:nil];
}

- (void)setMarkedText:(id)string selectedRange:(NSRange)selRange replacementRange:(NSRange)replacementRange {
    (void)replacementRange;
    NSString *str = [string isKindOfClass:[NSAttributedString class]]
        ? [(NSAttributedString *)string string]
        : (NSString *)string;
    if (str && str.length > 0) {
        [self setPreeditString:str];
        self->selected_range = selRange;
    } else {
        [self setPreeditString:nil];
        self->selected_range = NSMakeRange(0, 0);
    }
}

- (void)unmarkText {
    [self setPreeditString:nil];
    [[NSTextInputContext currentInputContext] discardMarkedText];
}

- (NSRange)selectedRange {
    return self->selected_range;
}

- (NSRange)markedRange {
    return self->marked_range;
}

- (BOOL)hasMarkedText {
    return self->preedit_len > 0;
}

- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range actualRange:(NSRangePointer)actualRange {
    (void)range;
    (void)actualRange;
    return nil;
}

- (NSArray<NSAttributedStringKey> *)validAttributesForMarkedText {
    return @[];
}

- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRangePointer)actualRange {
    (void)range;
    (void)actualRange;
    NSWindow *win = self.window;
    NSView *content = win.contentView;
    if (!win || !content) {
        return NSMakeRect(0, 0, 1, 16);
    }
    CGFloat content_h = content.bounds.size.height;
    CGFloat flipped_y = content_h - (CGFloat)self->caret_y - (CGFloat)self->caret_h;
    NSRect local_rect = NSMakeRect((CGFloat)self->caret_x, flipped_y, 1.0, (CGFloat)self->caret_h);
    NSRect win_rect = [content convertRect:local_rect toView:nil];
    return [win convertRectToScreen:win_rect];
}

- (NSUInteger)characterIndexForPoint:(NSPoint)point {
    (void)point;
    return 0;
}

- (void)doCommandBySelector:(SEL)selector {
    if (selector == @selector(deleteBackward:) || selector == @selector(deleteBackwardByDecomposingPreviousCharacter:)) {
        self->pending_backspace = true;
    } else if (selector == @selector(deleteForward:)) {
        self->pending_delete = true;
    } else if (selector == @selector(insertNewline:) || selector == @selector(insertNewlineIgnoringFieldEditor:)) {
        self->pending_enter = true;
    } else if (selector == @selector(cancelOperation:)) {
        self->pending_escape = true;
    } else if (selector == @selector(moveLeft:) || selector == @selector(moveBackward:)) {
        self->pending_left = true;
    } else if (selector == @selector(moveRight:) || selector == @selector(moveForward:)) {
        self->pending_right = true;
    } else if (selector == @selector(moveUp:)) {
        self->pending_up = true;
    } else if (selector == @selector(moveDown:)) {
        self->pending_down = true;
    } else if (selector == @selector(insertTab:)) {
        self->pending_tab = true;
    } else if (selector == @selector(insertBacktab:)) {
        self->pending_tab = true;
        self->pending_shift = true;
    } else if (selector == @selector(moveLeftAndModifySelection:) || selector == @selector(moveBackwardAndModifySelection:)) {
        self->pending_left = true;
        self->pending_shift = true;
    } else if (selector == @selector(moveRightAndModifySelection:) || selector == @selector(moveForwardAndModifySelection:)) {
        self->pending_right = true;
        self->pending_shift = true;
    } else if (selector == @selector(moveToBeginningOfLine:) || selector == @selector(moveToBeginningOfDocument:)) {
        self->pending_home = true;
    } else if (selector == @selector(moveToEndOfLine:) || selector == @selector(moveToEndOfDocument:)) {
        self->pending_end = true;
    } else if (selector == @selector(moveToBeginningOfLineAndModifySelection:) || selector == @selector(moveToBeginningOfDocumentAndModifySelection:)) {
        self->pending_home = true;
        self->pending_shift = true;
    } else if (selector == @selector(moveToEndOfLineAndModifySelection:) || selector == @selector(moveToEndOfDocumentAndModifySelection:)) {
        self->pending_end = true;
        self->pending_shift = true;
    } else if (selector == @selector(selectAll:)) {
        self->pending_select_all = true;
    } else if (selector == @selector(copy:)) {
        self->pending_copy = true;
    } else if (selector == @selector(paste:)) {
        self->pending_paste = true;
    } else if (selector == @selector(cut:)) {
        self->pending_cut = true;
    }
}

@end

static ZiuiImeView *g_ime_view = nil;
static __weak NSView *g_prev_content_view = nil;
static bool g_ime_forward_ctrl = false;

static ZiuiImeView *ensure_ime_view(NSWindow *win) {
    if (!win || !win.contentView) return nil;
    if (!g_ime_view) {
        g_ime_view = [[ZiuiImeView alloc] initWithFrame:NSMakeRect(0, 0, 0, 0)];
        g_ime_view->marked_range = NSMakeRange(NSNotFound, 0);
        g_ime_view->selected_range = NSMakeRange(0, 0);
        g_ime_view->caret_h = 18.0f;
        g_ime_view->forward_ctrl_keys = g_ime_forward_ctrl;
    }
    if (g_ime_view.superview != win.contentView) {
        [g_ime_view removeFromSuperview];
        [win.contentView addSubview:g_ime_view];
        g_prev_content_view = win.contentView;
    }
    return g_ime_view;
}

void ziui_macos_ime_set_forward_ctrl(bool enabled) {
    g_ime_forward_ctrl = enabled;
    if (g_ime_view) {
        g_ime_view->forward_ctrl_keys = enabled;
    }
}

void ziui_macos_ime_set_active(
    const void *ns_window_ptr,
    bool active,
    float caret_x,
    float caret_y,
    float caret_h
) {
    if (!ns_window_ptr) return;
    NSWindow *win = (__bridge NSWindow *)ns_window_ptr;
    ZiuiImeView *view = ensure_ime_view(win);
    if (!view) return;

    view->caret_x = caret_x;
    view->caret_y = caret_y;
    view->caret_h = caret_h > 4.0f ? caret_h : 18.0f;

    if (active) {
        if (win.firstResponder != view) {
            [win makeFirstResponder:view];
        }
    } else {
        if (win.firstResponder == view) {
            [view unmarkText];
            NSView *prev = g_prev_content_view;
            [win makeFirstResponder:(prev ? prev : win.contentView)];
        }
    }
}

void ziui_macos_ime_poll(
    uint8_t *out_commit_utf8,
    size_t commit_cap,
    size_t *out_commit_len,
    uint8_t *out_preedit_utf8,
    size_t preedit_cap,
    size_t *out_preedit_len,
    bool *out_backspace,
    bool *out_delete,
    bool *out_enter,
    bool *out_escape,
    bool *out_left,
    bool *out_right,
    bool *out_up,
    bool *out_down,
    bool *out_tab,
    bool *out_home,
    bool *out_end,
    bool *out_select_all,
    bool *out_copy,
    bool *out_paste,
    bool *out_cut,
    bool *out_shift_down,
    bool *out_ime_active
) {
    *out_commit_len = 0;
    *out_preedit_len = 0;
    *out_backspace = false;
    *out_delete = false;
    *out_enter = false;
    *out_escape = false;
    *out_left = false;
    *out_right = false;
    *out_up = false;
    *out_down = false;
    *out_tab = false;
    *out_home = false;
    *out_end = false;
    *out_select_all = false;
    *out_copy = false;
    *out_paste = false;
    *out_cut = false;
    *out_shift_down = false;
    *out_ime_active = false;

    if (!g_ime_view) return;

    *out_ime_active = (g_ime_view.window != nil && g_ime_view.window.firstResponder == g_ime_view);

    if (g_ime_view->commit_len > 0 && out_commit_utf8 && commit_cap > 0) {
        size_t n = clamp_utf8_len(g_ime_view->commit_buf, g_ime_view->commit_len, commit_cap);
        memcpy(out_commit_utf8, g_ime_view->commit_buf, n);
        *out_commit_len = n;
        size_t rem = g_ime_view->commit_len - n;
        if (rem > 0) {
            memmove(g_ime_view->commit_buf, g_ime_view->commit_buf + n, rem);
        }
        g_ime_view->commit_len = rem;
    }

    if (g_ime_view->preedit_len > 0 && out_preedit_utf8 && preedit_cap > 0) {
        size_t n = clamp_utf8_len(g_ime_view->preedit_buf, g_ime_view->preedit_len, preedit_cap);
        memcpy(out_preedit_utf8, g_ime_view->preedit_buf, n);
        *out_preedit_len = n;
    }

    *out_backspace = g_ime_view->pending_backspace;
    *out_delete = g_ime_view->pending_delete;
    *out_enter = g_ime_view->pending_enter;
    *out_escape = g_ime_view->pending_escape;
    *out_left = g_ime_view->pending_left;
    *out_right = g_ime_view->pending_right;
    *out_up = g_ime_view->pending_up;
    *out_down = g_ime_view->pending_down;
    *out_tab = g_ime_view->pending_tab;
    *out_home = g_ime_view->pending_home;
    *out_end = g_ime_view->pending_end;
    *out_select_all = g_ime_view->pending_select_all;
    *out_copy = g_ime_view->pending_copy;
    *out_paste = g_ime_view->pending_paste;
    *out_cut = g_ime_view->pending_cut;
    *out_shift_down = g_ime_view->current_shift_down || g_ime_view->pending_shift;
    g_ime_view->pending_backspace = false;
    g_ime_view->pending_delete = false;
    g_ime_view->pending_enter = false;
    g_ime_view->pending_escape = false;
    g_ime_view->pending_left = false;
    g_ime_view->pending_right = false;
    g_ime_view->pending_up = false;
    g_ime_view->pending_down = false;
    g_ime_view->pending_tab = false;
    g_ime_view->pending_home = false;
    g_ime_view->pending_end = false;
    g_ime_view->pending_select_all = false;
    g_ime_view->pending_copy = false;
    g_ime_view->pending_paste = false;
    g_ime_view->pending_cut = false;
    g_ime_view->pending_shift = false;
}

bool ziui_macos_ime_has_pending(void) {
    if (!g_ime_view) return false;
    return g_ime_view->commit_len > 0 ||
           g_ime_view->preedit_len > 0 ||
           g_ime_view->pending_backspace ||
           g_ime_view->pending_delete ||
           g_ime_view->pending_enter ||
           g_ime_view->pending_escape ||
           g_ime_view->pending_left ||
           g_ime_view->pending_right ||
           g_ime_view->pending_up ||
           g_ime_view->pending_down ||
           g_ime_view->pending_tab ||
           g_ime_view->pending_home ||
           g_ime_view->pending_end ||
           g_ime_view->pending_select_all ||
           g_ime_view->pending_copy ||
           g_ime_view->pending_paste ||
           g_ime_view->pending_cut;
}

void ziui_macos_set_max_drawables(const void *ns_window_ptr, int32_t count) {
    if (!ns_window_ptr || count < 2 || count > 3) return;
    NSWindow *win = (__bridge NSWindow *)ns_window_ptr;
    CALayer *layer = win.contentView.layer;
    if ([layer isKindOfClass:[CAMetalLayer class]]) {
        ((CAMetalLayer *)layer).maximumDrawableCount = (NSUInteger)count;
    }
}

bool ziui_macos_is_dark_mode(void) {
    @autoreleasepool {
        if (NSApp) {
            NSAppearance *app = [NSApp effectiveAppearance];
            if (app) {
                NSAppearanceName match = [app bestMatchFromAppearancesWithNames:@[
                    NSAppearanceNameAqua,
                    NSAppearanceNameDarkAqua,
                ]];
                return [match isEqualToString:NSAppearanceNameDarkAqua];
            }
        }
        NSString *style = [[NSUserDefaults standardUserDefaults] stringForKey:@"AppleInterfaceStyle"];
        return style != nil && [style isEqualToString:@"Dark"];
    }
}

void ziui_macos_shutdown(void) {
    if (g_ime_view) {
        [g_ime_view unmarkText];
        [g_ime_view removeFromSuperview];
        g_ime_view = nil;
    }
    g_prev_content_view = nil;
}

static NSArray<NSString *> *parse_extensions_csv(const char *extensions_csv) {
    if (!extensions_csv || extensions_csv[0] == '\0') return nil;
    NSString *raw = [NSString stringWithUTF8String:extensions_csv];
    if (!raw || raw.length == 0) return nil;

    NSArray<NSString *> *parts = [raw componentsSeparatedByString:@","];
    NSMutableArray<NSString *> *result = [NSMutableArray arrayWithCapacity:parts.count];
    NSCharacterSet *trim_set = [NSCharacterSet whitespaceAndNewlineCharacterSet];

    for (NSString *part in parts) {
        NSString *trimmed = [part stringByTrimmingCharactersInSet:trim_set];
        if ([trimmed hasPrefix:@"*."]) {
            trimmed = [trimmed substringFromIndex:2];
        }
        while ([trimmed hasPrefix:@"."]) {
            trimmed = [trimmed substringFromIndex:1];
        }
        if (trimmed.length == 0) continue;
        if ([trimmed isEqualToString:@"*"]) return nil;
        [result addObject:trimmed];
    }
    return result.count > 0 ? result : nil;
}

static void apply_file_panel_options(NSSavePanel *panel, const char *title, const char *extensions_csv) {
    if (title && title[0] != '\0') {
        NSString *ns_title = [NSString stringWithUTF8String:title];
        if (ns_title) {
            panel.title = ns_title;
        }
    }
    NSArray<NSString *> *exts = parse_extensions_csv(extensions_csv);
    if (exts && exts.count > 0) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        panel.allowedFileTypes = exts;
#pragma clang diagnostic pop
    }
}

static size_t run_file_panel_and_copy(NSSavePanel *panel, char *out_buf, size_t out_cap) {
    if ([panel runModal] != NSModalResponseOK) return 0;
    NSURL *url = panel.URL;
    if (!url) return 0;
    NSString *path = url.path;
    if (!path) return 0;
    const char *utf8 = path.UTF8String;
    if (!utf8) return 0;
    size_t len = strlen(utf8);
    if (len == 0 || len > out_cap) return 0;
    memcpy(out_buf, utf8, len);
    return len;
}

size_t ziui_macos_open_file_dialog(
    const char *title,
    const char *extensions_csv,
    char *out_buf,
    size_t out_cap
) {
    if (!out_buf || out_cap == 0) return 0;
    @autoreleasepool {
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        panel.canChooseFiles = YES;
        panel.canChooseDirectories = NO;
        panel.allowsMultipleSelection = NO;
        apply_file_panel_options(panel, title, extensions_csv);
        return run_file_panel_and_copy(panel, out_buf, out_cap);
    }
}

size_t ziui_macos_save_file_dialog(
    const char *title,
    const char *default_name,
    const char *extensions_csv,
    char *out_buf,
    size_t out_cap
) {
    if (!out_buf || out_cap == 0) return 0;
    @autoreleasepool {
        NSSavePanel *panel = [NSSavePanel savePanel];
        if (default_name && default_name[0] != '\0') {
            NSString *ns_name = [NSString stringWithUTF8String:default_name];
            if (ns_name) {
                panel.nameFieldStringValue = ns_name;
            }
        }
        apply_file_panel_options(panel, title, extensions_csv);
        return run_file_panel_and_copy(panel, out_buf, out_cap);
    }
}
