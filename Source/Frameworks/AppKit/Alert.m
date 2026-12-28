// NSAlert, as a dialog of the host, and as much of NSTextView as goes into one.
#include "Host.h"

@implementation NSTextView
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _textStorage = [NSMutableAttributedString new];
        _editable = YES;
        _drawsBackground = YES;
    }
    return self;
}
- (NSString *)string {
    return [_textStorage.string copy];
}
- (void)setString:(NSString *)text {
    [_textStorage.mutableString setString:text];
}
- (void)insertText:(id)text {
    if ([text isKindOfClass:[NSAttributedString class]]) {
        [_textStorage appendAttributedString:text];
    } else {
        [_textStorage.mutableString appendString:text];
    }
}
@end

@implementation NSAlert {
    NSMutableArray *buttons;
}
- (instancetype)init {
    if ((self = [super init])) {
        _messageText = @"Alert";
        _informativeText = @"";
        buttons = [NSMutableArray array];
    }
    return self;
}
- (NSArray *)buttons {
    return [buttons copy];
}
// The tag is what runModal returns for the button. The program may change it.
- (NSButton *)addButtonWithTitle:(NSString *)title {
    NSButton *button = [[NSButton alloc] initWithFrame:CGRectMake(0, 0, 0, 0)];
    button.title = title;
    button.tag = NSAlertFirstButtonReturn + (NSInteger)buttons.count;
    [buttons addObject:button];
    return button;
}
- (NSInteger)runModal {
    [NSApplication sharedApplication];
    if (!buttons.count) [self addButtonWithTitle:@"OK"];
    NSMutableArray *names = [NSMutableArray array];
    // Closing the dialog is the button for Escape. Without one it is the last.
    NSUInteger cancel = buttons.count - 1;
    for (NSButton *button in buttons) {
        if ([button.title isEqualToString:@"Cancel"]) cancel = names.count;
        [names addObject:[button.title stringByReplacingOccurrencesOfString:@"\n" withString:@" "]];
    }
    NSString *message = _informativeText;
    // The host's dialog has no place for a view, but it can show the text of one.
    NSTextView *accessory = (NSTextView *)_accessoryView;
    if ([accessory isKindOfClass:[NSTextView class]] && accessory.string.length) {
        message = [message stringByAppendingFormat:@"%@%@", message.length ? @"\n\n" : @"", accessory.string];
    }
    NSUInteger answer = [NSApp ask:_messageText message:message buttons:names cancel:cancel];
    return ((NSButton *)buttons[answer < buttons.count ? answer : cancel]).tag;
}
@end
