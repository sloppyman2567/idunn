// NSXMLParser. Several cases are those in the tests of swift-corelibs-foundation. Returns
// 42, or 1 after printing the line of the check that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);

#define CHECK(...)                                                                                 \
    do {                                                                                           \
        if (!(__VA_ARGS__)) {                                                                      \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                       \
            return NO;                                                                             \
        }                                                                                          \
    } while (0)

// Writes down what it hears: "<a x=1>text</a>".
@interface Listener : NSObject <NSXMLParserDelegate> {
    @public
    NSMutableString *heard;
    NSString *stops_at;
    NSInteger line;
    BOOL knows_entities;
}
@end
@implementation Listener
- (instancetype)init {
    if ((self = [super init])) heard = [NSMutableString string];
    return self;
}
- (void)parserDidStartDocument:(NSXMLParser *)parser { [heard appendString:@"["]; }
- (void)parserDidEndDocument:(NSXMLParser *)parser { [heard appendString:@"]"]; }
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)name namespaceURI:(NSString *)address qualifiedName:(NSString *)qualified attributes:(NSDictionary *)attributes {
    [heard appendFormat:@"<%@", name];
    if (address || qualified) [heard appendFormat:@"{%@}%@", address, qualified];
    for (NSString *key in [attributes.allKeys sortedArrayUsingSelector:@selector(compare:)]) [heard appendFormat:@" %@=%@", key, attributes[key]];
    [heard appendString:@">"];
    line = parser.lineNumber;
    if ([name isEqual:stops_at]) [parser abortParsing];
}
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)name namespaceURI:(NSString *)address qualifiedName:(NSString *)qualified { [heard appendFormat:@"</%@>", name]; }
- (void)parser:(NSXMLParser *)parser didStartMappingPrefix:(NSString *)prefix toURI:(NSString *)address { [heard appendFormat:@"+%@=%@", prefix, address]; }
- (void)parser:(NSXMLParser *)parser didEndMappingPrefix:(NSString *)prefix { [heard appendFormat:@"-%@", prefix]; }
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string { [heard appendString:string]; }
- (void)parser:(NSXMLParser *)parser foundComment:(NSString *)comment { [heard appendFormat:@"(%@)", comment]; }
- (void)parser:(NSXMLParser *)parser foundProcessingInstructionWithTarget:(NSString *)target data:(NSString *)data { [heard appendFormat:@"?%@,%@?", target, data]; }
- (NSData *)parser:(NSXMLParser *)parser resolveExternalEntityName:(NSString *)name systemID:(NSString *)system_id {
    return knows_entities ? [[NSString stringWithFormat:@"%@:%@", name, system_id] dataUsingEncoding:NSUTF8StringEncoding] : nil;
}
- (void)parser:(NSXMLParser *)parser parseErrorOccurred:(NSError *)error { [heard appendFormat:@"!%ld", error.code]; }
@end
// Also hears of CDATA and of the DTD.
@interface Reader : Listener
@end
@implementation Reader
- (void)parser:(NSXMLParser *)parser foundCDATA:(NSData *)block { [heard appendFormat:@"#%@#", [[NSString alloc] initWithData:block encoding:NSUTF8StringEncoding]]; }
- (void)parser:(NSXMLParser *)parser foundInternalEntityDeclarationWithName:(NSString *)name value:(NSString *)value { [heard appendFormat:@"E:%@=%@;", name, value]; }
- (void)parser:(NSXMLParser *)parser foundExternalEntityDeclarationWithName:(NSString *)name publicID:(NSString *)public_id systemID:(NSString *)system_id { [heard appendFormat:@"X:%@=%@,%@;", name, public_id, system_id]; }
- (void)parser:(NSXMLParser *)parser foundUnparsedEntityDeclarationWithName:(NSString *)name publicID:(NSString *)public_id systemID:(NSString *)system_id notationName:(NSString *)notation { [heard appendFormat:@"U:%@=%@;", name, notation]; }
- (void)parser:(NSXMLParser *)parser foundNotationDeclarationWithName:(NSString *)name publicID:(NSString *)public_id systemID:(NSString *)system_id { [heard appendFormat:@"N:%@=%@;", name, public_id]; }
- (void)parser:(NSXMLParser *)parser foundElementDeclarationWithName:(NSString *)name model:(NSString *)model { [heard appendFormat:@"M:%@=%@;", name, model]; }
- (void)parser:(NSXMLParser *)parser foundAttributeDeclarationWithName:(NSString *)name forElement:(NSString *)element type:(NSString *)type defaultValue:(NSString *)value { [heard appendFormat:@"A:%@.%@=%@,%@;", element, name, type, value]; }
@end

static NSString *hear(Listener *listener, NSData *data) {
    NSXMLParser *parser = [[NSXMLParser alloc] initWithData:data];
    parser.delegate = listener;
    BOOL is_right = [parser parse], has_error = parser.parserError != nil;
    return is_right != has_error ? listener->heard : @"the result does not fit the error";
}
static BOOL gives(NSString *text, NSString *expected) {
    NSString *heard = hear([Listener new], [text dataUsingEncoding:NSUTF8StringEncoding]);
    if ([heard isEqual:expected]) return YES;
    printf("%s gives %s\n", text.UTF8String, heard.UTF8String);
    return NO;
}

static BOOL check_documents(void) {
    CHECK(gives(@"<test attribute='value'><foo>bar</foo></test>", @"[<test attribute=value><foo>bar</foo></test>]"));
    CHECK(gives(@"<?xml version='1.0'?>\r\n<!--c--><?pi  da ta?><a b = \"1\" />\n<?end?>", @"[(c)?pi,da ta?<a b=1></a>?end,(null)?]"));
    CHECK(gives(@"<a>&lt;&#65;&#x1F98A;\r\n\r&amp;<![CDATA[<&]]>]]</a>", @"[<a><A\U0001f98a\n\n&<&]]</a>]"));
    CHECK(gives(@"<a b=' x\t&#10;&quot;'/>", @"[<a b= x \n\"></a>]"));
    CHECK(gives(@"<é:ü/>", @"[<é:ü></é:ü>]"));

    // The end of a C string belongs to it in one of Apple's tests.
    CHECK([hear([Listener new], [NSData dataWithBytes:"<a></a>" length:8]) isEqual:@"[<a></a>]"]);
    NSString *text = @"<?xml version='1.0' encoding='UTF-16' standalone='no'?>\n<a>é\U0001f98a</a>\n";
    const NSStringEncoding encodings[] = {NSUTF16LittleEndianStringEncoding, NSUTF16BigEndianStringEncoding, NSUnicodeStringEncoding};
    for (int i = 0; i < 3; i++) CHECK([hear([Listener new], [text dataUsingEncoding:encodings[i]]) isEqual:@"[<a>é\U0001f98a</a>]"]);
    CHECK([hear([Listener new], [NSData dataWithBytes:"\0\0\0<\0\0\0a\0\0\0/\0\0\0>" length:16]) isEqual:@"[<a></a>]"]);
    CHECK([hear([Listener new], [@"<?xml version='1.0' encoding='iso-8859-1'?><a>é</a>" dataUsingEncoding:NSISOLatin1StringEncoding]) isEqual:@"[<a>é</a>]"]);

    // Namespaces.
    NSData *data = [@"<a xmlns='u:d' xmlns:p='u:p'><p:b c='1' p:c='2' xmlns=''><q:d/></p:b></a>" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK([hear([Listener new], data) isEqual:@"[<a xmlns=u:d xmlns:p=u:p><p:b c=1 p:c=2 xmlns=><q:d></q:d></p:b></a>]"]);
    NSXMLParser *parser = [[NSXMLParser alloc] initWithData:data];
    Listener *listener = [Listener new];
    parser.delegate = listener;
    parser.shouldProcessNamespaces = YES;
    CHECK([parser parse] && [listener->heard isEqual:@"[<a{u:d}a><b{u:p}p:b c=1 p:c=2><d{}q:d></d></b></a>]"] && ![parser parse]);
    parser = [[NSXMLParser alloc] initWithData:[@"<a xmlns:p='u:p'><b xmlns='u:d'/></a>" dataUsingEncoding:NSUTF8StringEncoding]];
    parser.delegate = listener = [Listener new];
    parser.shouldReportNamespacePrefixes = YES;
    CHECK([parser parse] && [listener->heard isEqual:@"[+p=u:p<a xmlns:p=u:p>+=u:d<b xmlns=u:d></b>-</a>-p]"]);
    return YES;
}

static BOOL check_types(void) {
    NSString *rules = @"<!DOCTYPE a [<!ENTITY e 'x&#38;amp;<b/>'><!ENTITY f SYSTEM 'f.xml'><!ENTITY g PUBLIC 'p' 's' NDATA n><!NOTATION n PUBLIC 'p'>"
                      @"<!ELEMENT a (#PCDATA | b)*><!ELEMENT b EMPTY><!ATTLIST b k (y|z) 'y' i IDREFS #IMPLIED><!ENTITY % p '<!ENTITY h \"H\">'> %p; ]>";
    NSData *data = [[rules stringByAppendingString:@"<a>&e;&f;&h;<b i=' 1  2 '/><![CDATA[c]]></a>"] dataUsingEncoding:NSUTF8StringEncoding];
    NSString *declared = @"[E:e=x&amp;<b/>;X:f=(null),f.xml;U:g=n;N:n=p;M:a=(#PCDATA | b)*;M:b=EMPTY;A:b.k=(y|z),y;A:b.i=IDREFS,(null);E:h=H;";
    Reader *reader = [Reader new];
    CHECK([hear(reader, data) isEqual:[declared stringByAppendingString:@"<a>x&<b k=y></b>H<b i=1 2 k=y></b>#c#</a>]"]]);
    reader = [Reader new];
    reader->knows_entities = YES;
    CHECK([hear(reader, data) isEqual:[declared stringByAppendingString:@"<a>x&<b k=y></b>f:f.xmlH<b i=1 2 k=y></b>#c#</a>]"]]);
    CHECK(gives(@"<!DOCTYPE a SYSTEM 'other.dtd'><a>&unknown;</a>", @"[<a></a>]")); // it can be in the other file
    return YES;
}

static BOOL check_mistakes(void) {
    static const struct {
        __unsafe_unretained NSString *text, *heard;
    } cases[] = {{@"", @"!4"},
                 {@"text", @"[!3"},
                 {@"<a>", @"[<a>!5"},
                 {@"<a><b></a></b>", @"[<a><b>!76"},
                 {@"<a b='1' b='2'/>", @"[!42"},
                 {@"<a b='<'/>", @"[!38"},
                 {@"<a b=1/>", @"[!39"},
                 {@"<a b='1'c='2'/>", @"[!65"},
                 {@"<a>&none;</a>", @"[<a>!26"},
                 {@"<a>&amp</a>", @"[<a>!23"},
                 {@"<a>&#0;</a>", @"[<a>!8"},
                 {@"<a>]]></a>", @"[<a>!62"},
                 {@"<a>\1</a>", @"[<a>!9"},
                 {@"<a><!-- -- --></a>", @"[<a>!80"},
                 {@"<a/><b/>", @"[<a></a>!86"},
                 {@" <?xml version='1.0'?><a/>", @"[!64"},
                 {@"<?xml version='1.0' encoding='EBCDIC'?><a/>", @"!32"},
                 {@"<!DOCTYPE a [<!ENTITY e '&f;'><!ENTITY f '&e;'>]><a>&e;</a>", @"[<a>!89"},
                 {@"<!DOCTYPE a [<!ENTITY e '<b>'>]><a>&e;</b></a>", @"[<a><b>!85"},
                 {@"<!DOCTYPE a [<!ENTITY e '</a>'>]><a>&e;", @"[<a>!85"}};
    for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) CHECK(gives(cases[i].text, cases[i].heard));
    CHECK([hear([Listener new], nil) isEqual:@"!4"] && [hear([Listener new], [NSData dataWithBytes:"<a>\xc0\x80</a>" length:9]) isEqual:@"[<a>!81"]);

    Listener *listener = [Listener new];
    listener->stops_at = @"b";
    CHECK([hear(listener, [@"<a>\n<b/>\n<c/></a>" dataUsingEncoding:NSUTF8StringEncoding]) isEqual:@"[<a>\n<b>!512"] && listener->line == 2);

    // Small texts that stand for gigabytes, and elements in each other without end.
    NSMutableString *bomb = [NSMutableString stringWithFormat:@"<!DOCTYPE a [<!ENTITY e0 '%@'>", [@"" stringByPaddingToLength:1000 withString:@"text" startingAtIndex:0]];
    for (int i = 1; i < 20; i++) {
        [bomb appendFormat:@"<!ENTITY e%d '", i];
        for (int j = 0; j < 10; j++) [bomb appendFormat:@"&e%d;", i - 1];
        [bomb appendString:@"'>"];
    }
    listener = [Listener new];
    CHECK([hear(listener, [[bomb stringByAppendingString:@"]><a>&e19;</a>"] dataUsingEncoding:NSUTF8StringEncoding]) hasSuffix:@"!89"]);
    CHECK([hear([Listener new], [[bomb stringByAppendingString:@"]><a b='&e19;'/>"] dataUsingEncoding:NSUTF8StringEncoding]) isEqual:@"[!89"]);
    CHECK([hear([Listener new], [[@"" stringByPaddingToLength:300000 withString:@"<a>" startingAtIndex:0] dataUsingEncoding:NSUTF8StringEncoding]) hasSuffix:@"!5"]);
    CHECK([hear([Listener new], [[@"<!DOCTYPE a [<!ELEMENT a " stringByPaddingToLength:300000 withString:@"(" startingAtIndex:0] dataUsingEncoding:NSUTF8StringEncoding]) hasPrefix:@"[!"]);

    // Any one byte changed. Nothing may bring the program down.
    NSData *data = [@"<?xml version='1.0'?><!DOCTYPE a [<!ENTITY e 'x<b/>'><!ENTITY % p '<!ENTITY h \"H\">'>%p;<!ATTLIST b k (y|z) 'y'>"
                    @"<!ELEMENT a (b,c)*>]><a x:y='&h;é'>&e;&#65;<!--c--><![CDATA[d]]><?p i?></a>" dataUsingEncoding:NSUTF8StringEncoding];
    for (NSUInteger at = 0; at < data.length; at++) {
        CHECK(![hear([Reader new], [data subdataWithRange:NSMakeRange(0, at)]) hasSuffix:@"]"]);
        for (int change = 1; change < 256; change <<= 1) {
            @autoreleasepool {
                NSMutableData *broken = [data mutableCopy];
                ((unsigned char *)broken.mutableBytes)[at] ^= change;
                CHECK(![hear([Reader new], broken) hasPrefix:@"the"]);
            }
        }
    }
    return YES;
}

int main(void) {
    @autoreleasepool {
        return check_documents() && check_types() && check_mistakes() ? 42 : 1;
    }
}
