// Battery history: level, temperature, power and capacity over time.
//
// The daemon adds a record when the level or the charger changes, and every
// five minutes otherwise. iOS keeps about a week of the same readings in its
// power log, so a new history starts with those instead of empty.
#import "history.h"
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKHistory.h"
#include <fcntl.h>
#include <spawn.h>
#include <sqlite3.h>
#include <sys/wait.h>
#include <zlib.h>

extern char **environ;

#define SELF "/var/jb/usr/libexec/okctl"
#define KEEP_RECORDS 150000   // over a year; 2.4 MB

#pragma mark - Recording

static BOOL gReady;         // imported, so records can be added
static BOOL gImporting;
static OKBatSample gLast;
static double gPowerSum;
static int gPowerCount;

// Drop half a record left by a power cut, and the oldest ones once there are many.
static void OKHistoryTidy(void) {
    const char *path = OK_HISTORY_PATH.fileSystemRepresentation;
    struct stat st;
    if (stat(path, &st) != 0) return;
    off_t whole = st.st_size - st.st_size % (off_t)sizeof(OKBatSample);
    if (whole != st.st_size) truncate(path, whole);
    off_t keep = KEEP_RECORDS * (off_t)sizeof(OKBatSample);
    if (whole < keep + keep / 10) return;
    NSString *tmp = [OK_HISTORY_PATH stringByAppendingString:@".tmp"];
    int in = open(path, O_RDONLY), out = open(tmp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    BOOL ok = in >= 0 && out >= 0 && lseek(in, whole - keep, SEEK_SET) >= 0;
    char buf[16384];
    ssize_t n;
    while (ok && (n = read(in, buf, sizeof buf)) > 0) ok = write(out, buf, (size_t)n) == n;
    if (in >= 0) close(in);
    if (out >= 0) close(out);
    if (ok) rename(tmp.fileSystemRepresentation, path); else unlink(tmp.fileSystemRepresentation);
}

void OKHistoryApply(BOOL on, dispatch_queue_t q, void (^log)(NSString *)) {
    if (!on) {
        gReady = NO;
        if (!gImporting && unlink(OK_HISTORY_PATH.fileSystemRepresentation) == 0) log(@"battery history off, deleted");
        return;
    }
    if (gReady || gImporting) return;
    memset(&gLast, 0, sizeof gLast);
    gPowerSum = gPowerCount = 0;
    if (access(OK_HISTORY_PATH.fileSystemRepresentation, F_OK) == 0) { OKHistoryTidy(); gReady = YES; return; }
    // In a process of its own: the daemon's memory limit is too low for this.
    gImporting = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        char *args[] = { SELF, "exec", "200", SELF, "history", "import", NULL };
        pid_t pid;
        int st = -1;
        if (posix_spawn(&pid, SELF, NULL, NULL, args, environ) == 0) waitpid(pid, &st, 0);
        dispatch_async(q, ^{
            gImporting = NO;
            // Turned off meanwhile?
            if (!OKBool(OKReadPrefs(), @"batteryHistory")) { unlink(OK_HISTORY_PATH.fileSystemRepresentation); return; }
            gReady = YES;
        });
    });
}

void OKHistoryRecord(NSDictionary *b, NSDictionary *status) {
    if (!gReady) return;
    gPowerSum += [b[@"Voltage"] doubleValue] * [b[@"InstantAmperage"] intValue] / 1e6;
    gPowerCount++;
    OKBatSample s = {
        .time = (uint32_t)time(NULL),
        .capacity = (uint16_t)[status[@"capacity"] intValue],
        .cycles = (uint16_t)[status[@"cycles"] intValue],
        .temp = (int16_t)lround([status[@"temperature"] doubleValue] * 100),
        .level = (uint8_t)[status[@"level"] intValue],
        .flags = (uint8_t)(([status[@"charging"] boolValue] ? OKBatCharging : 0) | ([status[@"plugged"] boolValue] ? OKBatPlugged : 0)
                           | ([status[@"wireless"] boolValue] ? OKBatWireless : 0)),
        .watts = (uint8_t)MIN(255, MAX(0, [status[@"watts"] intValue])),
    };
    if (s.time < OK_HISTORY_FIRST) return;
    // A clock set back counts as a change too.
    if (s.level == gLast.level && s.flags == gLast.flags && s.time >= gLast.time && s.time - gLast.time < 300) return;
    double power = gPowerSum / gPowerCount;
    s.power = (int16_t)lround(MIN(300, MAX(-300, power)) * 100);
    int fd = open(OK_HISTORY_PATH.fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (fd < 0) return;
    (void)!write(fd, &s, sizeof s);
    close(fd);
    gLast = s;
    gPowerSum = gPowerCount = 0;
}

#pragma mark - iOS's power log

static BOOL OKGunzip(NSString *from, NSString *to) {
    gzFile in = gzopen(from.fileSystemRepresentation, "rb");
    if (!in) return NO;
    int out = open(to.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    static char buf[65536];
    int n = 0;
    BOOL ok = out >= 0;
    while (ok && (n = gzread(in, buf, sizeof buf)) > 0) ok = write(out, buf, (size_t)n) == n;
    gzclose(in);
    if (out >= 0) close(out);
    return ok && n == 0;
}

// The battery readings of one power log, one per five minutes and charger state.
static void OKReadPowerLog(NSString *path, NSMutableData *out) {
    sqlite3 *db = NULL;
    if (sqlite3_open_v2(path.fileSystemRepresentation, &db, SQLITE_OPEN_READWRITE, NULL) != SQLITE_OK) { sqlite3_close(db); return; }
    // Columns differ between iOS versions.
    NSMutableSet *cols = [NSMutableSet set];
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db, "PRAGMA table_info(PLBatteryAgent_EventBackward_Battery)", -1, &st, NULL) == SQLITE_OK)
        while (sqlite3_step(st) == SQLITE_ROW) [cols addObject:@((const char *)sqlite3_column_text(st, 1))];
    sqlite3_finalize(st);
    // Its times run on their own clock; the last known difference to the real one:
    double offset = 0;
    if (sqlite3_prepare_v2(db, "SELECT system FROM PLStorageOperator_EventForward_TimeOffset ORDER BY ID DESC LIMIT 1", -1, &st, NULL) == SQLITE_OK
        && sqlite3_step(st) == SQLITE_ROW) offset = sqlite3_column_double(st, 0);
    sqlite3_finalize(st);
    NSSet *need = [NSSet setWithArray:@[ @"timestamp", @"Level", @"Voltage", @"InstantAmperage", @"Temperature", @"IsCharging", @"ExternalConnected", @"CycleCount" ]];
    if ([need isSubsetOfSet:cols]) {
        NSString *cap = [cols containsObject:@"NominalChargeCapacity"] ? @"MAX(NominalChargeCapacity)" : @"0";
        NSString *sql = [NSString stringWithFormat:@"SELECT MIN(timestamp), AVG(Level), AVG(Temperature), AVG(1.0 * Voltage * InstantAmperage) / 1e6, MAX(IsCharging), ExternalConnected, MAX(CycleCount), %@ "
                         "FROM PLBatteryAgent_EventBackward_Battery GROUP BY CAST(timestamp / 300 AS INTEGER), ExternalConnected ORDER BY 1", cap];
        if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &st, NULL) == SQLITE_OK)
            while (sqlite3_step(st) == SQLITE_ROW) {
                double t = sqlite3_column_double(st, 0) + offset, level = sqlite3_column_double(st, 1), power = sqlite3_column_double(st, 3);
                if (t < 1e9 || level < 0 || level > 100) continue;
                BOOL plugged = sqlite3_column_int(st, 5) != 0;
                OKBatSample s = {
                    .time = (uint32_t)t, .level = (uint8_t)lround(level), .temp = (int16_t)lround(sqlite3_column_double(st, 2) * 100),
                    .power = (int16_t)lround(MIN(300, MAX(-300, power)) * 100), .cycles = (uint16_t)sqlite3_column_int(st, 6), .capacity = (uint16_t)sqlite3_column_int(st, 7),
                    .flags = (uint8_t)(OKBatImported | (plugged ? OKBatPlugged : 0) | (plugged && sqlite3_column_int(st, 4) ? OKBatCharging : 0)),
                };
                [out appendBytes:&s length:sizeof s];
            }
        sqlite3_finalize(st);
    }
    sqlite3_close(db);
}

static int OKHistoryImport(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *tmp = @"/var/jb/var/lib/okasikit/history-import";
    NSMutableData *all = [NSMutableData data];
    NSString *root = @"/var/containers/Shared/SystemGroup";
    for (NSString *group in [fm contentsOfDirectoryAtPath:root error:nil]) {
        NSString *dir = [NSString stringWithFormat:@"%@/%@/Library/BatteryLife", root, group];
        NSString *current = [dir stringByAppendingPathComponent:@"CurrentPowerlog.PLSQL"];
        if (![fm fileExistsAtPath:current]) continue;
        // Always from copies: opening the log itself could get in powerlogd's way.
        [fm removeItemAtPath:tmp error:nil];
        [fm createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions: @0700 } error:nil];
        NSString *db = [tmp stringByAppendingPathComponent:@"log.db"];
        NSString *archives = [dir stringByAppendingPathComponent:@"Archives"];
        for (NSString *f in [[fm contentsOfDirectoryAtPath:archives error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
            if (![f hasSuffix:@".PLSQL.gz"]) continue;
            @autoreleasepool { if (OKGunzip([archives stringByAppendingPathComponent:f], db)) OKReadPowerLog(db, all); }
            for (NSString *x in @[ @"", @"-wal", @"-shm" ]) [fm removeItemAtPath:[db stringByAppendingString:x] error:nil];
        }
        if ([fm copyItemAtPath:current toPath:db error:nil]) {
            [fm copyItemAtPath:[current stringByAppendingString:@"-wal"] toPath:[db stringByAppendingString:@"-wal"] error:nil];
            OKReadPowerLog(db, all);
        }
        [fm removeItemAtPath:tmp error:nil];
    }
    // Logs overlap: in order, and one record per time.
    NSString *part = [OK_HISTORY_PATH stringByAppendingString:@".tmp"];
    [fm createDirectoryAtPath:OK_CONTAINERS_DIR withIntermediateDirectories:YES attributes:@{ NSFileOwnerAccountName: @"mobile", NSFileGroupOwnerAccountName: @"mobile" } error:nil];
    if (![all writeToFile:part atomically:NO]) return 1;
    NSUInteger n;
    NSData *sorted = OKHistoryLoad(part);
    const OKBatSample *s = OKSamples(sorted, &n);
    NSMutableData *out = [NSMutableData dataWithCapacity:sorted.length];
    for (NSUInteger i = 0; i < n; i++) {
        if (i && s[i].time - s[i - 1].time < 60 && s[i].flags == s[i - 1].flags && s[i].level == s[i - 1].level) continue;
        [out appendBytes:&s[i] length:sizeof *s];
    }
    if (![out writeToFile:part atomically:NO]) return 1;
    chmod(part.fileSystemRepresentation, 0644);
    if (rename(part.fileSystemRepresentation, OK_HISTORY_PATH.fileSystemRepresentation) != 0) return 1;
    fprintf(stderr, "battery history: %lu records from iOS's power log\n", (unsigned long)(out.length / sizeof(OKBatSample)));
    return 0;
}

int OKHistoryCLI(NSString *sub) {
    if ([sub isEqual:@"import"]) {
        if (access(OK_HISTORY_PATH.fileSystemRepresentation, F_OK) == 0) { fprintf(stderr, "there is a history already\n"); return 1; }
        return OKHistoryImport();
    }
    // As CSV, for a spreadsheet.
    NSUInteger n;
    NSData *d = OKHistoryLoad(OK_HISTORY_PATH);
    const OKBatSample *s = OKSamples(d, &n);
    printf("time,level,plugged,charging,wireless,temperature_c,power_w,capacity_mah,cycles\n");
    for (NSUInteger i = 0; i < n; i++) {
        time_t t = s[i].time;
        struct tm tm;
        char when[32];
        strftime(when, sizeof when, "%Y-%m-%d %H:%M:%S", localtime_r(&t, &tm));
        printf("%s,%d,%d,%d,%d,%.2f,%.2f,%d,%d\n", when, s[i].level, !!(s[i].flags & OKBatPlugged), !!(s[i].flags & OKBatCharging), !!(s[i].flags & OKBatWireless),
               s[i].temp / 100.0, s[i].power / 100.0, s[i].capacity, s[i].cycles);
    }
    return 0;
}
