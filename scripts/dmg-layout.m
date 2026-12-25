// dmg-layout <mounted image> <void icon.png>
//
// Lays out the install window: the void in place of the Applications folder, the background picture, and where things sit.
// Finder keeps all that in a .DS_Store file. Writing it here means no window has to open, and no permission to control Finder.
#import <Cocoa/Cocoa.h>
#import <sys/stat.h>

#define FAIL(...) do { NSLog(__VA_ARGS__); exit(1); } while (0)

static void u32(NSMutableData *out, uint32_t value) { value = CFSwapInt32HostToBig(value); [out appendBytes:&value length:4]; }

static NSData *utf16(NSString *text) { return [text dataUsingEncoding:NSUTF16BigEndianStringEncoding]; }

/// One entry of the .DS_Store: something about one file.
static void record(NSMutableData *out, uint32_t *count, NSString *file, const char *what, const char *type, NSData *value) {
    u32(out, (uint32_t)file.length);
    [out appendData:utf16(file)];
    [out appendBytes:what length:4];
    [out appendBytes:type length:4];
    if (strcmp(type, "blob") == 0) u32(out, (uint32_t)value.length);
    [out appendData:value];
    *count += 1;
}

static NSData *place(int x, int y) {
    NSMutableData *out = [NSMutableData data];
    u32(out, x); u32(out, y); u32(out, 0xFFFFFFFF); u32(out, 0xFFFF0000);
    return out;
}

static NSData *plist(NSDictionary *values) {
    return [NSPropertyListSerialization dataWithPropertyList:values format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
}

/// Wraps the records in the file's own small block store: a header, a directory, and one page holding every record.
static NSData *store(NSData *records, uint32_t count) {
    const uint32_t page = 0x1000, directory = 0x800;
    if (records.length + 8 > page) FAIL(@"The layout does not fit in one page");
    NSMutableData *root = [NSMutableData data];
    u32(root, 3); u32(root, 0);
    u32(root, directory | 11); u32(root, 0x20 | 5); u32(root, page | 12);        // where the three blocks are, and how large
    [root increaseLengthBy:(256 - 3) * 4];
    u32(root, 1); [root appendBytes:"\4DSDB" length:5]; u32(root, 1);
    for (int size = 0; size < 32; size++) {                                       // what is free, by size
        BOOL isFree = (size >= 6 && size <= 10) || (size >= 13 && size <= 30);
        u32(root, isFree);
        if (isFree) u32(root, 1u << size);
    }
    NSMutableData *file = [NSMutableData data];
    u32(file, 1);
    [file appendBytes:"Bud1" length:4]; u32(file, directory); u32(file, (uint32_t)root.length); u32(file, directory);
    [file increaseLengthBy:16];
    u32(file, 2); u32(file, 0); u32(file, count); u32(file, 1); u32(file, page);  // the page to start from, and what is in it
    [file setLength:4 + directory]; [file appendData:root];
    [file setLength:4 + page];
    u32(file, 0); u32(file, count); [file appendData:records];
    [file setLength:4 + page * 2];
    return file;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) FAIL(@"usage: dmg-layout <mounted image> <void icon.png>");
        NSString *volume = @(argv[1]), *background = [volume stringByAppendingPathComponent:@".background.tiff"];
        NSString *folder = [volume stringByAppendingPathComponent:@"Applications"];
        NSError *error = nil;

        // An alias rather than the usual symbolic link, because only an alias can have an icon of its own.
        NSData *target = [[NSURL fileURLWithPath:@"/Applications"] bookmarkDataWithOptions:NSURLBookmarkCreationSuitableForBookmarkFile
                                                            includingResourceValuesForKeys:nil relativeToURL:nil error:&error];
        if (![NSURL writeBookmarkData:target toURL:[NSURL fileURLWithPath:folder] options:0 error:&error]) FAIL(@"%@", error);
        NSImage *icon = [[NSImage alloc] initWithContentsOfFile:@(argv[2])];
        icon.size = NSMakeSize(512, 512);
        if (!icon || ![[NSWorkspace sharedWorkspace] setIcon:icon forFile:folder options:0]) FAIL(@"The icon could not be set");

        // Finder has read the background's place from two different kinds of record over the years, so both are there.
        FSRef ref;
        AliasHandle alias = NULL;
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Wdeprecated-declarations"
        if (FSPathMakeRef((const UInt8 *)background.fileSystemRepresentation, &ref, NULL) != noErr || FSNewAlias(NULL, &ref, &alias) != noErr) FAIL(@"No background");
        NSData *old = [NSData dataWithBytes:*alias length:GetAliasSize(alias)];
        #pragma clang diagnostic pop
        NSData *bookmark = [[NSURL fileURLWithPath:background] bookmarkDataWithOptions:NSURLBookmarkCreationSuitableForBookmarkFile
                                                       includingResourceValuesForKeys:nil relativeToURL:nil error:&error];
        if (!bookmark) FAIL(@"%@", error);

        NSMutableData *records = [NSMutableData data], *one = [NSMutableData data];
        uint32_t count = 0;
        u32(one, 1);
        // The size includes the title bar, and leaves room for the tab bar and path bar: Finder shows them if the person has them on.
        // The places are the middles of the icons; InstallArt.swift draws the background to match.
        record(records, &count, @".", "bwsp", "blob", plist(@{
            @"WindowBounds": @"{{240, 160}, {640, 480}}", @"SidebarWidth": @0,
            @"ShowSidebar": @NO, @"ContainerShowSidebar": @NO, @"ShowStatusBar": @NO, @"ShowPathbar": @NO, @"ShowTabView": @NO,
            @"ShowToolbar": @NO, @"PreviewPaneVisibility": @NO }));
        record(records, &count, @".", "icvl", "type", [NSData dataWithBytes:"icnv" length:4]);
        record(records, &count, @".", "icvp", "blob", plist(@{
            @"viewOptionsVersion": @1, @"arrangeBy": @"none", @"iconSize": @160.0, @"textSize": @13.0, @"labelOnBottom": @YES,
            @"showIconPreview": @YES, @"showItemInfo": @NO, @"gridSpacing": @100.0, @"gridOffsetX": @0.0, @"gridOffsetY": @0.0,
            @"scrollPositionX": @0.0, @"scrollPositionY": @0.0, @"backgroundType": @2, @"backgroundImageAlias": old,
            @"backgroundColorRed": @1.0, @"backgroundColorGreen": @1.0, @"backgroundColorBlue": @1.0 }));
        record(records, &count, @".", "pBBk", "blob", bookmark);
        record(records, &count, @".", "vSrn", "long", one);
        record(records, &count, @"Applications", "Iloc", "blob", place(460, 170));
        record(records, &count, @"Void.app", "Iloc", "blob", place(180, 170));
        if (![store(records, count) writeToFile:[volume stringByAppendingPathComponent:@".DS_Store"] atomically:NO]) FAIL(@"No room for the layout");
    }
    return 0;
}
