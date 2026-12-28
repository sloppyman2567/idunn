// NSTextView: text that keys, input methods and programs edit, and the clipboard. It does not
// show its text yet.
#include "Host.h"

NSString *const NSTextDidBeginEditingNotification = @"NSTextDidBeginEditingNotification";
NSString *const NSTextDidChangeNotification = @"NSTextDidChangeNotification";
NSString *const NSTextDidEndEditingNotification = @"NSTextDidEndEditingNotification";
NSString *const NSTextViewDidChangeSelectionNotification = @"NSTextViewDidChangeSelectionNotification";

static NSRange no_range(void) { return NSMakeRange(NSNotFound, 0); }
static NSString *plain(id text) { return [text isKindOfClass:[NSAttributedString class]] ? [text string] : text; }

@implementation NSTextView {
    NSRange selected, marked;
    // Which end of the selection moves with the arrow keys.
    BOOL moves_start;
    BOOL has_begun;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _textStorage = [NSMutableAttributedString new];
        _editable = _selectable = YES;
        _drawsBackground = YES;
        marked = no_range();
    }
    return self;
}
- (BOOL)acceptsFirstResponder {
    return _selectable;
}
- (BOOL)resignFirstResponder {
    if (![super resignFirstResponder]) return NO;
    [self endEditing];
    return YES;
}
- (void)endEditing {
    if (!has_begun) return;
    has_begun = NO;
    appkit_post(NSTextDidEndEditingNotification, self, _delegate, @selector(textDidEndEditing:));
}

// ---- The text ----

- (NSString *)string {
    return [_textStorage.string copy];
}
- (void)setString:(NSString *)text {
    [_textStorage.mutableString setString:text ?: @""];
    marked = no_range();
    [self setSelectedRange:NSMakeRange(_textStorage.length, 0)];
}
- (NSAttributedString *)attributedString {
    return _textStorage;
}
- (NSRange)inside:(NSRange)range {
    NSUInteger length = _textStorage.length;
    if (range.location > length) return NSMakeRange(length, 0);
    return NSMakeRange(range.location, range.length < length - range.location ? range.length : length - range.location);
}
// Unlike what keys do, this asks and tells nobody but about the selection.
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)text {
    [_textStorage replaceCharactersInRange:range withString:text];
    NSRange new = selected;
    if (new.location >= range.location + range.length) {
        new.location += text.length - range.length;
    } else if (new.location + new.length > range.location) {
        new = NSMakeRange(range.location + text.length, 0);
    }
    marked = no_range();
    [self setSelectedRange:new];
}
- (BOOL)shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)text {
    if (!_editable) return NO;
    id<NSTextViewDelegate> delegate = _delegate;
    if (!has_begun) {
        if ([delegate respondsToSelector:@selector(textShouldBeginEditing:)] && ![delegate textShouldBeginEditing:self]) return NO;
        has_begun = YES;
        appkit_post(NSTextDidBeginEditingNotification, self, delegate, @selector(textDidBeginEditing:));
    }
    if (![delegate respondsToSelector:@selector(textView:shouldChangeTextInRange:replacementString:)]) return YES;
    return [delegate textView:self shouldChangeTextInRange:range replacementString:text];
}
- (void)didChangeText {
    appkit_post(NSTextDidChangeNotification, self, _delegate, @selector(textDidChange:));
}
// What the user does. The insertion point goes behind the new text.
- (BOOL)change:(NSRange)range to:(id)text {
    if (![self shouldChangeTextInRange:range replacementString:plain(text)]) return NO;
    if ([text isKindOfClass:[NSAttributedString class]]) {
        [_textStorage replaceCharactersInRange:range withAttributedString:text];
    } else {
        [_textStorage replaceCharactersInRange:range withString:text];
    }
    marked = no_range();
    [self setSelectedRange:NSMakeRange(range.location + [text length], 0)];
    return YES;
}

// ---- The selection ----

- (NSRange)selectedRange {
    return selected;
}
- (void)setSelectedRange:(NSRange)range {
    range = [self inside:range];
    NSRange old = selected;
    id<NSTextViewDelegate> delegate = _delegate;
    if ([delegate respondsToSelector:@selector(textView:willChangeSelectionFromCharacterRange:toCharacterRange:)]) {
        range = [self inside:[delegate textView:self willChangeSelectionFromCharacterRange:old toCharacterRange:range]];
    }
    selected = range;
    if (NSEqualRanges(old, range)) return;
    moves_start = NO;
    appkit_post(NSTextViewDidChangeSelectionNotification, self, delegate, @selector(textViewDidChangeSelection:));
}
- (void)selectAll:(id)sender {
    [self setSelectedRange:NSMakeRange(0, _textStorage.length)];
}

// ---- NSTextInputClient ----

- (void)insertText:(id)text {
    [self insertText:text replacementRange:no_range()];
}
- (void)insertText:(id)text replacementRange:(NSRange)range {
    if (range.location == NSNotFound) range = marked.location != NSNotFound ? marked : selected;
    if ([self change:[self inside:range] to:text]) [self didChangeText];
}
- (void)setMarkedText:(id)text selectedRange:(NSRange)selection replacementRange:(NSRange)range {
    BOOL has_marked = marked.location != NSNotFound;
    if (range.location == NSNotFound) {
        range = has_marked ? marked : selected;
    } else if (has_marked) {
        range.location += marked.location;
    }
    range = [self inside:range];
    NSUInteger length = [text length];
    if (![self shouldChangeTextInRange:range replacementString:plain(text)]) return;
    [_textStorage replaceCharactersInRange:range withString:plain(text)];
    marked = length ? NSMakeRange(range.location, length) : no_range();
    if (selection.location > length) selection.location = length;
    [self setSelectedRange:NSMakeRange(range.location + selection.location, selection.length)];
    [self didChangeText];
}
- (void)unmarkText {
    marked = no_range();
}
- (BOOL)hasMarkedText {
    return marked.location != NSNotFound;
}
- (NSRange)markedRange {
    return marked;
}
- (NSArray *)validAttributesForMarkedText {
    return @[];
}
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range actualRange:(NSRange *)actual {
    range = [self inside:range];
    if (actual) *actual = range;
    return range.length ? [_textStorage attributedSubstringFromRange:range] : nil;
}
// Without a layout, this is the whole view.
- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRange *)actual {
    if (actual) *actual = [self inside:range];
    NSRect rect = [self convertRect:self.bounds toView:nil];
    return self.window ? [self.window convertRectToScreen:rect] : rect;
}
- (NSUInteger)characterIndexForPoint:(NSPoint)point {
    return NSNotFound;
}
- (void)doCommandBySelector:(SEL)selector {
    id<NSTextViewDelegate> delegate = _delegate;
    if ([delegate respondsToSelector:@selector(textView:doCommandBySelector:)] && [delegate textView:self doCommandBySelector:selector]) return;
    if ([self respondsToSelector:selector]) ((void (*)(id, SEL, id))objc_msgSend)(self, selector, nil);
}

// ---- Keys ----

- (void)keyDown:(NSEvent *)event {
    [self interpretKeyEvents:@[event]];
}
- (void)keyUp:(NSEvent *)event {
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.window.firstResponder != self) return NO;
    // Control does it on other desktops. Games use both keys too, so one that changes nothing is theirs.
    NSUInteger flags = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift);
    if (flags != NSEventModifierFlagCommand && flags != NSEventModifierFlagControl) return NO;
    NSString *key = event.charactersIgnoringModifiers;
    if ([key isEqualToString:@"a"] && _textStorage.length) [self selectAll:self];
    else if ([key isEqualToString:@"c"] && selected.length) [self copy:self];
    else if ([key isEqualToString:@"x"] && selected.length && _editable) [self cut:self];
    else if ([key isEqualToString:@"v"] && _editable && [[NSPasteboard generalPasteboard] availableTypeFromArray:@[NSPasteboardTypeString]]) [self paste:self];
    else return NO;
    return YES;
}
// The end of a field: what comes after it is up to its owner.
- (void)insertNewline:(id)sender {
    _fieldEditor ? [self endEditing] : [self insertText:@"\n"];
}
- (void)insertTab:(id)sender {
    _fieldEditor ? [self endEditing] : [self insertText:@"\t"];
}

// The second half of a character, an accent, or what joins the parts of an emoji.
static BOOL belongs_to_last(unichar character) {
    return (character >= 0xdc00 && character < 0xe000) || character == 0x200d || (character >= 0xfe00 && character < 0xfe10) ||
           [[NSCharacterSet nonBaseCharacterSet] characterIsMember:character];
}
enum step { BY_CHARACTER, BY_WORD, BY_LINE, BY_TEXT };
// Where the insertion point gets from a place.
- (NSUInteger)from:(NSUInteger)place by:(enum step)step back:(BOOL)back {
    NSString *text = _textStorage.string;
    NSUInteger length = text.length;
    if (back ? !place : place >= length) return place;
    if (step == BY_TEXT) return back ? 0 : length;
    if (step == BY_CHARACTER) {
        // A letter with its accents, or an emoji, is one.
        do {
            place += back ? -1 : 1;
        } while (place && place < length && belongs_to_last([text characterAtIndex:place]));
        return place;
    }
    if (step == BY_LINE) {
        while (back ? place > 0 : place < length) {
            if ([text characterAtIndex:back ? place - 1 : place] == '\n') break;
            place += back ? -1 : 1;
        }
        return place;
    }
    NSCharacterSet *letters = [NSCharacterSet alphanumericCharacterSet];
    BOOL was_in_word = NO;
    while (back ? place > 0 : place < length) {
        BOOL is_in_word = [letters characterIsMember:[text characterAtIndex:back ? place - 1 : place]];
        if (was_in_word && !is_in_word) break;
        was_in_word |= is_in_word;
        place += back ? -1 : 1;
    }
    return place;
}
- (void)move:(enum step)step back:(BOOL)back {
    // A selection only collapses to its end.
    if (selected.length && step == BY_CHARACTER) return [self setSelectedRange:NSMakeRange(selected.location + (back ? 0 : selected.length), 0)];
    [self setSelectedRange:NSMakeRange([self from:selected.location + (back ? 0 : selected.length) by:step back:back], 0)];
}
- (void)extend:(enum step)step back:(BOOL)back {
    NSUInteger start = selected.location, end = start + selected.length;
    BOOL at_start = selected.length ? moves_start : back;
    NSUInteger fixed = at_start ? end : start, moved = [self from:at_start ? start : end by:step back:back];
    [self setSelectedRange:moved < fixed ? NSMakeRange(moved, fixed - moved) : NSMakeRange(fixed, moved - fixed)];
    moves_start = moved < fixed;
}
- (void)erase:(enum step)step back:(BOOL)back {
    NSRange range = selected;
    if (!range.length) {
        NSUInteger other = [self from:range.location by:step back:back];
        range = back ? NSMakeRange(other, range.location - other) : NSMakeRange(range.location, other - range.location);
    }
    if (range.length && [self change:range to:@""]) [self didChangeText];
}
#define EDIT(name, what, step, is_back)                                                                                \
    -(void)name : (id)sender {                                                                                         \
        [self what:step back:is_back];                                                                                 \
    }
EDIT(moveLeft, move, BY_CHARACTER, YES)
EDIT(moveRight, move, BY_CHARACTER, NO)
EDIT(moveBackward, move, BY_CHARACTER, YES)
EDIT(moveForward, move, BY_CHARACTER, NO)
EDIT(moveWordLeft, move, BY_WORD, YES)
EDIT(moveWordRight, move, BY_WORD, NO)
EDIT(moveToBeginningOfLine, move, BY_LINE, YES)
EDIT(moveToEndOfLine, move, BY_LINE, NO)
EDIT(moveToLeftEndOfLine, move, BY_LINE, YES)
EDIT(moveToRightEndOfLine, move, BY_LINE, NO)
EDIT(moveToBeginningOfDocument, move, BY_TEXT, YES)
EDIT(moveToEndOfDocument, move, BY_TEXT, NO)
// Without a layout there is no line above or below.
EDIT(moveUp, move, BY_TEXT, YES)
EDIT(moveDown, move, BY_TEXT, NO)
EDIT(moveLeftAndModifySelection, extend, BY_CHARACTER, YES)
EDIT(moveRightAndModifySelection, extend, BY_CHARACTER, NO)
EDIT(moveWordLeftAndModifySelection, extend, BY_WORD, YES)
EDIT(moveWordRightAndModifySelection, extend, BY_WORD, NO)
EDIT(moveToLeftEndOfLineAndModifySelection, extend, BY_LINE, YES)
EDIT(moveToRightEndOfLineAndModifySelection, extend, BY_LINE, NO)
EDIT(moveToBeginningOfDocumentAndModifySelection, extend, BY_TEXT, YES)
EDIT(moveToEndOfDocumentAndModifySelection, extend, BY_TEXT, NO)
EDIT(moveUpAndModifySelection, extend, BY_TEXT, YES)
EDIT(moveDownAndModifySelection, extend, BY_TEXT, NO)
EDIT(deleteBackward, erase, BY_CHARACTER, YES)
EDIT(deleteForward, erase, BY_CHARACTER, NO)
EDIT(deleteWordBackward, erase, BY_WORD, YES)
EDIT(deleteWordForward, erase, BY_WORD, NO)
EDIT(deleteToBeginningOfLine, erase, BY_LINE, YES)
EDIT(deleteToEndOfLine, erase, BY_LINE, NO)

// ---- The clipboard ----

- (void)copy:(id)sender {
    if (!selected.length) return;
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board clearContents];
    [board setString:[_textStorage.string substringWithRange:selected] forType:NSPasteboardTypeString];
}
- (void)cut:(id)sender {
    if (!selected.length || !_editable) return;
    [self copy:sender];
    [self delete:sender];
}
- (void)delete:(id)sender {
    if (selected.length && [self change:selected to:@""]) [self didChangeText];
}
- (void)paste:(id)sender {
    NSString *text = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
    if (text) [self insertText:text];
}
@end

// ---- NSPasteboard ----

NSString *const NSPasteboardTypeString = @"public.utf8-plain-text";
NSString *const NSStringPboardType = @"NSStringPboardType";
NSString *const NSPasteboardNameGeneral = @"Apple CFPasteboard general";
NSString *const NSGeneralPboard = @"Apple CFPasteboard general";

// Both names for text mean the same.
static NSString *type_of(NSString *type) { return [type isEqualToString:NSStringPboardType] ? NSPasteboardTypeString : type; }

@implementation NSPasteboard {
    NSMutableDictionary *contents;
    // The host's count when the contents were our own.
    NSInteger count;
    BOOL is_general;
}
+ (NSPasteboard *)generalPasteboard {
    return [self pasteboardWithName:NSPasteboardNameGeneral];
}
+ (NSPasteboard *)pasteboardWithName:(NSString *)name {
    static NSMutableDictionary *boards;
    @synchronized(self) {
        if (!boards) boards = [NSMutableDictionary dictionary];
        NSPasteboard *board = boards[name];
        if (!board) {
            [NSApplication sharedApplication];
            board = [NSPasteboard new];
            board->_name = [name copy];
            board->contents = [NSMutableDictionary dictionary];
            board->is_general = [name isEqualToString:NSPasteboardNameGeneral];
            boards[name] = board;
        }
        return board;
    }
}
// Another program can take the general one.
- (NSInteger)changeCount {
    return is_general ? (NSInteger)HOST(window_clipboard_count, 0) : count;
}
- (BOOL)isOurs {
    return !is_general || count == self.changeCount;
}
- (NSInteger)clearContents {
    [contents removeAllObjects];
    if (is_general) {
        HOST(window_copy, (word)"");
        count = self.changeCount;
    } else {
        count++;
    }
    return count;
}
- (NSInteger)declareTypes:(NSArray *)types owner:(id)owner {
    return [self clearContents];
}
- (NSInteger)addTypes:(NSArray *)types owner:(id)owner {
    return self.isOurs ? count : 0;
}
- (NSArray *)types {
    if (self.isOurs) return contents.allKeys;
    return [self stringForType:NSPasteboardTypeString] ? @[NSPasteboardTypeString] : @[];
}
- (NSString *)availableTypeFromArray:(NSArray *)types {
    NSArray *there = self.types;
    for (NSString *type in types) {
        if ([there containsObject:type_of(type)]) return type;
    }
    return nil;
}
- (BOOL)setData:(NSData *)data forType:(NSString *)type {
    if (!self.isOurs || !data) return NO;
    contents[type_of(type)] = [data copy];
    if (is_general && [type_of(type) isEqualToString:NSPasteboardTypeString]) {
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (text) HOST(window_copy, (word)text.UTF8String);
        count = self.changeCount;
    }
    return YES;
}
- (BOOL)setString:(NSString *)string forType:(NSString *)type {
    return [self setData:[string dataUsingEncoding:NSUTF8StringEncoding] forType:type];
}
- (NSData *)dataForType:(NSString *)type {
    type = type_of(type);
    if (self.isOurs) return contents[type];
    if (![type isEqualToString:NSPasteboardTypeString]) return nil;
    // First how much there is, and then the text itself.
    word size = HOST(window_paste, 0);
    if (!size) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:size];
    HOST(window_paste, (word)data.mutableBytes, size);
    return data;
}
- (NSString *)stringForType:(NSString *)type {
    NSData *data = [self dataForType:type];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}
- (BOOL)writeObjects:(NSArray *)objects {
    for (id object in objects) {
        if ([object isKindOfClass:[NSString class]]) return [self setString:object forType:NSPasteboardTypeString];
    }
    return NO;
}
@end
