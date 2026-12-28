// LCGridLayout: standalone host-only UI overlay for LiveContainer 3.8.0.
// Development source. A successful build is NOT a substitute for device validation.
#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <unistd.h>

static NSString *const LGColumns = @"LCGridLayout.columns";
static NSString *const LGNames = @"LCGridLayout.showNames";
static NSString *const LGNative = @"LCGridLayout.nativeList";
static NSString *const LGCompactTop = @"LCGridLayout.compactTop";
static NSString *const LGOrder = @"LCGridLayout.order";
static NSString *const LGSortMode = @"LCGridLayout.sortMode";
static NSString *const LGCategoryListKey = @"LCGridLayout.categories";
static NSString *const LGCategoryAssignmentsKey = @"LCGridLayout.categoryAssignments";
static NSString *const LGSelectedCategoryKey = @"LCGridLayout.selectedCategory";
static NSString *const LGUncategorizedFilter = @"__LCGridLayoutUncategorized__";
static const void *LGCategoryFilterKey = &LGCategoryFilterKey;
static CFTimeInterval LGStartTime;

// Sort modes: custom (manual drag order in LGOrder), name, nameDesc,
// addedDesc, addedAsc, lastLaunched.
// Anything unknown falls back to custom, which is also the pre-existing
// behaviour, so upgrades keep the order the user already dragged into place.
static NSString *LGCurrentSortMode(void) {
    NSString *mode = [NSUserDefaults.standardUserDefaults stringForKey:LGSortMode];
    if ([mode isEqualToString:@"name"] ||
        [mode isEqualToString:@"nameDesc"] ||
        [mode isEqualToString:@"addedDesc"] ||
        [mode isEqualToString:@"addedAsc"] ||
        [mode isEqualToString:@"lastLaunched"]) return mode;
    return @"custom";
}
static BOOL LGIsCustomSort(void) {
    return [LGCurrentSortMode() isEqualToString:@"custom"];
}

#pragma mark - Categories

// Categories are plugin-owned metadata in NSUserDefaults. LiveContainer's own
// plists stay untouched: an assignment is just app-folder -> category name,
// the same folder identity the custom order already uses.
static NSString *LGTrimmedCategoryName(id name) {
    if (![name isKindOfClass:NSString.class]) return @"";
    return [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
static BOOL LGReservedCategoryName(NSString *name) {
    return [name isEqualToString:@"全部"] || [name isEqualToString:@"未分类"];
}
static NSArray<NSString *> *LGCategoryNames(void) {
    NSMutableArray<NSString *> *result = [NSMutableArray new];
    for (id item in [NSUserDefaults.standardUserDefaults arrayForKey:LGCategoryListKey]) {
        NSString *name = LGTrimmedCategoryName(item);
        if (!name.length || LGReservedCategoryName(name)) continue;
        BOOL duplicate = NO;
        for (NSString *existing in result) {
            if ([existing caseInsensitiveCompare:name] == NSOrderedSame) { duplicate = YES; break; }
        }
        if (!duplicate) [result addObject:name];
    }
    return result;
}
static void LGSaveCategoryNames(NSArray<NSString *> *names) {
    [NSUserDefaults.standardUserDefaults setObject:names ?: @[] forKey:LGCategoryListKey];
}
static NSString *LGExistingCategoryName(NSString *name) {
    NSString *trimmed = LGTrimmedCategoryName(name);
    for (NSString *existing in LGCategoryNames()) {
        if ([existing caseInsensitiveCompare:trimmed] == NSOrderedSame) return existing;
    }
    return nil;
}
static NSString *LGCreateCategoryNamed(NSString *rawName) {
    NSString *name = LGTrimmedCategoryName(rawName);
    if (!name.length || LGReservedCategoryName(name)) return nil;
    NSString *existing = LGExistingCategoryName(name);
    if (existing) return existing;
    NSMutableArray<NSString *> *names = [LGCategoryNames() mutableCopy];
    [names addObject:name];
    LGSaveCategoryNames(names);
    return name;
}
static NSMutableDictionary<NSString *, NSString *> *LGCategoryAssignmentMap(void) {
    NSArray<NSString *> *categories = LGCategoryNames();
    NSMutableDictionary<NSString *, NSString *> *result = [NSMutableDictionary new];
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:LGCategoryAssignmentsKey];
    for (id folder in saved) {
        id category = saved[folder];
        if ([folder isKindOfClass:NSString.class] && [category isKindOfClass:NSString.class] &&
            [categories containsObject:category]) {
            result[folder] = category;
        }
    }
    return result;
}
static void LGSaveCategoryAssignmentMap(NSDictionary<NSString *, NSString *> *map) {
    [NSUserDefaults.standardUserDefaults setObject:map ?: @{} forKey:LGCategoryAssignmentsKey];
}
static void LGAssignCategoryToFolders(NSString *category, NSArray<NSString *> *folders) {
    NSMutableDictionary<NSString *, NSString *> *map = LGCategoryAssignmentMap();
    for (NSString *folder in folders) {
        if (!folder.length) continue;
        if (category.length) map[folder] = category;
        else [map removeObjectForKey:folder];
    }
    LGSaveCategoryAssignmentMap(map);
}
// nil means 全部; LGUncategorizedFilter means 未分类; anything else must still
// be a live category, otherwise a deleted category would strand the grid empty.
static NSString *LGSelectedCategoryFilter(void) {
    NSString *selected = [NSUserDefaults.standardUserDefaults stringForKey:LGSelectedCategoryKey];
    if ([selected isEqualToString:LGUncategorizedFilter]) return selected;
    if (selected.length && [LGCategoryNames() containsObject:selected]) return selected;
    return nil;
}
static void LGSetSelectedCategoryFilter(NSString *filter) {
    if (filter.length) [NSUserDefaults.standardUserDefaults setObject:filter forKey:LGSelectedCategoryKey];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:LGSelectedCategoryKey];
}
static void LGPromptForCategoryName(UIViewController *presenter, NSString *title, NSString *initial,
                                    void (^completion)(NSString *name)) {
    if (!presenter) return;
    if (presenter.presentedViewController) {
        // An action sheet may still be dismissing; one retry is enough for that,
        // and a genuinely presented controller should not be fought over.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!presenter.presentedViewController) LGPromptForCategoryName(presenter, title, initial, completion);
        });
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
        message:@"「全部」和「未分类」是固定入口，不能用作分类名。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = initial;
        field.placeholder = @"比如：影音";
        field.returnKeyType = UIReturnKeyDone;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = LGTrimmedCategoryName(alert.textFields.firstObject.text);
        if (!name.length || LGReservedCategoryName(name)) {
            UIAlertController *error = [UIAlertController alertControllerWithTitle:@"这个名称不能用"
                message:@"分类名不能为空，也不能是「全部」或「未分类」。"
                preferredStyle:UIAlertControllerStyleAlert];
            [error addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (!presenter.presentedViewController) [presenter presentViewController:error animated:YES completion:nil];
            });
            return;
        }
        if (completion) completion(name);
    }]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

static id LGGet(id object, NSString *selector) {
    SEL sel = NSSelectorFromString(selector);
    return [object respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(object, sel) : nil;
}
static NSString *LGLogPath(void) {
    NSURL *library = [NSFileManager.defaultManager URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject;
    return [library URLByAppendingPathComponent:@"Logs/LCGridLayout.log"].path;
}
static void LGLog(NSString *message) {
    NSLog(@"[LCGridLayout] %@", message);
    NSURL *url = [NSURL fileURLWithPath:LGLogPath()];
    [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *data = [[NSString stringWithFormat:@"%@ pid=%d %@\n", NSDate.date, getpid(), message] dataUsingEncoding:NSUTF8StringEncoding];
    // Bounded, plugin-owned log only; no application names or container paths.
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nil];
    if (!attrs || [attrs fileSize] > 131072) { [data writeToURL:url atomically:YES]; return; }
    NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:url.path];
    @try { [file seekToEndOfFile]; [file writeData:data]; [file closeFile]; } @catch (__unused NSException *e) {}
}
static NSString *LGDetectedVersion;

// Numeric semantic-version comparison; "3.8.11" > "3.8.2" > "3.8.0".
static BOOL LGVersionAtLeast(NSString *version, NSString *minimum) {
    NSArray<NSString *> *have = [version componentsSeparatedByString:@"."];
    NSArray<NSString *> *need = [minimum componentsSeparatedByString:@"."];
    NSUInteger count = MAX(have.count, need.count);
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger a = i < have.count ? have[i].integerValue : 0;
        NSInteger b = i < need.count ? need[i].integerValue : 0;
        if (a != b) return a > b;
    }
    return YES;
}

static BOOL LGHost(void) {
    // Runtime host state is essential: guest processes may also contain LC frameworks.
    Class defaults = NSUserDefaults.class;
    SEL liveProcess = NSSelectorFromString(@"isLiveProcess");
    if (![defaults respondsToSelector:liveProcess] ||
        ![defaults respondsToSelector:NSSelectorFromString(@"lcGuestAppId")]) return NO;
    if (((BOOL (*)(id, SEL))objc_msgSend)(defaults, liveProcess)) return NO;
    if (LGGet(defaults, @"lcGuestAppId") != nil) return NO;
    NSBundle *bundle = LGGet(defaults, @"lcMainBundle");
    NSString *version = bundle.infoDictionary[@"CFBundleShortVersionString"];
    // Accept 3.8.0 and every later release/nightly (3.8.2, 3.8.11, 3.9.x, ...).
    // The APIs this plugin relies on (LCUtils, generateIconForBundleURL:,
    // livecontainer-launch, LCLoadTweaksToSelf) are unchanged across 3.8.x.
    if (![version isKindOfClass:NSString.class] || !LGVersionAtLeast(version, @"3.8.0")) return NO;
    LGDetectedVersion = version;
    return NSClassFromString(@"LCUtils") != Nil;
}
static NSDictionary *LGPlist(NSURL *url) {
    return [NSDictionary dictionaryWithContentsOfURL:url];
}
typedef NS_ENUM(NSInteger, LGEntryState) {
    LGEntryStateOK,
    LGEntryStateHidden,
    LGEntryStateDamaged
};
// Single source of truth for "may this app be shown / launched from the grid".
// Damaged or ambiguous metadata fails closed.
static LGEntryState LGStateFor(NSDictionary *info, NSDictionary *meta, BOOL metaOnDisk) {
    if (!info || (metaOnDisk && !meta)) return LGEntryStateDamaged;
    if ([info[@"isHidden"] boolValue] || [meta[@"isHidden"] boolValue]) return LGEntryStateHidden;
    return LGEntryStateOK;
}
static LGEntryState LGEntryStateFor(NSURL *url) {
    NSURL *metaURL = [url URLByAppendingPathComponent:@"LCAppInfo.plist"];
    return LGStateFor(LGPlist([url URLByAppendingPathComponent:@"Info.plist"]),
                      LGPlist(metaURL),
                      [NSFileManager.defaultManager fileExistsAtPath:metaURL.path]);
}

// Version is derived from the dylib's own file name (e.g. LCGridLayout_v4.dylib),
// so the log always names the build that is actually loaded.
static NSString *LGLoadedName(void) {
    Dl_info info;
    if (dladdr((const void *)&LGLoadedName, &info) && info.dli_fname) {
        return [NSString stringWithUTF8String:info.dli_fname].lastPathComponent;
    }
    return @"LCGridLayout";
}

static NSString *LGBackgroundPath(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [support URLByAppendingPathComponent:@"LCGridLayout" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:@"background.jpg"].path;
}

static NSUserDefaults *LGAppGroupDefaults(void) {
    NSString *groupID = LGGet(NSClassFromString(@"LCSharedUtils"), @"appGroupID");
    if (![groupID isKindOfClass:NSString.class] || groupID.length == 0) return nil;
    return [[NSUserDefaults alloc] initWithSuiteName:groupID];
}

@interface LGEntry : NSObject
@property(nonatomic, strong) NSURL *url;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSString *folder;
@property(nonatomic, copy) NSString *bundleId;
@property(nonatomic, copy) NSString *category;
@property(nonatomic, strong) NSDate *addedDate;
@property(nonatomic, strong) NSDate *lastLaunchedDate;
@property(nonatomic) BOOL locked;
@property(nonatomic) BOOL shared;
@property(nonatomic) BOOL hidden;
@end
@implementation LGEntry
@end

static NSUInteger LGCountHidden, LGCountAmbiguous, LGCountDamaged;

static NSArray<LGEntry *> *LGReadApps(BOOL includeHidden) {
    NSFileManager *fm = NSFileManager.defaultManager;
    LGCountHidden = LGCountAmbiguous = LGCountDamaged = 0;
    NSURL *docs = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
    NSMutableArray<NSURL *> *roots = [NSMutableArray arrayWithObject:[docs URLByAppendingPathComponent:@"Applications"]];
    NSURL *group = LGGet(NSClassFromString(@"LCSharedUtils"), @"appGroupPath");
    if (!group) group = [fm containerURLForSecurityApplicationGroupIdentifier:@"group.com.SideStore.SideStore"];
    if (group) [roots addObject:[group URLByAppendingPathComponent:@"LiveContainer/Applications"]];
    NSDictionary<NSString *, NSString *> *categoryAssignments = LGCategoryAssignmentMap();
    NSMutableArray<LGEntry *> *result = [NSMutableArray new];
    NSMutableSet *seenPaths = [NSMutableSet new];
    NSMutableSet *ambiguousFolders = [NSMutableSet new];
    NSMutableSet *seenFolders = [NSMutableSet new];
    for (NSUInteger rootIndex = 0; rootIndex < roots.count; rootIndex++) {
        NSURL *root = roots[rootIndex];
        BOOL shared = rootIndex > 0;
        for (NSURL *url in [fm contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) {
            if (![url.pathExtension isEqual:@"app"] || [seenPaths containsObject:url.URLByResolvingSymlinksInPath.path]) continue;
            [seenPaths addObject:url.URLByResolvingSymlinksInPath.path];
            if ([seenFolders containsObject:url.lastPathComponent]) [ambiguousFolders addObject:url.lastPathComponent];
            [seenFolders addObject:url.lastPathComponent];
            NSURL *metaURL = [url URLByAppendingPathComponent:@"LCAppInfo.plist"];
            NSDictionary *info = LGPlist([url URLByAppendingPathComponent:@"Info.plist"]);
            NSDictionary *meta = LGPlist(metaURL);
            // Fail closed for damaged or ambiguous metadata, but count the reason so
            // the user can tell why an app visible in the native list is missing here.
            LGEntryState state = LGStateFor(info, meta, [fm fileExistsAtPath:metaURL.path]);
            if (state == LGEntryStateDamaged) { LGCountDamaged++; continue; }
            if (state == LGEntryStateHidden) {
                LGCountHidden++;
                if (!includeHidden) continue;
            }
            LGEntry *entry = [LGEntry new];
            entry.url = url;
            entry.folder = url.lastPathComponent;
            entry.bundleId = info[@"CFBundleIdentifier"];
            entry.category = categoryAssignments[entry.folder];
            entry.shared = shared;
            entry.hidden = (state == LGEntryStateHidden);
            entry.locked = [meta[@"isLocked"] boolValue];
            entry.name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: entry.folder.stringByDeletingPathExtension;
            if (![entry.name isKindOfClass:NSString.class]) entry.name = entry.folder;
            // LiveContainer stamps installationDate into LCAppInfo.plist at
            // install time; that is the authoritative added time and what the
            // native list sorts by. Folder timestamps are only a fallback:
            // LC extracts IPAs with ARCHIVE_EXTRACT_TIME, so the .app folder
            // can carry the IPA's packaging time instead of the install time.
            id lastLaunched = meta[@"lastLaunched"];
            if ([lastLaunched isKindOfClass:NSDate.class]) entry.lastLaunchedDate = lastLaunched;
            id installationDate = meta[@"installationDate"];
            if ([installationDate isKindOfClass:NSDate.class]) {
                entry.addedDate = installationDate;
            } else {
                NSDictionary *attrs = [fm attributesOfItemAtPath:url.path error:nil];
                entry.addedDate = attrs[NSFileCreationDate] ?: attrs[NSFileModificationDate];
            }
            [result addObject:entry];
        }
    }
    // The native launch route identifies a folder, not its storage root. Do not
    // offer ambiguous folders that could open a different local/shared app.
    NSUInteger beforeFilter = result.count;
    [result filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(LGEntry *entry, NSDictionary *bindings) {
        return ![ambiguousFolders containsObject:entry.folder];
    }]];
    LGCountAmbiguous = beforeFilter - result.count;
    NSArray<NSString *> *savedOrder = [NSUserDefaults.standardUserDefaults arrayForKey:LGOrder];
    NSMutableDictionary<NSString *, NSNumber *> *rank = [NSMutableDictionary new];
    for (NSString *folder in savedOrder) {
        if ([folder isKindOfClass:NSString.class]) rank[folder] = @(rank.count);
    }
    NSString *sortMode = LGCurrentSortMode();
    [result sortUsingComparator:^NSComparisonResult(LGEntry *a, LGEntry *b) {
        if (a.hidden != b.hidden) return a.hidden ? NSOrderedDescending : NSOrderedAscending;
        if ([sortMode isEqualToString:@"name"] || [sortMode isEqualToString:@"nameDesc"]) {
            NSComparisonResult byName = [a.name localizedStandardCompare:b.name];
            if (byName != NSOrderedSame) {
                if ([sortMode isEqualToString:@"nameDesc"]) {
                    return byName == NSOrderedAscending ? NSOrderedDescending : NSOrderedAscending;
                }
                return byName;
            }
            return [a.folder localizedStandardCompare:b.folder];
        }
        if ([sortMode isEqualToString:@"lastLaunched"]) {
            // Same source as the native list: LCAppInfo.plist lastLaunched.
            // Never-launched apps go after launched ones, by name.
            if ((a.lastLaunchedDate == nil) != (b.lastLaunchedDate == nil)) {
                return a.lastLaunchedDate ? NSOrderedAscending : NSOrderedDescending;
            }
            if (a.lastLaunchedDate && b.lastLaunchedDate) {
                NSComparisonResult byDate = [a.lastLaunchedDate compare:b.lastLaunchedDate];
                if (byDate != NSOrderedSame) {
                    return byDate == NSOrderedAscending ? NSOrderedDescending : NSOrderedAscending;
                }
            }
            return [a.name localizedStandardCompare:b.name];
        }
        if ([sortMode isEqualToString:@"addedDesc"] || [sortMode isEqualToString:@"addedAsc"]) {
            NSDate *dateA = a.addedDate ?: NSDate.distantPast;
            NSDate *dateB = b.addedDate ?: NSDate.distantPast;
            NSComparisonResult byDate = [dateA compare:dateB];
            if (byDate != NSOrderedSame) {
                if ([sortMode isEqualToString:@"addedDesc"]) {
                    return byDate == NSOrderedAscending ? NSOrderedDescending : NSOrderedAscending;
                }
                return byDate;
            }
            return [a.name localizedStandardCompare:b.name];
        }
        NSNumber *rankA = rank[a.folder], *rankB = rank[b.folder];
        if (rankA && rankB) return rankA.integerValue < rankB.integerValue ? NSOrderedAscending : NSOrderedDescending;
        if (rankA) return NSOrderedAscending;
        if (rankB) return NSOrderedDescending;
        return [a.name localizedStandardCompare:b.name];
    }];
    return result;
}

// Cheap first-paint icon straight from the bundle (no IconServices rendering).
static UIImage *LGFastIcon(LGEntry *entry) {
    for (NSString *name in @[@"AppIcon60x60@3x.png", @"AppIcon60x60@2x.png", @"AppIcon76x76@2x~ipad.png", @"AppIcon76x76@1x~ipad.png"]) {
        UIImage *image = [UIImage imageWithContentsOfFile:[entry.url URLByAppendingPathComponent:name].path];
        if (image) return image;
    }
    return nil;
}


#pragma mark - Batch categorization

// Classifying 60+ apps one long-press at a time would be miserable, so the
// main entry is a checklist: search, tick several apps, put them in a
// category, then keep going without leaving the sheet.
@interface LGBatchCategoryController : UITableViewController <UISearchResultsUpdating>
@property(nonatomic, strong) NSArray<LGEntry *> *entries;
@property(nonatomic, strong) NSArray<LGEntry *> *visibleEntries;
@property(nonatomic, strong) NSMutableSet<NSString *> *selectedFolders;
@property(nonatomic, strong) NSCache<NSString *, UIImage *> *gridIcons;
@property(nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *thumbnails;
@property(nonatomic, strong) UIBarButtonItem *selectionItem;
@property(nonatomic, strong) UIBarButtonItem *assignItem;
@property(nonatomic, copy) void (^onFinish)(void);
- (instancetype)initWithEntries:(NSArray<LGEntry *> *)entries icons:(NSCache<NSString *, UIImage *> *)icons;
@end

@implementation LGBatchCategoryController
- (instancetype)initWithEntries:(NSArray<LGEntry *> *)entries icons:(NSCache<NSString *, UIImage *> *)icons {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        // Name order here regardless of the grid's sort mode: this list is for
        // finding apps, and a stable A-Z is what scanning wants.
        _entries = [entries sortedArrayUsingComparator:^NSComparisonResult(LGEntry *a, LGEntry *b) {
            NSComparisonResult byName = [a.name localizedStandardCompare:b.name];
            return byName != NSOrderedSame ? byName : [a.folder localizedStandardCompare:b.folder];
        }];
        _visibleEntries = _entries;
        _selectedFolders = [NSMutableSet new];
        _gridIcons = icons;
        _thumbnails = [NSMutableDictionary new];
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"批量归类";
    self.tableView.rowHeight = 56;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"完成" style:UIBarButtonItemStyleDone
                                        target:self action:@selector(finish)];
    self.assignItem = [[UIBarButtonItem alloc] initWithTitle:@"归入…" style:UIBarButtonItemStyleDone
                                                       target:self action:@selector(showAssignActions)];
    self.navigationItem.rightBarButtonItem = self.assignItem;
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"搜应用名、分类，或「未分类」";
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    UIBarButtonItem *selectAll =
        [[UIBarButtonItem alloc] initWithTitle:@"全选当前" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(selectAllVisible)];
    UIBarButtonItem *clear =
        [[UIBarButtonItem alloc] initWithTitle:@"清空" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(clearSelection)];
    self.selectionItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
    self.selectionItem.enabled = NO;
    UIBarButtonItem *flexible = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    UIBarButtonItem *flexible2 = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    self.toolbarItems = @[selectAll, flexible, self.selectionItem, flexible2, clear];
    [self updateSelectionUI];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setToolbarHidden:NO animated:animated];
}
- (void)finish {
    void (^finish)(void) = self.onFinish;
    [self dismissViewControllerAnimated:YES completion:^{ if (finish) finish(); }];
}
- (void)updateSelectionUI {
    self.selectionItem.title = [NSString stringWithFormat:@"已选 %lu 个", (unsigned long)self.selectedFolders.count];
    self.assignItem.enabled = self.selectedFolders.count > 0;
}
- (void)applySearchText:(NSString *)rawQuery {
    NSString *query = [rawQuery stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    if (!query.length) {
        self.visibleEntries = self.entries;
    } else {
        self.visibleEntries = [self.entries filteredArrayUsingPredicate:
            [NSPredicate predicateWithBlock:^BOOL(LGEntry *entry, NSDictionary *bindings) {
                return [entry.name localizedCaseInsensitiveContainsString:query] ||
                       [(entry.category ?: @"未分类") localizedCaseInsensitiveContainsString:query] ||
                       [entry.bundleId localizedCaseInsensitiveContainsString:query];
            }]];
    }
    [self.tableView reloadData];
    [self updateSelectionUI];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self applySearchText:searchController.searchBar.text];
}
- (void)selectAllVisible {
    for (LGEntry *entry in self.visibleEntries) [self.selectedFolders addObject:entry.folder];
    [self.tableView reloadData];
    [self updateSelectionUI];
}
- (void)clearSelection {
    [self.selectedFolders removeAllObjects];
    [self.tableView reloadData];
    [self updateSelectionUI];
}
- (UIImage *)thumbnailForEntry:(LGEntry *)entry {
    UIImage *cached = self.thumbnails[entry.folder];
    if (cached) return cached;
    NSInteger style = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0;
    UIImage *source = [self.gridIcons objectForKey:[NSString stringWithFormat:@"%@:%ld", entry.url.path, (long)style]];
    if (!source) source = LGFastIcon(entry);
    if (!source) {
        source = [[UIImage systemImageNamed:@"app.fill"] imageWithTintColor:UIColor.systemGrayColor
                                                              renderingMode:UIImageRenderingModeAlwaysOriginal];
    }
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(38, 38)];
    UIImage *thumbnail = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [source drawInRect:CGRectMake(0, 0, 38, 38)];
    }];
    self.thumbnails[entry.folder] = thumbnail;
    return thumbnail;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.visibleEntries.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BatchApp"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"BatchApp"];
    LGEntry *entry = self.visibleEntries[indexPath.row];
    cell.textLabel.text = entry.name;
    cell.detailTextLabel.text = entry.category ?: @"未分类";
    cell.detailTextLabel.textColor = entry.category.length ? UIColor.systemBlueColor : UIColor.secondaryLabelColor;
    cell.imageView.image = [self thumbnailForEntry:entry];
    cell.imageView.layer.cornerRadius = 8;
    cell.imageView.clipsToBounds = YES;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.accessoryType = [self.selectedFolders containsObject:entry.folder]
        ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    LGEntry *entry = self.visibleEntries[indexPath.row];
    if ([self.selectedFolders containsObject:entry.folder]) [self.selectedFolders removeObject:entry.folder];
    else [self.selectedFolders addObject:entry.folder];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
    [self updateSelectionUI];
}
- (void)applyCategory:(NSString *)category {
    NSArray<NSString *> *folders = self.selectedFolders.allObjects;
    LGAssignCategoryToFolders(category, folders);
    for (LGEntry *entry in self.entries) {
        if ([self.selectedFolders containsObject:entry.folder]) entry.category = category;
    }
    [self.selectedFolders removeAllObjects];
    // Re-run the current search: apps just filed away drop out of a 未分类
    // search, which is exactly the shrinking to-do list the user wants.
    [self applySearchText:self.navigationItem.searchController.searchBar.text];
}
- (void)showAssignActions {
    if (!self.selectedFolders.count || self.presentedViewController) return;
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"把 %lu 个应用归入", (unsigned long)self.selectedFolders.count]
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    for (NSString *category in LGCategoryNames()) {
        [sheet addAction:[UIAlertAction actionWithTitle:category style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) { [weakSelf applyCategory:category]; }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"新建分类…" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                LGPromptForCategoryName(weakSelf, @"新建分类", nil, ^(NSString *name) {
                    NSString *category = LGCreateCategoryNamed(name);
                    if (category) [weakSelf applyCategory:category];
                });
            });
        }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"未分类" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [weakSelf applyCategory:nil]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.assignItem;
    [self presentViewController:sheet animated:YES completion:nil];
}
@end

#pragma mark - Category management

@interface LGCategoryManagerController : UITableViewController
@property(nonatomic, strong) NSArray<LGEntry *> *entries;
@property(nonatomic, strong) NSMutableArray<NSString *> *categories;
@property(nonatomic, copy) void (^onFinish)(void);
- (instancetype)initWithEntries:(NSArray<LGEntry *> *)entries;
@end

@implementation LGCategoryManagerController
- (instancetype)initWithEntries:(NSArray<LGEntry *> *)entries {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _entries = entries;
        _categories = [LGCategoryNames() mutableCopy];
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"管理分类";
    self.tableView.rowHeight = 56;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"完成" style:UIBarButtonItemStyleDone
                                        target:self action:@selector(finish)];
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                         target:self action:@selector(addCategory)];
    self.navigationItem.rightBarButtonItems = @[add, self.editButtonItem];
    [self updateEmptyState];
}
- (void)finish {
    void (^finish)(void) = self.onFinish;
    [self dismissViewControllerAnimated:YES completion:^{ if (finish) finish(); }];
}
- (void)updateEmptyState {
    if (self.categories.count) {
        self.tableView.backgroundView = nil;
        return;
    }
    UILabel *empty = [UILabel new];
    empty.text = @"还没有分类\n点右上角 ＋ 新建，或去「批量归类」里边选边建";
    empty.numberOfLines = 0;
    empty.textAlignment = NSTextAlignmentCenter;
    empty.textColor = UIColor.secondaryLabelColor;
    self.tableView.backgroundView = empty;
}
- (NSUInteger)countForCategory:(NSString *)category {
    NSUInteger count = 0;
    for (LGEntry *entry in self.entries) if ([entry.category isEqualToString:category]) count++;
    return count;
}
- (void)showMessage:(NSString *)title {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.presentedViewController) [self presentViewController:alert animated:YES completion:nil];
    });
}
- (void)addCategory {
    __weak typeof(self) weakSelf = self;
    LGPromptForCategoryName(self, @"新建分类", nil, ^(NSString *name) {
        if (LGExistingCategoryName(name)) {
            [weakSelf showMessage:[NSString stringWithFormat:@"「%@」已经有了", LGExistingCategoryName(name)]];
            return;
        }
        NSString *category = LGCreateCategoryNamed(name);
        if (!category) return;
        weakSelf.categories = [LGCategoryNames() mutableCopy];
        [weakSelf updateEmptyState];
        [weakSelf.tableView reloadData];
    });
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.categories.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Category"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Category"];
    NSString *category = self.categories[indexPath.row];
    cell.textLabel.text = category;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu 个应用 · 点按改名，编辑可排序或删除",
                                 (unsigned long)[self countForCategory:category]];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.showsReorderControl = YES;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.editing) return;
    NSString *old = self.categories[indexPath.row];
    __weak typeof(self) weakSelf = self;
    LGPromptForCategoryName(self, @"分类改名", old, ^(NSString *name) {
        if ([name isEqualToString:old]) return;
        if (LGExistingCategoryName(name)) {
            [weakSelf showMessage:[NSString stringWithFormat:@"「%@」已经有了", LGExistingCategoryName(name)]];
            return;
        }
        // Read assignments before the list changes: the map drops categories
        // that are no longer in the list, so order matters here.
        NSMutableDictionary<NSString *, NSString *> *map = LGCategoryAssignmentMap();
        for (NSString *folder in map.allKeys) {
            if ([map[folder] isEqualToString:old]) map[folder] = name;
        }
        NSUInteger index = [weakSelf.categories indexOfObject:old];
        if (index == NSNotFound) return;
        weakSelf.categories[index] = name;
        LGSaveCategoryNames(weakSelf.categories);
        LGSaveCategoryAssignmentMap(map);
        for (LGEntry *entry in weakSelf.entries) {
            if ([entry.category isEqualToString:old]) entry.category = name;
        }
        if ([LGSelectedCategoryFilter() isEqualToString:name] ||
            [[NSUserDefaults.standardUserDefaults stringForKey:LGSelectedCategoryKey] isEqualToString:old]) {
            LGSetSelectedCategoryFilter(name);
        }
        [weakSelf.tableView reloadData];
    });
}
- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath { return YES; }
- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)source toIndexPath:(NSIndexPath *)destination {
    NSString *category = self.categories[source.row];
    [self.categories removeObjectAtIndex:source.row];
    [self.categories insertObject:category atIndex:destination.row];
    LGSaveCategoryNames(self.categories);
}
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
    forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    NSString *category = self.categories[indexPath.row];
    NSUInteger count = [self countForCategory:category];
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"删除分类「%@」？", category]
        message:[NSString stringWithFormat:@"里面的 %lu 个应用会变成未分类，应用本身不受影响。", (unsigned long)count]
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        [weakSelf.tableView reloadData];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSMutableDictionary<NSString *, NSString *> *map = LGCategoryAssignmentMap();
        for (NSString *folder in map.allKeys) {
            if ([map[folder] isEqualToString:category]) [map removeObjectForKey:folder];
        }
        [weakSelf.categories removeObject:category];
        LGSaveCategoryNames(weakSelf.categories);
        LGSaveCategoryAssignmentMap(map);
        for (LGEntry *entry in weakSelf.entries) {
            if ([entry.category isEqualToString:category]) entry.category = nil;
        }
        if ([[NSUserDefaults.standardUserDefaults stringForKey:LGSelectedCategoryKey] isEqualToString:category]) {
            LGSetSelectedCategoryFilter(nil);
        }
        [weakSelf updateEmptyState];
        [weakSelf.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

// LiveContainer 3.8.x can show its own search field in the navigation area.
// Walking the window (skipping our overlay) lets us avoid stacking a second one.
static BOOL LGIsSearchField(UIView *view) {
    if ([view isKindOfClass:UISearchBar.class]) return YES;
    NSString *name = NSStringFromClass(view.class);
    return [name containsString:@"SearchField"] || [name containsString:@"SearchBar"];
}
static void LGCollectSearchFields(UIView *view, UIView *skip, NSMutableArray<NSValue *> *result) {
    if (!view || view == skip || view.hidden || view.alpha < 0.01) return;
    if (LGIsSearchField(view) && view.window) {
        [result addObject:[NSValue valueWithCGRect:[view convertRect:view.bounds toView:nil]]];
        return;
    }
    for (UIView *sub in view.subviews) LGCollectSearchFields(sub, skip, result);
}


// While the grid is active the native chrome must not show through: the
// "App" title sits in the navigation bar (above our overlay, so the panel
// cannot cover it) and the native search field would stack over ours.
// Hide both in grid mode, restore in native mode. Re-applied every tick
// because SwiftUI may rebuild them.
static void LGSetNativeChromeHidden(UIView *view, UIView *skip, BOOL hidden) {
    if (!view || view == skip) return;
    if (LGIsSearchField(view)) { view.hidden = hidden; return; }
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        CGRect inWindow = [view convertRect:view.bounds toView:nil];
        if (inWindow.origin.y < 160 && [label.text isEqualToString:@"App"]) {
            view.hidden = hidden;
            return;
        }
    }
    for (UIView *sub in view.subviews) LGSetNativeChromeHidden(sub, skip, hidden);
}

@interface LGPassView : UIView
@end
@implementation LGPassView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

@interface LGCell : UICollectionViewCell
@property(nonatomic, strong) UIImageView *icon;
@property(nonatomic, strong) UILabel *label;
@property(nonatomic, strong) UIImageView *lock;
@property(nonatomic) BOOL showName;
@property(nonatomic) BOOL locked;
@end
@implementation LGCell
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _icon = [UIImageView new];
        _icon.contentMode = UIViewContentModeScaleAspectFit;
        _icon.clipsToBounds = YES;
        _icon.layer.cornerCurve = kCACornerCurveContinuous;
        _label = [UILabel new];
        _label.font = [UIFont systemFontOfSize:12];
        _label.textColor = UIColor.labelColor;
        _label.textAlignment = NSTextAlignmentCenter;
        _label.lineBreakMode = NSLineBreakByTruncatingTail;
        _lock = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill"]];
        _lock.contentMode = UIViewContentModeCenter;
        _lock.tintColor = UIColor.whiteColor;
        _lock.backgroundColor = [UIColor colorWithWhite:0 alpha:0.62];
        _lock.layer.cornerRadius = 9;
        _lock.clipsToBounds = YES;
        _lock.hidden = YES;
        [self.contentView addSubview:_icon];
        [self.contentView addSubview:_lock];
        [self.contentView addSubview:_label];
        self.backgroundColor = UIColor.clearColor;
        self.contentView.backgroundColor = UIColor.clearColor;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}
- (void)setLocked:(BOOL)locked {
    _locked = locked;
    self.lock.hidden = !locked;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat size = MIN(60, MAX(44, self.bounds.size.width - 12));
    _icon.frame = CGRectMake((self.bounds.size.width-size)/2, 6, size, size);
    _icon.layer.cornerRadius = size * 0.2237;
    _lock.frame = CGRectMake(CGRectGetMaxX(_icon.frame)-19, CGRectGetMaxY(_icon.frame)-19, 18, 18);
    _label.frame = CGRectMake(1, size+11, self.bounds.size.width-2, 18);
    _label.hidden = !self.showName;
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.contentView.alpha = highlighted ? 0.55 : 1;
}
@end

@interface LGGridController : UIViewController <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UISearchBarDelegate, PHPickerViewControllerDelegate, UIGestureRecognizerDelegate>
@property(nonatomic, strong) UIView *panel;
@property(nonatomic, strong) UIImageView *backgroundView;
@property(nonatomic, strong) UIView *dimView;
@property(nonatomic, strong) UICollectionView *collection;
@property(nonatomic, strong) UISearchBar *search;
@property(nonatomic, strong) UIScrollView *categoryBar;
@property(nonatomic, strong) UIButton *categoryManageButton;
@property(nonatomic, strong) UIStackView *bar;
@property(nonatomic, strong) UIButton *returnButton;
@property(nonatomic, strong) UILabel *empty;
@property(nonatomic, strong) NSArray<LGEntry *> *entries;
@property(nonatomic, strong) NSArray<LGEntry *> *filtered;
@property(nonatomic, strong) NSCache<NSString *, UIImage *> *icons;
@property(nonatomic) BOOL nativeMode;
@property(nonatomic) BOOL wasAway;
@property(nonatomic) BOOL hiddenUnlocked;
@property(nonatomic) BOOL draggingCell;
@property(nonatomic) BOOL moved;
@property(nonatomic) BOOL menuShown;
@property(nonatomic) NSInteger menuToken;
@property(nonatomic, strong) UILabel *footer;
@property(nonatomic, strong) UILongPressGestureRecognizer *longPress;
@property(nonatomic, strong) NSIndexPath *pressIndexPath;
@property(nonatomic, strong) LGEntry *pressEntry;
@property(nonatomic) CGPoint pressStart;
@property(nonatomic) BOOL hadNativeTopSearch;
@property(nonatomic) CGFloat lastTopInset;
@property(nonatomic) CGFloat lastCategoryBarWidth;
@property(nonatomic) UIEdgeInsets lastSafeInsets;
@property(nonatomic, strong) NSMutableSet<NSString *> *pendingIcons;
@property(nonatomic, strong) id nativeSearchObserver;
- (CGFloat)lgTopInset;
- (void)lgSyncLayout;
- (void)refresh;
@end

@implementation LGGridController
- (void)loadView {
    self.view = [LGPassView new];
    self.view.backgroundColor = UIColor.clearColor;
    self.icons = [NSCache new];
    self.icons.countLimit = 150;
    self.pendingIcons = [NSMutableSet new];
    self.entries = @[];
    self.filtered = @[];
    self.panel = [UIView new];
    self.panel.backgroundColor = UIColor.systemBackgroundColor;
    self.panel.accessibilityViewIsModal = YES;
    [self.view addSubview:self.panel];
    // Background layers sit at the bottom of the panel so the whole page (including
    // the strip under the tab bar) stays opaque.
    self.backgroundView = [UIImageView new];
    self.backgroundView.contentMode = UIViewContentModeScaleAspectFill;
    self.backgroundView.clipsToBounds = YES;
    self.backgroundView.hidden = YES;
    [self.panel addSubview:self.backgroundView];
    self.dimView = [UIView new];
    self.dimView.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    self.dimView.userInteractionEnabled = NO;
    self.dimView.hidden = YES;
    [self.panel addSubview:self.dimView];
    UIButton *manage = [UIButton buttonWithType:UIButtonTypeSystem];
    [manage setImage:[UIImage systemImageNamed:@"arrow.uturn.backward"] forState:UIControlStateNormal];
    [manage setTitle:@" 恢复原生" forState:UIControlStateNormal];
    [manage addTarget:self action:@selector(showNative) forControlEvents:UIControlEventTouchUpInside];
    self.bar = [UIView new];
    self.bar.hidden = YES;
    self.search = [UISearchBar new];
    self.search.searchBarStyle = UISearchBarStyleMinimal;
    self.search.placeholder = @"搜索应用或分类";
    self.search.delegate = self;
    [self.panel addSubview:self.search];
    self.categoryBar = [UIScrollView new];
    self.categoryBar.showsHorizontalScrollIndicator = NO;
    self.categoryBar.alwaysBounceHorizontal = YES;
    self.categoryBar.clipsToBounds = YES;
    self.categoryBar.accessibilityLabel = @"分类筛选";
    [self.panel addSubview:self.categoryBar];
    self.categoryManageButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [self.categoryManageButton setTitle:@"归类" forState:UIControlStateNormal];
    self.categoryManageButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [self.categoryManageButton setTitleColor:UIColor.systemBlueColor forState:UIControlStateNormal];
    self.categoryManageButton.backgroundColor =
        [UIColor.secondarySystemBackgroundColor colorWithAlphaComponent:0.94];
    self.categoryManageButton.layer.cornerRadius = 16;
    self.categoryManageButton.layer.borderWidth = 0.5;
    self.categoryManageButton.layer.borderColor = UIColor.separatorColor.CGColor;
    self.categoryManageButton.accessibilityLabel = @"批量归类和管理分类";
    [self.categoryManageButton addTarget:self action:@selector(showCategoryActions)
                        forControlEvents:UIControlEventTouchUpInside];
    [self.panel addSubview:self.categoryManageButton];
    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    layout.minimumInteritemSpacing = 0;
    layout.minimumLineSpacing = 16;
    layout.sectionInset = UIEdgeInsetsMake(12, 12, 28, 12);
    self.collection = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    self.collection.backgroundColor = UIColor.clearColor;
    self.collection.alwaysBounceVertical = YES;
    self.collection.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.collection.dataSource = self;
    self.collection.delegate = self;
    [self.collection registerClass:LGCell.class forCellWithReuseIdentifier:@"App"];
    UIRefreshControl *refresh = [UIRefreshControl new];
    [refresh addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    self.collection.refreshControl = refresh;
    self.empty = [UILabel new];
    self.empty.text = @"没有可显示的应用\n隐藏应用和完整管理请打开原生列表";
    self.empty.numberOfLines = 0;
    self.empty.textColor = UIColor.secondaryLabelColor;
    self.empty.textAlignment = NSTextAlignmentCenter;
    self.collection.backgroundView = self.empty;
    [self.panel addSubview:self.collection];
    self.returnButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.returnButton.backgroundColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
    self.returnButton.tintColor = UIColor.whiteColor;
    self.returnButton.layer.cornerRadius = 28;
    self.returnButton.clipsToBounds = YES;
    self.returnButton.imageView.contentMode = UIViewContentModeScaleAspectFit;
    self.returnButton.accessibilityLabel = @"切换布局，长按打开设置";
    [self.returnButton addTarget:self action:@selector(toggleLayout) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.returnButton];

    UILongPressGestureRecognizer *buttonLongPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleFloatingButtonLongPress:)];
    buttonLongPress.minimumPressDuration = 0.4;
    buttonLongPress.cancelsTouchesInView = YES;
    [self.returnButton addGestureRecognizer:buttonLongPress];
    self.longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    self.longPress.minimumPressDuration = 0.3;
    [self.collection addGestureRecognizer:self.longPress];
    // Quick horizontal swipe on the grid itself flips category, following the
    // chip order (全部 -> categories -> 未分类) and wrapping at both ends.
    // It lives on the collection only, so swiping the chip bar still scrolls
    // the chips, and a slow long-press drag never looks like a swipe.
    for (NSNumber *direction in @[@(UISwipeGestureRecognizerDirectionLeft),
                                  @(UISwipeGestureRecognizerDirectionRight)]) {
        UISwipeGestureRecognizer *swipe =
            [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(handleCategorySwipe:)];
        swipe.direction = (UISwipeGestureRecognizerDirection)direction.unsignedIntegerValue;
        swipe.delegate = self;
        [self.collection addGestureRecognizer:swipe];
    }
    self.footer = [UILabel new];
    self.footer.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.footer.textColor = UIColor.secondaryLabelColor;
    self.footer.textAlignment = NSTextAlignmentCenter;
    self.footer.userInteractionEnabled = YES;
    UITapGestureRecognizer *footerTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(footerTapped:)];
    footerTap.numberOfTapsRequired = 3;
    [self.footer addGestureRecognizer:footerTap];
    [self.panel addSubview:self.footer];
    // LiveContainer may show its own search field at the top. Mirror its text into
    // our filter so typing there actually filters the grid (the native list is hidden).
    __weak typeof(self) weakSelf = self;
    self.nativeSearchObserver = [NSNotificationCenter.defaultCenter addObserverForName:UITextFieldTextDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        [weakSelf mirrorNativeSearchText:note.object];
    }];
    self.nativeMode = [NSUserDefaults.standardUserDefaults boolForKey:LGNative];
    [self applyMode];
    [self loadBackground];
    [self refresh];
}
- (CGFloat)lgTopInset {
    // Sit right below the navigation bar instead of trusting safeAreaInsets, which
    // can include the large-title area and leaves a visible gap. The SwiftUI
    // host may not sit inside a UINavigationController at all (LinkPass888
    // fork): navigationController is nil and safeAreaInsets.top is only the
    // status bar, which put our search bar under the floating toolbar pills.
    // So also look for a visible UINavigationBar anywhere in the window and
    // sit below the lowest one in the top area.
    CGFloat result = self.view.safeAreaInsets.top;
    UINavigationController *nav = self.navigationController;
    if (nav && !nav.navigationBarHidden && nav.navigationBar) {
        CGRect bar = [nav.navigationBar convertRect:nav.navigationBar.bounds toView:self.view];
        result = MAX(result, CGRectGetMaxY(bar));
    }
    UIWindow *window = self.view.window;
    if (window) {
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:window];
        while (stack.count) {
            UIView *view = stack.lastObject;
            [stack removeLastObject];
            if (view == self.view || view.hidden || view.alpha < 0.01) continue;
            if ([view isKindOfClass:UINavigationBar.class]) {
                CGRect bar = [view convertRect:view.bounds toView:self.view];
                CGFloat topInWindow = [self.view convertRect:bar toView:nil].origin.y;
                if (topInWindow < 220 && bar.size.height > 0) {
                    result = MAX(result, CGRectGetMaxY(bar));
                }
                continue;
            }
            [stack addObjectsFromArray:view.subviews];
        }
    }
    // Floor: the host toolbar row (floating pills) is ~44pt tall below the
    // status bar even when the large title is collapsed and no navigation
    // bar is measurable (scrolling the native list collapses it; switching
    // back then put our search bar under the pills). Never start above it.
    result = MAX(result, self.view.safeAreaInsets.top + 50);
    return MAX(0, result);
}
// Navigation bar large-title collapse changes geometry without changing our
// bounds, so viewDidLayoutSubviews never fires and the header keeps its old
// offset (the big blank above the toolbar). Re-layout when that geometry moves.
- (void)lgSyncLayout {
    if (self.view.window) LGSetNativeChromeHidden(self.view.window.rootViewController.view, self.view, !self.nativeMode);
    CGFloat top = [self lgTopInset];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    BOOL hasNativeSearch = !CGRectIsEmpty([self lgTopNativeSearchFrame]);
    if (fabs(top - self.lastTopInset) > 0.5 || !UIEdgeInsetsEqualToEdgeInsets(safe, self.lastSafeInsets) ||
        hasNativeSearch != self.hadNativeTopSearch) {
        [self.view setNeedsLayout];
    }
}
- (CGRect)lgTopNativeSearchFrame {
    UIWindow *window = self.view.window;
    if (!window) return CGRectZero;
    NSMutableArray<NSValue *> *frames = [NSMutableArray new];
    LGCollectSearchFields(window.rootViewController.view, self.view, frames);
    CGRect result = CGRectZero;
    for (NSValue *value in frames) {
        CGRect inSelf = [window convertRect:value.CGRectValue toView:self.view];
        if (inSelf.size.width < 60 || inSelf.size.height < 1) continue;
        CGFloat topInWindow = [self.view convertRect:inSelf toView:nil].origin.y;
        if (topInWindow > 220) continue;  // only the search field in the top area matters
        result = CGRectIsEmpty(result) ? inSelf : CGRectUnion(result, inSelf);
    }
    return result;
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // The overlay covers the whole host view (so nothing leaks through the
    // translucent tab bar); interactive content stays inside the safe area.
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    // Deterministic header: always our own search bar right below the host
    // toolbar row. The native title/search are hidden (see
    // LGSetNativeChromeHidden) and the opaque panel covers the full height,
    // so no native title, search field, or scrolled icons bleed through
    // regardless of the native large-title state.
    self.search.hidden = NO;
    // Fixed header position: right below the host toolbar row. Measuring the
    // navigation bar instead gave a huge blank when the native large title
    // was expanded (its bottom includes the title area we now hide).
    // NB: self.view.safeAreaInsets.top includes the native large-title area
    // (~190pt), which is exactly the blank we are removing. The window's
    // safe area is just the status bar; the toolbar row sits below it.
    CGFloat statusTop = self.view.window ? self.view.window.safeAreaInsets.top : 47;
    CGFloat top = statusTop + 52;
    self.lastTopInset = [self lgTopInset];
    self.lastSafeInsets = safe;
    self.hadNativeTopSearch = NO;
    CGFloat categoryY = top + 48;
    CGFloat panelTop = 0;
    self.panel.frame = CGRectMake(0, panelTop, w, MAX(0, h-panelTop));
    self.backgroundView.frame = self.panel.bounds;
    self.dimView.frame = self.panel.bounds;
    self.search.frame = CGRectMake(4, top-panelTop, MAX(0,w-8), 48);
    CGFloat manageWidth = 62;
    self.categoryBar.frame = CGRectMake(0, categoryY-panelTop, MAX(0, w-manageWidth-8), 44);
    self.categoryManageButton.frame = CGRectMake(MAX(0, w-manageWidth-12), categoryY-panelTop+6, manageWidth, 32);
    if (fabs(self.categoryBar.bounds.size.width - self.lastCategoryBarWidth) > 0.5) {
        self.lastCategoryBarWidth = self.categoryBar.bounds.size.width;
        [self reloadCategoryBar];  // first real layout / rotation: keep the selected chip visible
    }
    CGFloat footerHeight = MAX(24, self.footer.font.lineHeight + 2);
    CGFloat footerGap = 14;
    CGFloat footerY = MAX(0, h-panelTop-safe.bottom-footerHeight-footerGap);
    self.footer.frame = CGRectMake(0, footerY, w, footerHeight);
    CGFloat headerHeight = (categoryY - top) + 48;
    CGFloat collectionY = top+headerHeight-panelTop;
    CGRect frame = CGRectMake(0, collectionY, w, MAX(0, footerY-collectionY-2));
    BOOL resized = !CGSizeEqualToSize(self.collection.bounds.size, frame.size);
    self.collection.frame = frame;
    self.returnButton.frame = CGRectMake(MAX(8,w-safe.right-68), MAX(8,h-safe.bottom-68), 56, 56);
    if (resized) [self.collection.collectionViewLayout invalidateLayout];
}
- (void)applyMode {
    self.panel.hidden = self.nativeMode;
    if (self.view.window) LGSetNativeChromeHidden(self.view.window.rootViewController.view, self.view, !self.nativeMode);

    UIImage *icon = [UIImage systemImageNamed:
        self.nativeMode ? @"square.grid.3x3.fill" : @"list.bullet"];

    [self.returnButton setImage:icon forState:UIControlStateNormal];
    self.returnButton.hidden = NO;

    [NSUserDefaults.standardUserDefaults setBool:self.nativeMode forKey:LGNative];
}
- (void)showNative { [self.view endEditing:YES]; self.nativeMode = YES; [self applyMode]; }
- (void)showGrid { self.nativeMode = NO; [self applyMode]; [self refresh]; }
- (void)toggleLayout {
    if (self.nativeMode) {
        [self showGrid];
    } else {
        [self showNative];
    }
}

- (void)handleFloatingButtonLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;

    if (self.nativeMode) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
            message:@"如需进行设置，请先切换到宫格布局。"
            preferredStyle:UIAlertControllerStyleAlert];

        [alert addAction:[UIAlertAction actionWithTitle:@"知道了"
            style:UIAlertActionStyleDefault
            handler:nil]];

        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    [self showSettings];
}
- (void)refresh {
    self.entries = LGReadApps(self.hiddenUnlocked);
    // Keep the icon cache: clearing it forced every icon to be regenerated on each
    // tab switch, which is what made returning to this page stall for ~1s.
    [self reloadCategoryBar];
    [self filter];
    [self.collection.refreshControl endRefreshing];
    LGLog([NSString stringWithFormat:@"Loaded %lu app(s); skipped hidden=%lu ambiguous=%lu damaged=%lu",
           (unsigned long)self.entries.count, (unsigned long)LGCountHidden,
           (unsigned long)LGCountAmbiguous, (unsigned long)LGCountDamaged]);
}
- (void)filter {
    NSString *selected = LGSelectedCategoryFilter();
    NSString *query = [self.search.text stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    self.filtered = [self.entries filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(LGEntry *entry, NSDictionary *bindings) {
        if ([selected isEqualToString:LGUncategorizedFilter] && entry.category.length) return NO;
        if (selected.length && ![selected isEqualToString:LGUncategorizedFilter] &&
            ![entry.category isEqualToString:selected]) return NO;
        if (!query.length) return YES;
        return [entry.name localizedCaseInsensitiveContainsString:query] ||
               [(entry.category ?: @"未分类") localizedCaseInsensitiveContainsString:query] ||
               [entry.bundleId localizedCaseInsensitiveContainsString:query];
    }]];
    NSString *scope = !selected ? nil
        : [selected isEqualToString:LGUncategorizedFilter] ? @"未分类" : selected;
    if (query.length) {
        self.empty.text = [NSString stringWithFormat:@"没有找到「%@」\n可以搜应用名、分类名或 Bundle ID", query];
    } else if (scope) {
        self.empty.text = @"这个分类还没有应用\n点右上角「归类」，一次勾选多个应用放进来";
    } else {
        self.empty.text = @"没有可显示的应用\n隐藏应用和完整管理请打开原生列表";
    }
    self.empty.hidden = self.filtered.count != 0;
    NSString *fmt = [LGGet(NSUserDefaults.class, @"lcMainBundle") localizedStringForKey:@"lc.appList.appCounter" value:@"共 %lld 个 App" table:nil];
    if (![fmt isKindOfClass:NSString.class] || fmt.length == 0) fmt = @"共 %lld 个 App";
    NSString *counter = [NSString localizedStringWithFormat:fmt, (long long)self.filtered.count];
    self.footer.text = scope ? [NSString stringWithFormat:@"%@ · %@", scope, counter] : counter;
    [self.collection reloadData];
}

#pragma mark - Category bar and actions

- (void)reloadCategoryBar {
    for (UIView *subview in [self.categoryBar.subviews copy]) [subview removeFromSuperview];
    NSString *selected = LGSelectedCategoryFilter();
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary new];
    NSUInteger uncategorized = 0;
    for (LGEntry *entry in self.entries) {
        if (entry.category.length) counts[entry.category] = @(counts[entry.category].unsignedIntegerValue + 1);
        else uncategorized++;
    }
    NSMutableArray<NSArray *> *items = [NSMutableArray new];
    [items addObject:@[@"全部", @(self.entries.count), @""]];
    for (NSString *category in LGCategoryNames()) {
        [items addObject:@[category, counts[category] ?: @0, category]];
    }
    // 未分类 is the leftovers, not a destination: once real categories exist
    // it belongs after them, at the end of the bar.
    [items addObject:@[@"未分类", @(uncategorized), LGUncategorizedFilter]];
    UIFont *font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    CGFloat x = 12;
    CGRect selectedFrame = CGRectZero;
    for (NSArray *item in items) {
        NSString *filter = item[2];
        BOOL isSelected = selected ? [selected isEqualToString:filter] : filter.length == 0;
        NSString *title = [NSString stringWithFormat:@"%@  %@", item[0], item[1]];
        UIButton *chip = [UIButton buttonWithType:UIButtonTypeCustom];
        [chip setTitle:title forState:UIControlStateNormal];
        chip.titleLabel.font = font;
        chip.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        CGFloat textWidth = [title sizeWithAttributes:@{NSFontAttributeName: font}].width;
        CGFloat width = MIN(190, MAX(58, ceil(textWidth) + 28));
        chip.frame = CGRectMake(x, 6, width, 32);
        chip.layer.cornerRadius = 16;
        chip.layer.borderWidth = isSelected ? 0 : 0.5;
        chip.layer.borderColor = UIColor.separatorColor.CGColor;
        chip.backgroundColor = isSelected ? UIColor.systemBlueColor
            : [UIColor.secondarySystemBackgroundColor colorWithAlphaComponent:0.94];
        [chip setTitleColor:isSelected ? UIColor.whiteColor : UIColor.labelColor forState:UIControlStateNormal];
        chip.accessibilityLabel = [NSString stringWithFormat:@"分类 %@，%@ 个应用", item[0], item[1]];
        chip.accessibilityTraits = isSelected
            ? (UIAccessibilityTraitButton | UIAccessibilityTraitSelected) : UIAccessibilityTraitButton;
        objc_setAssociatedObject(chip, &LGCategoryFilterKey, filter, OBJC_ASSOCIATION_COPY_NONATOMIC);
        [chip addTarget:self action:@selector(categoryChipTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.categoryBar addSubview:chip];
        if (isSelected) selectedFrame = chip.frame;
        x += width + 8;
    }
    self.categoryBar.contentSize = CGSizeMake(MAX(x + 4, self.categoryBar.bounds.size.width), 44);
    if (!CGRectIsEmpty(selectedFrame) && self.categoryBar.bounds.size.width > 0) {
        [self.categoryBar scrollRectToVisible:CGRectInset(selectedFrame, -12, 0) animated:NO];
    }
}
- (void)categoryChipTapped:(UIButton *)sender {
    NSString *filter = objc_getAssociatedObject(sender, &LGCategoryFilterKey);
    LGSetSelectedCategoryFilter(filter.length ? filter : nil);
    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [haptic impactOccurred];
    [self reloadCategoryBar];
    [self filter];
    self.collection.contentOffset = CGPointMake(0, -self.collection.adjustedContentInset.top);
}
- (void)handleCategorySwipe:(UISwipeGestureRecognizer *)gesture {
    if (self.nativeMode || self.draggingCell || self.menuShown || self.presentedViewController) return;
    NSMutableArray<NSString *> *filters = [NSMutableArray arrayWithObject:@""];
    [filters addObjectsFromArray:LGCategoryNames()];
    [filters addObject:LGUncategorizedFilter];
    if (filters.count < 2) return;
    NSString *selected = LGSelectedCategoryFilter() ?: @"";
    NSUInteger index = [filters indexOfObject:selected];
    if (index == NSNotFound) index = 0;
    BOOL next = gesture.direction == UISwipeGestureRecognizerDirectionLeft;
    NSUInteger target = next ? (index + 1) % filters.count
                             : (index + filters.count - 1) % filters.count;
    NSString *filter = filters[target];
    LGSetSelectedCategoryFilter(filter.length ? filter : nil);
    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [haptic impactOccurred];
    [self reloadCategoryBar];
    [self filter];
    self.collection.contentOffset = CGPointMake(0, -self.collection.adjustedContentInset.top);
    // Slide the new category in from the side the swipe came from, so the
    // direction reads even when the two categories look similar.
    self.collection.transform = CGAffineTransformMakeTranslation(next ? 28 : -28, 0);
    self.collection.alpha = 0.35;
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.collection.transform = CGAffineTransformIdentity;
        self.collection.alpha = 1;
    } completion:nil];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if ([gestureRecognizer isKindOfClass:UISwipeGestureRecognizer.class]) {
        // Keep the screen edges for the system back gesture.
        CGFloat x = [touch locationInView:self.view].x;
        if (x < 20 || x > self.view.bounds.size.width - 20) return NO;
    }
    return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    // Let the grid keep its vertical scroll; the swipe only claims quick,
    // clearly horizontal flicks.
    return [gestureRecognizer isKindOfClass:UISwipeGestureRecognizer.class];
}
- (void)presentBatchCategories {
    if (self.presentedViewController) return;
    LGBatchCategoryController *controller =
        [[LGBatchCategoryController alloc] initWithEntries:self.entries icons:self.icons];
    __weak typeof(self) weakSelf = self;
    controller.onFinish = ^{ [weakSelf refresh]; };
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:controller];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:navigation animated:YES completion:nil];
}
- (void)presentCategoryManager {
    if (self.presentedViewController) return;
    LGCategoryManagerController *controller =
        [[LGCategoryManagerController alloc] initWithEntries:self.entries];
    __weak typeof(self) weakSelf = self;
    controller.onFinish = ^{ [weakSelf refresh]; };
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:controller];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:navigation animated:YES completion:nil];
}
- (void)showCategoryActions {
    if (self.presentedViewController) return;
    NSUInteger uncategorized = 0;
    for (LGEntry *entry in self.entries) if (!entry.category.length) uncategorized++;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"分类"
        message:[NSString stringWithFormat:@"%lu 个分类 · %lu 个应用还没分类",
                 (unsigned long)LGCategoryNames().count, (unsigned long)uncategorized]
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"批量归类" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf presentBatchCategories];
        });
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"新建分类…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            LGPromptForCategoryName(weakSelf, @"新建分类", nil, ^(NSString *name) {
                NSString *category = LGCreateCategoryNamed(name);
                if (!category) return;
                LGSetSelectedCategoryFilter(category);
                [weakSelf reloadCategoryBar];
                [weakSelf filter];
            });
        });
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"管理分类" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf presentCategoryManager];
        });
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController && self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        sheet.popoverPresentationController.sourceView = self.categoryManageButton;
        sheet.popoverPresentationController.sourceRect = self.categoryManageButton.bounds;
    }
    [self presentAlert:sheet retries:3];
}
- (void)showCategoryPickerForEntry:(LGEntry *)entry {
    if (self.presentedViewController) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:entry.name
        message:[NSString stringWithFormat:@"当前分类：%@", entry.category ?: @"未分类"]
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    void (^apply)(NSString *) = ^(NSString *category) {
        LGAssignCategoryToFolders(category, @[entry.folder]);
        entry.category = category;
        [weakSelf reloadCategoryBar];
        [weakSelf filter];
    };
    for (NSString *category in LGCategoryNames()) {
        NSString *title = [entry.category isEqualToString:category]
            ? [NSString stringWithFormat:@"✓ %@", category] : category;
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) { apply(category); }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"新建分类…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            LGPromptForCategoryName(weakSelf, @"新建分类", nil, ^(NSString *name) {
                NSString *category = LGCreateCategoryNamed(name);
                if (category) apply(category);
            });
        });
    }]];
    [sheet addAction:[UIAlertAction
        actionWithTitle:entry.category.length ? @"未分类" : @"✓ 未分类"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { apply(nil); }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController && self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        sheet.popoverPresentationController.sourceView = self.collection;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.collection.bounds),
                                                                     CGRectGetMidY(self.collection.bounds), 1, 1);
    }
    [self presentAlert:sheet retries:3];
}
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText { [self filter]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar { [searchBar resignFirstResponder]; }
- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section { return self.filtered.count; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    LGCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"App" forIndexPath:indexPath];
    LGEntry *entry = self.filtered[indexPath.item];
    cell.label.text = entry.name;
    cell.locked = entry.locked;
    cell.accessibilityLabel = entry.name;
    cell.showName = [NSUserDefaults.standardUserDefaults boolForKey:LGNames];
    NSString *key = [self iconKeyForEntry:entry];
    UIImage *icon = [self.icons objectForKey:key];
    if (icon) {
        cell.icon.image = icon;
    } else {
        // First frame: use the bundle's own PNG (a few ms) instead of blocking on
        // IconServices. The themed icon is generated one per run-loop turn below.
        UIImage *fast = LGFastIcon(entry);
        cell.icon.image = fast ?: [UIImage systemImageNamed:@"app.fill"];
        [self requestIconForEntry:entry key:key];
    }
    [cell setNeedsLayout];
    return cell;
}
- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
    NSInteger columns = [NSUserDefaults.standardUserDefaults integerForKey:LGColumns] == 5 ? 5 : 4;
    CGFloat width = floor(MAX(0, collectionView.bounds.size.width - 24) / columns);
    return CGSizeMake(width, [NSUserDefaults.standardUserDefaults boolForKey:LGNames] ? 92 : 74);
}
- (NSString *)iconKeyForEntry:(LGEntry *)entry {
    NSInteger style = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0;
    return [NSString stringWithFormat:@"%@:%ld", entry.url.path, (long)style];
}
- (void)requestIconForEntry:(LGEntry *)entry key:(NSString *)key {
    if ([self.pendingIcons containsObject:key]) return;
    [self.pendingIcons addObject:key];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.01 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf generateIconForEntry:entry key:key];
    });
}
- (void)generateIconForEntry:(LGEntry *)entry key:(NSString *)key {
    [self.pendingIcons removeObject:key];
    if ([self.icons objectForKey:key]) return;
    SEL selector = NSSelectorFromString(@"generateIconForBundleURL:style:hasBorder:");
    if (![UIImage.class respondsToSelector:selector]) return;
    UIImage *icon = nil;
    @try {
        NSInteger style = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0;
        icon = ((id (*)(id, SEL, id, NSInteger, BOOL))objc_msgSend)(UIImage.class, selector, entry.url, style, NO);
    } @catch (__unused NSException *e) { LGLog(@"Host icon provider failed; using fallback"); }
    if (!icon) return;
    [self.icons setObject:icon forKey:key];
    NSUInteger index = [self.filtered indexOfObjectPassingTest:^BOOL(LGEntry *candidate, NSUInteger idx, BOOL *stop) {
        return [candidate.url.path isEqualToString:entry.url.path];
    }];
    if (index != NSNotFound) {
        [self.collection reloadItemsAtIndexPaths:@[[NSIndexPath indexPathForItem:index inSection:0]]];
    }
}
- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    [self launchEntry:self.filtered[indexPath.item] forceMultitask:nil];
}
// forceMultitask nil follows LiveContainer's own decision (per-app setting,
// then the global switch); @YES/@NO is the long-press menu asking for the
// opposite of that decision, exactly like the native context menu.
- (void)launchEntry:(LGEntry *)entry forceMultitask:(NSNumber *)forceMultitask {
    // Hidden entries are shown only after unlocking, so they must stay launchable;
    // only damaged metadata (or a stale hidden entry) is dropped here.
    LGEntryState state = LGEntryStateFor(entry.url);
    if (state == LGEntryStateDamaged || (state == LGEntryStateHidden && !self.hiddenUnlocked)) {
        [self refresh];
        return;
    }
    // A freshly installed app has no container yet: LCAppInfo.plist carries
    // neither LCContainers nor LCDataUUID. Native first launch creates one
    // inside LCAppModel.runApp, but this grid launches through the internal
    // route and bypasses runApp, so bootstrap used to die with "container
    // not found" until the folder was created by hand in native settings.
    NSString *dataUUID = [self ensureContainerForEntry:entry];
    if (!dataUUID) {
        [self showError:@"无法为这个应用创建数据文件夹，请改用原生列表启动一次。"];
        return;
    }

    // Diagnostic only: inspect the host URL registration and the scheme
    // selected by LiveContainer. The launch route itself remains unchanged.
    NSDictionary *mainInfo = NSBundle.mainBundle.infoDictionary ?: @{};
    NSMutableArray<NSString *> *registeredSchemes = [NSMutableArray new];
    id urlTypes = mainInfo[@"CFBundleURLTypes"];

    if ([urlTypes isKindOfClass:NSArray.class]) {
        for (id type in (NSArray *)urlTypes) {
            if (![type isKindOfClass:NSDictionary.class]) continue;

            id schemes = type[@"CFBundleURLSchemes"];
            if (![schemes isKindOfClass:NSArray.class]) continue;

            for (id item in (NSArray *)schemes) {
                if ([item isKindOfClass:NSString.class]) {
                    [registeredSchemes addObject:item];
                }
            }
        }
    }

    NSString *scheme = LGGet(NSClassFromString(@"LCUtils"), @"appUrlScheme");

    LGLog([NSString stringWithFormat:
           @"Launch diagnostic: mainBundle=%@ registeredURLSchemes=%@ LCUtils.appUrlScheme=%@",
           NSBundle.mainBundle.bundleIdentifier ?: @"(nil)",
           registeredSchemes,
           [scheme isKindOfClass:NSString.class] ? scheme : @"(nil/non-string)"]);

    if (![scheme isKindOfClass:NSString.class] || scheme.length == 0) {
        LGLog(@"Launch refused: no native URL scheme");
        [self showError:@"LiveContainer 没有提供启动用的 URL scheme，无法从这个网格启动应用。请改用原生列表。"];
        return;
    }

    NSURLComponents *components = [NSURLComponents new];
    components.scheme = scheme;
    components.host = @"livecontainer-launch";
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"bundle-name" value:entry.folder],
        [NSURLQueryItem queryItemWithName:@"container-folder-name" value:dataUUID]
    ];

    NSURL *url = components.URL;

    if (!url) {
        LGLog(@"Launch diagnostic: failed to construct URL");
        return;
    }

    LGLog([NSString stringWithFormat:
           @"Launch diagnostic: targetFolder=%@ targetBundleID=%@ generatedURL=%@",
           entry.folder ?: @"(nil)",
           entry.bundleId ?: @"(nil)",
           url.absoluteString ?: @"(nil)"]);

    [self.view endEditing:YES];
    // Follow LiveContainer's native multitasking decision.
    Class appInfoClass = NSClassFromString(@"LCAppInfo");
    SEL initSelector = NSSelectorFromString(@"initWithBundlePath:");
    SEL classicSelector = NSSelectorFromString(@"defaultClassicMode");
    SEL specifiedSelector = NSSelectorFromString(@"multitaskSpecified");
    SEL jitSelector = NSSelectorFromString(@"isJITNeeded");
    SEL is32bitSelector = NSSelectorFromString(@"is32bit");

    if (appInfoClass &&
        [appInfoClass instancesRespondToSelector:initSelector]) {

        id appInfo = ((id (*)(id, SEL, id))objc_msgSend)(
            [appInfoClass alloc], initSelector, entry.url.path);

        if (appInfo &&
            [appInfo respondsToSelector:classicSelector] &&
            [appInfo respondsToSelector:specifiedSelector] &&
            [appInfo respondsToSelector:jitSelector] &&
            [appInfo respondsToSelector:is32bitSelector]) {

            NSUInteger classicMode =
                ((NSUInteger (*)(id, SEL))objc_msgSend)(appInfo, classicSelector);

            NSInteger multitaskSpecified =
                ((NSInteger (*)(id, SEL))objc_msgSend)(appInfo, specifiedSelector);

            BOOL jitNeeded =
                ((BOOL (*)(id, SEL))objc_msgSend)(appInfo, jitSelector);

            BOOL is32bit =
                ((BOOL (*)(id, SEL))objc_msgSend)(appInfo, is32bitSelector);

            NSString *displayName = LGGet(appInfo, @"displayName");

            BOOL globalMultitask =
                [NSUserDefaults.standardUserDefaults boolForKey:@"LCLaunchInMultitaskMode"];

            BOOL shouldMultitask =
                classicMode == 0 &&
                (multitaskSpecified == 2 ||
                 (multitaskSpecified == 0 && globalMultitask));
            BOOL effectiveMultitask = forceMultitask ? forceMultitask.boolValue : shouldMultitask;

            LGLog([NSString stringWithFormat:
                @"Multitask decision: classicMode=%lu specified=%ld global=%@ jit=%@ 32bit=%@",
                (unsigned long)classicMode,
                (long)multitaskSpecified,
                globalMultitask ? @"YES" : @"NO",
                jitNeeded ? @"YES" : @"NO",
                is32bit ? @"YES" : @"NO"]);

            if (@available(iOS 16.0, *)) {
                if (effectiveMultitask &&
                    classicMode == 0 &&
                    !jitNeeded &&
                    !is32bit &&
                    [dataUUID isKindOfClass:NSString.class] &&
                    dataUUID.length > 0 &&
                    [displayName isKindOfClass:NSString.class] &&
                    displayName.length > 0) {

                    Class lcUtils = NSClassFromString(@"LCUtils");
                    SEL multitaskSelector =
                        NSSelectorFromString(@"launchMultitaskGuestApp:completionHandler:");

                    id liveProcess = LGGet(lcUtils, @"liveProcessBundleIdentifier");

                    NSMethodSignature *mtSignature =
                        [lcUtils methodSignatureForSelector:multitaskSelector];

                    if (lcUtils &&
                        liveProcess &&
                        mtSignature &&
                        mtSignature.numberOfArguments == 4) {

                        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
                        [defaults setObject:entry.folder forKey:@"selected"];
                        [defaults setObject:dataUUID forKey:@"selectedContainer"];

                        NSInvocation *mtInvocation =
                            [NSInvocation invocationWithMethodSignature:mtSignature];

                        mtInvocation.target = lcUtils;
                        mtInvocation.selector = multitaskSelector;

                        NSString *name = displayName;
                        [mtInvocation setArgument:&name atIndex:2];

                        void (^completionHandler)(NSNumber *, NSError *) = nil;
                        [mtInvocation setArgument:&completionHandler atIndex:3];

                        LGLog(@"Multitask launch: calling LCUtils.launchMultitaskGuestApp");

                        [mtInvocation invoke];
                        return;
                    }

                    LGLog(@"Multitask launch unavailable; falling back to internal URL launch");
                }
            }
        }
    }

    [NSUserDefaults.standardUserDefaults setObject:entry.folder forKey:@"selected"];
    [NSUserDefaults.standardUserDefaults setObject:dataUUID forKey:@"selectedContainer"];
    Class sharedUtils = NSClassFromString(@"LCSharedUtils");
    SEL launchSelector = NSSelectorFromString(@"launchToGuestAppWithURL:");

    if (!sharedUtils || ![sharedUtils respondsToSelector:launchSelector]) {
        LGLog(@"Launch diagnostic: LCSharedUtils.launchToGuestAppWithURL: unavailable");
        [self showError:@"LiveContainer 没有提供内部启动接口，无法直接启动应用。"];
        return;
    }

    NSMethodSignature *signature =
        [sharedUtils methodSignatureForSelector:launchSelector];

    if (!signature || signature.numberOfArguments != 3) {
        LGLog(@"Launch diagnostic: invalid internal launch method signature");
        [self showError:@"LiveContainer 内部启动接口格式不匹配。"];
        return;
    }

    NSInvocation *invocation =
        [NSInvocation invocationWithMethodSignature:signature];

    invocation.target = sharedUtils;
    invocation.selector = launchSelector;

    NSURL *launchURL = url;
    [invocation setArgument:&launchURL atIndex:2];

LGLog([NSString stringWithFormat:
       @"Launch diagnostic: calling LCSharedUtils directly, URL=%@",
       url.absoluteString]);

    [invocation invoke];

    BOOL accepted = NO;
    [invocation getReturnValue:&accepted];

    LGLog([NSString stringWithFormat:
           @"Launch diagnostic: direct internal launch returned %@",
           accepted ? @"YES" : @"NO"]);

    if (!accepted) {
        [self showError:@"LiveContainer 内部启动接口没有接受请求。"];
    }

}
- (void)showError:(NSString *)message {
    if (self.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法启动" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)loadBackground {
    UIImage *image = [UIImage imageWithContentsOfFile:LGBackgroundPath()];
    self.backgroundView.image = image;
    self.backgroundView.hidden = image == nil;
    self.dimView.hidden = image == nil;
    self.panel.backgroundColor = image ? UIColor.clearColor : UIColor.systemBackgroundColor;
}
- (void)chooseBackground {
    [self chooseBackgroundRetrying:2];
}
- (void)chooseBackgroundRetrying:(NSInteger)retries {
    // Called from the settings action sheet as well: let it finish dismissing first.
    if (self.presentedViewController) {
        if (retries <= 0) return;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf chooseBackgroundRetrying:retries - 1];
        });
        return;
    }
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
    config.filter = [PHPickerFilter imagesFilter];
    config.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (results.count == 0) return;
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (![provider canLoadObjectOfClass:UIImage.class]) {
        [self showError:@"这张图片无法读取，请换一张试试。"];
        return;
    }
    [provider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, NSError *error) {
        UIImage *image = [object isKindOfClass:UIImage.class] ? (UIImage *)object : nil;
        if (!image) return;
        dispatch_async(dispatch_get_main_queue(), ^{ [self applyBackground:image]; });
    }];
}
- (void)applyBackground:(UIImage *)image {
    // Cap the stored file so decoding stays cheap on launch.
    CGFloat maxSide = 2200;
    CGSize size = image.size;
    CGFloat ratio = MIN(1, maxSide / MAX(size.width, size.height));
    if (ratio < 1) {
        CGSize target = CGSizeMake(round(size.width * ratio), round(size.height * ratio));
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:target];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [image drawInRect:CGRectMake(0, 0, target.width, target.height)];
        }];
    }
    NSData *data = UIImageJPEGRepresentation(image, 0.9);
    if (!data || ![data writeToFile:LGBackgroundPath() atomically:YES]) {
        [self showError:@"背景图片保存失败，请重试。"];
        return;
    }
    [self loadBackground];
    LGLog(@"Background image updated");
}
- (void)removeBackground {
    [NSFileManager.defaultManager removeItemAtPath:LGBackgroundPath() error:nil];
    [self loadBackground];
}
- (void)exportLog {
    if (self.presentedViewController) return;
    NSURL *url = [NSURL fileURLWithPath:LGLogPath()];
    if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) {
        [self showError:@"还没有日志文件：插件可能没有被加载。"];
        return;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.returnButton;
    share.popoverPresentationController.sourceRect = self.returnButton.bounds;
    [self presentViewController:share animated:YES completion:nil];
}

#pragma mark - Long-press actions (hide / uninstall / reorder)

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    CGPoint point = [gesture locationInView:self.collection];
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            NSIndexPath *indexPath = [self.collection indexPathForItemAtPoint:point];
            if (!indexPath || indexPath.item >= (NSInteger)self.filtered.count) return;
            self.pressIndexPath = indexPath;
            self.pressEntry = self.filtered[indexPath.item];
            self.pressStart = point;
            self.moved = NO;
            self.menuShown = NO;
            self.draggingCell = NO;
            UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
            [haptic impactOccurred];
            // Keep holding still: the menu shows without waiting for the finger to lift.
            NSInteger token = ++self.menuToken;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (!weakSelf || weakSelf.menuToken != token || weakSelf.moved || weakSelf.menuShown || !weakSelf.pressEntry) return;
                weakSelf.menuShown = YES;
                UICollectionViewCell *cell = [weakSelf.collection cellForItemAtIndexPath:weakSelf.pressIndexPath];
                [weakSelf showActionsForEntry:weakSelf.pressEntry cell:cell];
            });
            break;
        }
        case UIGestureRecognizerStateChanged: {
            if (!self.pressEntry || self.menuShown) return;
            CGFloat dx = point.x - self.pressStart.x;
            CGFloat dy = point.y - self.pressStart.y;
            if (!self.moved && sqrt(dx * dx + dy * dy) > 6) {
                // Dragging only makes sense in custom mode and outside search;
                // otherwise leave the pending hide/uninstall menu alone.
                if (!LGIsCustomSort() || self.search.text.length) return;
                self.moved = YES;
                self.menuToken++;  // cancels the pending menu
                self.draggingCell = YES;
                [self.collection beginInteractiveMovementForItemAtIndexPath:self.pressIndexPath];
                UIImpactFeedbackGenerator *dragHaptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
                [dragHaptic impactOccurred];
            }
            if (self.draggingCell) [self.collection updateInteractiveMovementTargetPosition:point];
            break;
        }
        case UIGestureRecognizerStateEnded: {
            self.menuToken++;
            if (self.moved && self.draggingCell) {
                self.draggingCell = NO;
                [self.collection endInteractiveMovement];
                [self saveOrder];
            } else if (!self.menuShown && self.pressEntry) {
                // Quick release before the timer: still show the menu.
                UICollectionViewCell *cell = [self.collection cellForItemAtIndexPath:self.pressIndexPath];
                [self showActionsForEntry:self.pressEntry cell:cell];
            }
            self.pressEntry = nil;
            break;
        }
        default: {
            self.menuToken++;
            if (self.draggingCell) {
                self.draggingCell = NO;
                [self.collection cancelInteractiveMovement];
            }
            self.pressEntry = nil;
            break;
        }
    }
}

#pragma mark - Containers and native-menu actions

- (NSURL *)dataRootForEntry:(LGEntry *)entry {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (entry.shared) {
        NSURL *group = LGGet(NSClassFromString(@"LCSharedUtils"), @"appGroupPath");
        if (![group isKindOfClass:NSURL.class]) {
            group = [fm containerURLForSecurityApplicationGroupIdentifier:@"group.com.SideStore.SideStore"];
        }
        if (group) return [group URLByAppendingPathComponent:@"LiveContainer/Data/Application"];
    }
    NSURL *docs = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
    return [docs URLByAppendingPathComponent:@"Data/Application"];
}
- (NSArray<NSDictionary *> *)containerDictsForEntry:(LGEntry *)entry {
    NSDictionary *meta = LGPlist([entry.url URLByAppendingPathComponent:@"LCAppInfo.plist"]);
    NSMutableArray<NSDictionary *> *result = [NSMutableArray new];
    for (id container in meta[@"LCContainers"]) {
        if ([container isKindOfClass:NSDictionary.class] &&
            [container[@"folderName"] isKindOfClass:NSString.class] &&
            [container[@"folderName"] length]) {
            [result addObject:container];
        }
    }
    return result;
}
// Mirror of what LCAppModel.runApp does on native first launch: an app with
// no container gets a fresh UUID container, registered in LCAppInfo.plist
// (LCContainers + LCDataUUID) with its folder and LCContainerInfo.plist on
// disk. Existing containers are left alone; only a missing/stale default
// pointer is repaired to the first container.
- (NSString *)ensureContainerForEntry:(LGEntry *)entry {
    NSURL *metaURL = [entry.url URLByAppendingPathComponent:@"LCAppInfo.plist"];
    NSMutableDictionary *meta = [LGPlist(metaURL) mutableCopy] ?: [NSMutableDictionary new];
    NSArray<NSDictionary *> *containers = [self containerDictsForEntry:entry];
    NSString *dataUUID = [meta[@"LCDataUUID"] isKindOfClass:NSString.class] ? meta[@"LCDataUUID"] : nil;
    BOOL metaChanged = NO;
    if (containers.count == 0) {
        dataUUID = NSUUID.UUID.UUIDString;
        containers = @[@{@"folderName": dataUUID, @"name": dataUUID}];
        meta[@"LCContainers"] = containers;
        meta[@"LCDataUUID"] = dataUUID;
        metaChanged = YES;
        LGLog([NSString stringWithFormat:@"Created first container %@ for %@", dataUUID, entry.folder]);
    } else if (!dataUUID || ![[containers valueForKey:@"folderName"] containsObject:dataUUID]) {
        dataUUID = containers.firstObject[@"folderName"];
        meta[@"LCDataUUID"] = dataUUID;
        metaChanged = YES;
    }
    if (metaChanged) {
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:meta
            format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        if (!data || ![data writeToURL:metaURL atomically:YES]) return nil;
    }
    NSURL *folderURL = [[self dataRootForEntry:entry] URLByAppendingPathComponent:dataUUID];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtURL:folderURL withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *infoURL = [folderURL URLByAppendingPathComponent:@"LCContainerInfo.plist"];
    if (![fm fileExistsAtPath:infoURL.path]) {
        NSString *name = dataUUID;
        for (NSDictionary *container in containers) {
            if ([container[@"folderName"] isEqualToString:dataUUID] &&
                [container[@"name"] isKindOfClass:NSString.class]) {
                name = container[@"name"];
            }
        }
        NSDictionary *info = @{
            @"appIdentifier": entry.bundleId ?: @"",
            @"name": name,
            @"keychainGroupId": @(arc4random_uniform(128)),
            @"isolateAppGroup": @NO,
            @"spoofIdentifierForVendor": @NO,
        };
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:info
            format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        [data writeToURL:infoURL atomically:YES];
    }
    return dataUUID;
}
- (id)appInfoForEntry:(LGEntry *)entry {
    Class appInfoClass = NSClassFromString(@"LCAppInfo");
    SEL initSelector = NSSelectorFromString(@"initWithBundlePath:");
    if (!appInfoClass || ![appInfoClass instancesRespondToSelector:initSelector]) return nil;
    return ((id (*)(id, SEL, id))objc_msgSend)([appInfoClass alloc], initSelector, entry.url.path);
}
- (BOOL)shouldLaunchInMultitaskForEntry:(LGEntry *)entry {
    id appInfo = [self appInfoForEntry:entry];
    SEL classicSelector = NSSelectorFromString(@"defaultClassicMode");
    SEL specifiedSelector = NSSelectorFromString(@"multitaskSpecified");
    if (!appInfo || ![appInfo respondsToSelector:classicSelector] ||
        ![appInfo respondsToSelector:specifiedSelector]) return NO;
    NSUInteger classicMode = ((NSUInteger (*)(id, SEL))objc_msgSend)(appInfo, classicSelector);
    NSInteger specified = ((NSInteger (*)(id, SEL))objc_msgSend)(appInfo, specifiedSelector);
    BOOL global = [NSUserDefaults.standardUserDefaults boolForKey:@"LCLaunchInMultitaskMode"];
    return classicMode == 0 && (specified == 2 || (specified == 0 && global));
}
- (NSString *)versionForEntry:(LGEntry *)entry {
    NSDictionary *info = LGPlist([entry.url URLByAppendingPathComponent:@"Info.plist"]);
    NSString *shortVersion = info[@"CFBundleShortVersionString"];
    NSString *build = info[@"CFBundleVersion"];
    if ([shortVersion isKindOfClass:NSString.class] && shortVersion.length) {
        if ([build isKindOfClass:NSString.class] && build.length &&
            ![build isEqualToString:shortVersion]) {
            return [NSString stringWithFormat:@"%@ (%@)", shortVersion, build];
        }
        return shortVersion;
    }
    return [build isKindOfClass:NSString.class] ? build : @"未知";
}
- (void)presentSheet:(UIAlertController *)sheet {
    if (sheet.popoverPresentationController &&
        self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        sheet.popoverPresentationController.sourceView = self.collection;
        sheet.popoverPresentationController.sourceRect = self.collection.bounds;
    }
    [self presentAlert:sheet retries:3];
}
- (void)openDataFolderForEntry:(LGEntry *)entry {
    NSArray<NSDictionary *> *containers = [self containerDictsForEntry:entry];
    if (containers.count > 1) {
        NSDictionary *meta = LGPlist([entry.url URLByAppendingPathComponent:@"LCAppInfo.plist"]);
        NSString *defaultUUID = meta[@"LCDataUUID"];
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"打开数据文件夹"
            message:@"这个应用有多个数据文件夹" preferredStyle:UIAlertControllerStyleActionSheet];
        __weak typeof(self) weakSelf = self;
        for (NSDictionary *container in containers) {
            NSString *folderName = container[@"folderName"];
            NSString *name = [container[@"name"] isKindOfClass:NSString.class]
                ? container[@"name"] : folderName;
            if ([folderName isEqualToString:defaultUUID]) name = [@"✓ " stringByAppendingString:name];
            [sheet addAction:[UIAlertAction actionWithTitle:name
                style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                [weakSelf openDataFolderUUID:folderName entry:entry];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentSheet:sheet];
        return;
    }
    NSString *dataUUID = [self ensureContainerForEntry:entry];
    if (!dataUUID) {
        [self showAlertTitle:@"打开失败" message:@"无法创建数据文件夹。"];
        return;
    }
    [self openDataFolderUUID:dataUUID entry:entry];
}
- (void)openDataFolderUUID:(NSString *)dataUUID entry:(LGEntry *)entry {
    NSURL *folderURL = [[self dataRootForEntry:entry] URLByAppendingPathComponent:dataUUID];
    [NSFileManager.defaultManager createDirectoryAtURL:folderURL
        withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *url = [NSURL URLWithString:
        [NSString stringWithFormat:@"shareddocuments://%@/%@",
            [self dataRootForEntry:entry].path, dataUUID]];
    __weak typeof(self) weakSelf = self;
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL success) {
        if (!success) {
            [weakSelf showAlertTitle:@"打开失败"
                message:@"系统没有接受打开数据文件夹的请求，请改用原生列表。"];
        }
    }];
}
- (void)showAddToHomeScreenForEntry:(LGEntry *)entry {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"添加到主屏幕"
        message:entry.name preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"复制启动链接"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf copyLaunchURLForEntry:entry];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"保存应用图标"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
            [weakSelf promptIconStyleForEntry:entry createClip:NO];
        });
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"创建 App Clip"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
            [weakSelf promptIconStyleForEntry:entry createClip:YES];
        });
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet];
}
- (void)copyLaunchURLForEntry:(LGEntry *)entry {
    NSString *dataUUID = [self ensureContainerForEntry:entry];
    NSString *scheme = LGGet(NSClassFromString(@"LCUtils"), @"appUrlScheme");
    if (![scheme isKindOfClass:NSString.class] || !scheme.length) scheme = @"livecontainer";
    NSURLComponents *components = [NSURLComponents new];
    components.scheme = scheme;
    components.host = @"livecontainer-launch";
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray arrayWithObject:
        [NSURLQueryItem queryItemWithName:@"bundle-name" value:entry.folder]];
    if (dataUUID) {
        [items addObject:[NSURLQueryItem queryItemWithName:@"container-folder-name" value:dataUUID]];
    }
    components.queryItems = items;
    UIPasteboard.generalPasteboard.string = components.URL.absoluteString;
    [self showAlertTitle:@"已复制启动链接" message:components.URL.absoluteString];
}
// GeneratedIconStyle: Original -1, Light 0, Dark 1 (LCUtils.h). Native only
// asks on iOS 18+, older systems always get Light.
- (void)promptIconStyleForEntry:(LGEntry *)entry createClip:(BOOL)createClip {
    if (@available(iOS 18.0, *)) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择图标样式"
            message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        __weak typeof(self) weakSelf = self;
        NSArray<NSArray *> *styles = @[@[@"浅色", @0], @[@"深色", @1], @[@"原始", @(-1)]];
        for (NSArray *style in styles) {
            NSInteger value = [style[1] integerValue];
            [sheet addAction:[UIAlertAction actionWithTitle:style[0]
                style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                    dispatch_get_main_queue(), ^{
                    if (createClip) [weakSelf createAppClipForEntry:entry style:value];
                    else [weakSelf saveIconForEntry:entry style:value];
                });
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentSheet:sheet];
    } else if (createClip) {
        [self createAppClipForEntry:entry style:0];
    } else {
        [self saveIconForEntry:entry style:0];
    }
}
- (void)saveIconForEntry:(LGEntry *)entry style:(NSInteger)style {
    id appInfo = [self appInfoForEntry:entry];
    SEL selector = NSSelectorFromString(@"generateLiveContainerWrappedIconWithStyle:");
    UIImage *image = nil;
    if (appInfo && [appInfo respondsToSelector:selector]) {
        image = ((id (*)(id, SEL, NSInteger))objc_msgSend)(appInfo, selector, style);
    }
    NSData *png = [image isKindOfClass:UIImage.class] ? UIImagePNGRepresentation(image) : nil;
    if (!png) {
        [self showAlertTitle:@"保存失败" message:@"无法生成应用图标，请改用原生列表。"];
        return;
    }
    NSString *safeName = [entry.name stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    NSURL *fileURL = [NSURL fileURLWithPath:[NSTemporaryDirectory()
        stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ Icon.png", safeName]]];
    if (![png writeToURL:fileURL atomically:YES]) {
        [self showAlertTitle:@"保存失败" message:@"无法写入图标文件。"];
        return;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc]
        initWithActivityItems:@[fileURL] applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.returnButton;
    share.popoverPresentationController.sourceRect = self.returnButton.bounds;
    [self presentViewController:share animated:YES completion:nil];
}
- (void)createAppClipForEntry:(LGEntry *)entry style:(NSInteger)style {
    NSString *dataUUID = [self ensureContainerForEntry:entry];
    id appInfo = [self appInfoForEntry:entry];
    SEL selector = NSSelectorFromString(@"generateWebClipConfigWithContainerId:style:");
    NSDictionary *profile = nil;
    if (appInfo && [appInfo respondsToSelector:selector]) {
        profile = ((id (*)(id, SEL, id, NSInteger))objc_msgSend)(appInfo, selector, dataUUID, style);
    }
    NSData *data = [profile isKindOfClass:NSDictionary.class]
        ? [NSPropertyListSerialization dataWithPropertyList:profile
            format:NSPropertyListXMLFormat_v1_0 options:0 error:nil] : nil;
    if (!data) {
        [self showAlertTitle:@"创建失败" message:@"无法生成 App Clip 描述文件，请改用原生列表。"];
        return;
    }
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:
        @"data:application/x-apple-aspen-config;base64,%@",
        [data base64EncodedStringWithOptions:0]]];
    Class safariClass = NSClassFromString(@"SFSafariViewController");
    SEL initSelector = NSSelectorFromString(@"initWithURL:");
    if (safariClass && [safariClass instancesRespondToSelector:initSelector]) {
        UIViewController *safari = ((id (*)(id, SEL, id))objc_msgSend)(
            [safariClass alloc], initSelector, url);
        [self presentViewController:safari animated:YES completion:nil];
    } else {
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    }
}

- (void)showActionsForEntry:(LGEntry *)entry cell:(UICollectionViewCell *)cell {
    // Native context-menu options (version, data folder, multitask toggle,
    // add to home screen, settings, uninstall) next to the grid's own
    // category/hide actions, so managing an app no longer means switching
    // back to the native list first. Settings is the one exception: the
    // native settings page is an internal SwiftUI view with no ObjC entry
    // point, so that action switches to the native list instead of faking
    // a partial copy.
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:entry.name
        message:[NSString stringWithFormat:@"版本 %@ · 分类：%@",
            [self versionForEntry:entry], entry.category ?: @"未分类"]
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"设置分类…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf showCategoryPickerForEntry:entry];
        });
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"打开数据文件夹" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf openDataFolderForEntry:entry];
        });
    }]];
    BOOL shouldMultitask = [self shouldLaunchInMultitaskForEntry:entry];
    [sheet addAction:[UIAlertAction
        actionWithTitle:shouldMultitask ? @"运行" : @"多任务"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf launchEntry:entry forceMultitask:@(!shouldMultitask)];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"添加到主屏幕…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf showAddToHomeScreenForEntry:entry];
        });
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"设置（原生）…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf showNative];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf showAlertTitle:@"已切回原生界面"
                message:[NSString stringWithFormat:
                    @"长按「%@」点「设置」即可。点右下角蓝色按钮回到网格。", entry.name]];
        });
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"隐藏" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf hideEntry:entry];
    }]];
    if (!entry.shared) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"卸载" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [weakSelf confirmUninstallEntry:entry];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    // iPhone: leave the source unset so UIKit shows the standard bottom sheet.
    // Setting an anchor makes iOS 26 draw it as a bubble near the icon instead.
    if (sheet.popoverPresentationController && self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        sheet.popoverPresentationController.sourceView = cell ?: self.collection;
        sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : self.collection.bounds;
    }
    [self presentAlert:sheet retries:3];
}

- (void)presentAlert:(UIAlertController *)alert retries:(NSInteger)retries {
    if (self.presentedViewController) {
        if (retries <= 0) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self presentAlert:alert retries:retries - 1];
        });
        return;
    }
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    if (self.presentedViewController) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf showAlertTitle:title message:message];
        });
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)hideEntry:(LGEntry *)entry {
    NSURL *metaURL = [entry.url URLByAppendingPathComponent:@"LCAppInfo.plist"];
    NSMutableDictionary *meta = [[NSDictionary dictionaryWithContentsOfURL:metaURL] mutableCopy];
    if (!meta) meta = [NSMutableDictionary new];
    meta[@"isHidden"] = @YES;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:meta format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!data || ![data writeToURL:metaURL atomically:YES]) {
        [self showAlertTitle:@"隐藏失败" message:@"无法写入应用元数据，请重试或改用原生列表。"];
        return;
    }
    [self refresh];
    LGLog(@"Hid an app via LCAppInfo.plist");
}

- (NSArray<NSString *> *)containerFoldersForEntry:(LGEntry *)entry {
    NSDictionary *meta = LGPlist([entry.url URLByAppendingPathComponent:@"LCAppInfo.plist"]);
    NSMutableArray<NSString *> *folders = [NSMutableArray new];
    for (NSDictionary *container in meta[@"LCContainers"]) {
        NSString *folder = [container isKindOfClass:NSDictionary.class] ? container[@"folderName"] : nil;
        if ([folder isKindOfClass:NSString.class] && folder.length) [folders addObject:folder];
    }
    return folders;
}

- (void)confirmUninstallEntry:(LGEntry *)entry {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"卸载「%@」？", entry.name]
                                                                   message:@"将删除应用包，此操作不可撤销。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"卸载" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self askDeleteDataForEntry:entry];
        });
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentAlert:alert retries:3];
}

- (void)askDeleteDataForEntry:(LGEntry *)entry {
    NSArray<NSString *> *containers = [self containerFoldersForEntry:entry];
    if (containers.count == 0) {
        [self performUninstallEntry:entry deleteContainers:@[]];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"是否删除应用数据？"
                                                                   message:@"保留数据可以以后恢复；删除后不可找回。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"同时删除数据" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self performUninstallEntry:entry deleteContainers:containers];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保留数据" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self performUninstallEntry:entry deleteContainers:@[]];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentAlert:alert retries:3];
}

- (void)performUninstallEntry:(LGEntry *)entry deleteContainers:(NSArray<NSString *> *)containers {
    NSError *error = nil;
    if (![[NSFileManager defaultManager] removeItemAtURL:entry.url error:&error]) {
        [self showAlertTitle:@"卸载失败" message:[error localizedDescription] ?: @"无法删除应用包。"];
        return;
    }
    if (containers.count) {
        NSURL *dataRoot = [self dataRootForEntry:entry];
        for (NSString *folder in containers) {
            [[NSFileManager defaultManager] removeItemAtURL:[dataRoot URLByAppendingPathComponent:folder] error:nil];
        }
    }
    NSMutableArray<NSString *> *order = [[[NSUserDefaults standardUserDefaults] arrayForKey:LGOrder] mutableCopy];
    if (!order) order = [NSMutableArray new];
    [order removeObject:entry.folder];
    [[NSUserDefaults standardUserDefaults] setObject:order forKey:LGOrder];
    LGAssignCategoryToFolders(nil, @[entry.folder]);
    [self refresh];
    [self showAlertTitle:@"已卸载" message:@"应用包已删除。建议完全退出并重新打开 LiveContainer，刷新原生列表。"];
}

#pragma mark - Reordering

- (void)saveOrder {
    // Never overwrite the manual order from a name/date mode or a search
    // result: self.filtered is not the full custom order in either case.
    if (!LGIsCustomSort() || self.search.text.length) return;
    NSMutableArray<NSString *> *folders = [[self.entries valueForKey:@"folder"] mutableCopy];
    // Apps not currently loaded (hidden ones) keep their saved place instead
    // of being dropped from the order by a drag among the visible ones.
    for (NSString *folder in [NSUserDefaults.standardUserDefaults arrayForKey:LGOrder]) {
        if ([folder isKindOfClass:NSString.class] && ![folders containsObject:folder]) {
            [folders addObject:folder];
        }
    }
    // A category shows only a slice of the grid. Put the reordered slice back
    // into the exact slots it already occupied, so arranging one category
    // never drags its apps to the front of 全部 or shuffles the others.
    NSArray<NSString *> *visible = [self.filtered valueForKey:@"folder"];
    NSSet<NSString *> *visibleSet = [NSSet setWithArray:visible];
    NSUInteger visibleIndex = 0;
    for (NSUInteger i = 0; i < folders.count && visibleIndex < visible.count; i++) {
        if ([visibleSet containsObject:folders[i]]) folders[i] = visible[visibleIndex++];
    }
    [[NSUserDefaults standardUserDefaults] setObject:folders forKey:LGOrder];
    NSMutableDictionary<NSString *, NSNumber *> *rank = [NSMutableDictionary new];
    for (NSUInteger i = 0; i < folders.count; i++) rank[folders[i]] = @(i);
    self.entries = [self.entries sortedArrayUsingComparator:^NSComparisonResult(LGEntry *a, LGEntry *b) {
        NSInteger rankA = rank[a.folder] ? rank[a.folder].integerValue : NSIntegerMax;
        NSInteger rankB = rank[b.folder] ? rank[b.folder].integerValue : NSIntegerMax;
        if (rankA == rankB) return NSOrderedSame;
        return rankA < rankB ? NSOrderedAscending : NSOrderedDescending;
    }];
    // Mirror into LiveContainer's custom-sort store only when the user already
    // selected custom sorting there, so the native list never changes mode itself.
    NSUserDefaults *group = LGAppGroupDefaults();
    if (group && [[group stringForKey:@"LCAppSortType"] isEqualToString:@"custom"]) {
        NSMutableArray<NSString *> *nativeOrder = [NSMutableArray new];
        NSMutableDictionary<NSString *, LGEntry *> *byFolder = [NSMutableDictionary new];
        for (LGEntry *entry in self.entries) byFolder[entry.folder] = entry;
        for (NSString *folder in folders) {
            LGEntry *entry = byFolder[folder];
            if (entry.bundleId.length) [nativeOrder addObject:[NSString stringWithFormat:@"%@:%@", entry.bundleId, entry.folder]];
        }
        [group setObject:nativeOrder forKey:@"LCCustomSortOrder"];
    }
}
- (BOOL)collectionView:(UICollectionView *)collectionView canMoveItemAtIndexPath:(NSIndexPath *)indexPath {
    return self.search.text.length == 0 && LGIsCustomSort();
}
- (void)collectionView:(UICollectionView *)collectionView moveItemAtIndexPath:(NSIndexPath *)sourceIndexPath toIndexPath:(NSIndexPath *)destinationIndexPath {
    if (self.search.text.length || !LGIsCustomSort()) return;
    NSMutableArray<LGEntry *> *items = [self.filtered mutableCopy];
    if ((NSUInteger)sourceIndexPath.item >= items.count) return;
    LGEntry *entry = items[sourceIndexPath.item];
    [items removeObjectAtIndex:sourceIndexPath.item];
    NSUInteger destination = MIN((NSUInteger)destinationIndexPath.item, items.count);
    [items insertObject:entry atIndex:destination];
    self.filtered = items;
    [self saveOrder];
}

#pragma mark - Hidden apps unlock

- (void)footerTapped:(UITapGestureRecognizer *)gesture {
    if (self.hiddenUnlocked) return;
    LAContext *context = [LAContext new];
    NSError *error = nil;
    if (![context canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&error]) {
        if (error.code == LAErrorPasscodeNotSet) {
            [self setHiddenUnlocked:YES];
        } else {
            [self showAlertTitle:@"无法解锁隐藏应用" message:@"此设备没有可用的面容 ID 或密码。"];
        }
        return;
    }
    [context evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:@"解锁隐藏应用" reply:^(BOOL success, NSError *authError) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (success || authError.code == LAErrorPasscodeNotSet) {
                [self setHiddenUnlocked:YES];
            } else if (authError.code != LAErrorUserCancel && authError.code != LAErrorSystemCancel) {
                [self showAlertTitle:@"解锁失败" message:authError.localizedDescription ?: @"认证未通过。"];
            }
        });
    }];
}
- (void)dealloc {
    if (self.nativeSearchObserver) [NSNotificationCenter.defaultCenter removeObserver:self.nativeSearchObserver];
}
- (void)setHiddenUnlocked:(BOOL)unlocked {
    _hiddenUnlocked = unlocked;
    [self refresh];
    LGLog(@"Hidden apps unlocked for this session");
}

- (void)mirrorNativeSearchText:(id)object {
    if (![object isKindOfClass:UITextField.class] || self.nativeMode) return;
    UITextField *field = (UITextField *)object;
    if ([field isDescendantOfView:self.view]) return;  // our own search bar
    if (![NSStringFromClass(field.class) containsString:@"Search"]) return;
    if (!self.search.hidden) return;                   // native field is not the visible one
    NSString *text = field.text ?: @"";
    if ([self.search.text isEqualToString:text]) return;
    self.search.text = text;
    [self filter];
}
- (void)showSettings {
    if (self.presentedViewController) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[LGLoadedName() stringByDeletingPathExtension]
        message:[NSString stringWithFormat:@"已显示 %lu 个应用（隐藏 %lu，文件夹冲突 %lu，元数据异常 %lu）。应用管理、容器选择和隐藏应用解锁请使用原生列表。",
                 (unsigned long)self.entries.count, (unsigned long)LGCountHidden,
                 (unsigned long)LGCountAmbiguous, (unsigned long)LGCountDamaged]
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *count in @[@4,@5]) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ 列",count] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [NSUserDefaults.standardUserDefaults setInteger:count.integerValue forKey:LGColumns];
            [self.collection.collectionViewLayout invalidateLayout];
            [self.collection reloadData];
        }]];
    }
    BOOL names = [NSUserDefaults.standardUserDefaults boolForKey:LGNames];
    [sheet addAction:[UIAlertAction actionWithTitle:names ? @"隐藏应用名称" : @"显示应用名称" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [NSUserDefaults.standardUserDefaults setBool:!names forKey:LGNames];
        [self.collection.collectionViewLayout invalidateLayout];
        [self.collection reloadData];
    }]];
    NSString *sortMode = LGCurrentSortMode();
    NSArray<NSArray<NSString *> *> *sortOptions = @[
        @[@"custom", @"排序：自定义拖动"],
        @[@"name", @"排序：名称 A 到 Z"],
        @[@"nameDesc", @"排序：名称 Z 到 A"],
        @[@"addedDesc", @"排序：添加时间 新到旧"],
        @[@"addedAsc", @"排序：添加时间 旧到新"],
        @[@"lastLaunched", @"排序：最近使用"],
    ];
    for (NSArray<NSString *> *option in sortOptions) {
        NSString *mode = option[0];
        NSString *title = [mode isEqualToString:sortMode]
            ? [NSString stringWithFormat:@"✓ %@", option[1]] : option[1];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [NSUserDefaults.standardUserDefaults setObject:mode forKey:LGSortMode];
            [self refresh];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"分类：批量归类" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self presentBatchCategories];
        });
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"分类：管理分类" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self presentCategoryManager];
        });
    }]];
    if ([NSFileManager.defaultManager fileExistsAtPath:LGLogPath()]) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"导出调试日志" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            // Wait for the action sheet to finish dismissing before presenting the share sheet.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self exportLog];
            });
        }]];
    }
    BOOL hasBackground = self.backgroundView.image != nil;
    [sheet addAction:[UIAlertAction actionWithTitle:hasBackground ? @"更换背景图片" : @"选择背景图片" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self chooseBackground];
    }]];
    if (hasBackground) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"移除背景" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [self removeBackground];
        }]];
    }
    BOOL compact = [NSUserDefaults.standardUserDefaults boolForKey:LGCompactTop];
    [sheet addAction:[UIAlertAction actionWithTitle:(compact ? @"顶部间距：紧凑（点此改为宽松）" : @"顶部间距：宽松（点此改为紧凑）") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [NSUserDefaults.standardUserDefaults setBool:!compact forKey:LGCompactTop];
        [self.view setNeedsLayout];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"恢复原生列表" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { [self showNative]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.returnButton;
    sheet.popoverPresentationController.sourceRect = self.returnButton.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        self.categoryManageButton.layer.borderColor = UIColor.separatorColor.CGColor;
        [self reloadCategoryBar];
        [self.collection reloadData];
    }
}
@end

static const void *LGOverlayKey = &LGOverlayKey;
static NSHashTable<LGGridController *> *LGOverlays;
static NSString *LGTitle(void) {
    NSBundle *bundle = LGGet(NSUserDefaults.class, @"lcMainBundle");
    return [bundle localizedStringForKey:@"lc.appList.myApps" value:@"My Apps" table:nil];
}
static UIViewController *LGFindList(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded || !vc.view.window || vc.view.hidden) return nil;
    if ([vc isKindOfClass:LGGridController.class]) return nil;
    if ([vc isKindOfClass:UITabBarController.class]) return LGFindList(((UITabBarController *)vc).selectedViewController);
    if ([vc isKindOfClass:UINavigationController.class]) {
        UINavigationController *nav = (id)vc;
        UIViewController *top = nav.topViewController;
        // Do not cover pushed management screens or unknown SwiftUI hierarchies.
        NSString *title = top.navigationItem.title ?: nav.navigationBar.topItem.title;
        NSString *hostingClass = NSStringFromClass(top.class);
        BOOL isHosting = [hostingClass containsString:@"HostingController"];
        BOOL titleMatches = [title isEqualToString:LGTitle()] || title.length == 0;
        if (nav.viewControllers.count == 1 && isHosting && titleMatches) return top;
        return nil;
    }
    for (UIViewController *child in vc.childViewControllers) {
        UIViewController *found = LGFindList(child);
        if (found) return found;
    }
    return nil;
}

static void LGDumpController(UIViewController *vc, NSUInteger depth, NSMutableString *out) {
    if (!vc || depth > 6 || out.length > 1600) return;
    NSString *indent = [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0];
    NSString *title = vc.navigationItem.title ?: vc.title;
    [out appendFormat:@"%@%@%@%@\n", indent, NSStringFromClass(vc.class),
        vc.isViewLoaded ? (vc.view.window ? @" [on-screen]" : @" [loaded]") : @" [no-view]",
        title.length ? [NSString stringWithFormat:@" \"%@\"", title] : @""];
    for (UIViewController *child in vc.childViewControllers) LGDumpController(child, depth + 1, out);
}
static void LGDumpWindows(void) {
    NSMutableString *out = [NSMutableString string];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden || window.alpha == 0) continue;
            [out appendFormat:@"window level=%.1f root=%@\n", window.windowLevel, NSStringFromClass(window.rootViewController.class)];
            LGDumpController(window.rootViewController, 1, out);
        }
    }
    // Classes/titles only: no app names, bundle ids or container paths.
    LGLog([NSString stringWithFormat:@"No host matched after 6s; view hierarchy:\n%@", out]);
}

static void LGTick(void) {
    // Inactive is normal during the launch animation; only skip when backgrounded.
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    static BOOL loggedFirstTick = NO;
    if (!loggedFirstTick) {
        loggedFirstTick = YES;
        LGLog([NSString stringWithFormat:@"First tick after %.0f ms (appState=%ld)",
               (CFAbsoluteTimeGetCurrent() - LGStartTime) * 1000.0,
               (long)UIApplication.sharedApplication.applicationState]);
    }
    NSHashTable *active = [NSHashTable weakObjectsHashTable];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState == UISceneActivationStateUnattached || scene.activationState == UISceneActivationStateBackground) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden || window.alpha == 0 || window.windowLevel != UIWindowLevelNormal) continue;
            UIViewController *host = LGFindList(window.rootViewController);
            if (!host) continue;
            LGGridController *grid = objc_getAssociatedObject(host, LGOverlayKey);
            if (grid && grid.view.superview != host.view) {
                // SwiftUI rebuilt the page view under us; drop the stale overlay so
                // it is mounted fresh below instead of silently doing nothing.
                objc_setAssociatedObject(host, LGOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                grid = nil;
            }
            if (grid) {
                // SwiftUI re-inserts its own content when a tab comes back; without
                // this the native list paints above our overlay until the next tick.
                if (host.view.subviews.lastObject != grid.view) [host.view bringSubviewToFront:grid.view];
                [active addObject:grid];
                continue;
            }
            grid = [LGGridController new];
            [host addChildViewController:grid];
            grid.view.translatesAutoresizingMaskIntoConstraints = NO;
            [host.view addSubview:grid.view];
            // Cover the host view edge to edge: the native list may extend under
            // the translucent tab bar, and leaving that strip uncovered leaks the
            // unmodified rows through the glass. Content is inset by safeAreaInsets
            // inside LGGridController instead.
            [NSLayoutConstraint activateConstraints:@[
                [grid.view.leadingAnchor constraintEqualToAnchor:host.view.leadingAnchor],
                [grid.view.trailingAnchor constraintEqualToAnchor:host.view.trailingAnchor],
                [grid.view.topAnchor constraintEqualToAnchor:host.view.topAnchor],
                [grid.view.bottomAnchor constraintEqualToAnchor:host.view.bottomAnchor]
            ]];
            [grid didMoveToParentViewController:host];
            objc_setAssociatedObject(host, LGOverlayKey, grid, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [LGOverlays addObject:grid];
            [active addObject:grid];
            LGLog([NSString stringWithFormat:@"Mounted on native app-list hosting controller after %.0f ms (safe.top=%.1f navBottom=%.1f)",
                   (CFAbsoluteTimeGetCurrent() - LGStartTime) * 1000.0,
                   host.view.safeAreaInsets.top, [grid lgTopInset]]);
        }
    }
    for (LGGridController *grid in LGOverlays) {
        // Never hide the overlay while the host page is off-screen (tab switch,
        // pushed sheet): the view is simply not visible then, and hiding it makes
        // the native list flash for up to one tick when the user comes back.
        if ([active containsObject:grid]) {
            if (grid.wasAway) {
                grid.wasAway = NO;
                [grid refresh];
            }
            [grid lgSyncLayout];
        } else {
            grid.wasAway = YES;
        }
    }
    static CFTimeInterval idleSince = 0;
    static BOOL dumpedHierarchy = NO;
    if (LGOverlays.count == 0) {
        if (idleSince == 0) idleSince = CFAbsoluteTimeGetCurrent();
        if (!dumpedHierarchy && CFAbsoluteTimeGetCurrent() - idleSince > 6) {
            dumpedHierarchy = YES;
            LGDumpWindows();
        }
    } else {
        idleSince = 0;
    }
}

__attribute__((constructor)) static void LGInitialize(void) {
    @autoreleasepool {
        if (!LGHost()) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            LGOverlays = [NSHashTable weakObjectsHashTable];
            LGStartTime = CFAbsoluteTimeGetCurrent();
            [NSUserDefaults.standardUserDefaults registerDefaults:@{LGColumns:@4, LGNames:@YES, LGNative:@NO, LGCompactTop:@YES, LGSortMode:@"custom"}];
            LGLog([NSString stringWithFormat:@"Host gate passed: LiveContainer %@ (>= 3.8.0); %@ loaded; no method hooks installed", LGDetectedVersion ?: @"?", LGLoadedName()]);
            // Public UI containment and a low-frequency foreground discovery timer.
            // No swizzling, substrate hooks, key window replacement or gesture hooks.
            // 0.15s discovery: a 1s poll is what made returning to the App tab show
            // the native list for about a second before the grid reappeared.
            NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) { LGTick(); }];
            timer.tolerance = 0.03;
            // Startup burst: poll at 30ms for the first 1.2s so the overlay lands on
            // the host page within one frame instead of one 100ms tick. It stops as
            // soon as the burst window ends; the steady 0.1s timer takes over.
            LGTick();
            [NSTimer scheduledTimerWithTimeInterval:0.03 repeats:YES block:^(NSTimer *burstTimer) {
                LGTick();
                if (CFAbsoluteTimeGetCurrent() - LGStartTime > 1.2) [burstTimer invalidate];
            }];
            [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                LGTick();
                // Pick up apps installed/removed while the host was in background.
                for (LGGridController *grid in LGOverlays) [grid refresh];
            }];
        });
    }
}
