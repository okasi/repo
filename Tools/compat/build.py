#!/usr/bin/env python3
"""Builds OKCompat16.dylib: iOS 17 and 18 API implemented on iOS 16 (see Shared/OKCompat.h).

syms.txt lists the symbols to provide. Each is matched, by its demangled
signature, to a declaration in the Swift or Objective-C files here and exported
under Apple's name. Anything unmatched fails the build; with OK_PROBE set it
becomes a stub that names itself in the crash log when called. To support more apps: add the symbols `okctl compat -v`
lists to syms.txt and implement them.
"""
import os, re, struct, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.abspath(sys.argv[1])
os.makedirs(OUT, exist_ok=True)
src = lambda f: os.path.join(HERE, f)
out = lambda f: os.path.join(OUT, f)

def sh(*a):
    r = subprocess.run(a, capture_output=True, text=True)
    if r.returncode:
        sys.exit('\n'.join(l for l in r.stderr.splitlines() if 'error' in l or 'ndefined' in l or '_$' in l or 'referenced from' in l)[:9000] or r.stderr[-6000:])
    return r.stdout

# Generic Swift runtime helpers called from Core.swift. The compiler rejects
# these declarations under their real names, so they go through local ones.
FORWARD = [('okg0', '$sSa034_makeUniqueAndReserveCapacityIfNotB0yyF'), ('okg2', '$sSa37_appendElementAssumeUniqueAndCapacity_03newB0ySi_xntF'), ('okg3', '$ss15ContiguousArrayV034_makeUniqueAndReserveCapacityIfNotD0yyF'), ('okg4', '$ss15ContiguousArrayV36_reserveCapacityAssumingUniqueBuffer8oldCountySi_tF'), ('okg5', '$ss15ContiguousArrayV37_appendElementAssumeUniqueAndCapacity_03newD0ySi_xntF'), ('okg7', '$ss12_ArrayBufferV19_getElementSlowPathyyXlSiF')]

SWIFT = sorted(f for f in os.listdir(HERE) if f.endswith('.swift'))
PROBE = 'OK_PROBE' in os.environ   # development: leave gaps instead of failing

sdk = sh('xcrun', '--sdk', 'iphoneos', '--show-sdk-path').strip()
os.environ['SDKROOT'] = sdk
TARGET = ['-sdk', sdk, '-target', 'arm64-apple-ios16.0']
CLANG = ['xcrun', 'clang', '-isysroot', sdk, '-arch', 'arm64', '-miphoneos-version-min=16.0', '-O2']
# Only what changed is compiled again. Headers, this script and the SDK count for every file.
COMMON = [__file__, sdk + '/SDKSettings.json'] + [src(f) for f in os.listdir(HERE) if f.endswith('.h')]
def build(o, sources, *a):
    note = o + '.txt'   # the command that made it
    if os.path.exists(o) and os.path.exists(note) and open(note).read() == repr(a) and all(os.path.getmtime(o) > os.path.getmtime(f) for f in [*sources, *COMMON]):
        return
    if os.path.exists(note):
        os.remove(note)   # a build stopped halfway must not look finished
    sh(*a, '-o', o)
    open(note, 'w').write(repr(a))
# Library evolution: these types must be passed the way Apple's resilient ones are.
SWIFTS = [*[src(f) for f in SWIFT], *filter(None, [os.environ.get('OK_EXTRA_SWIFT')])]
build(out('sw.o'), SWIFTS, 'xcrun', 'swiftc', *TARGET, '-parse-as-library', '-O', '-wmo', '-swift-version', '5', '-enable-library-evolution', '-enable-experimental-feature', 'RawLayout', '-enable-builtin-module',
   '-module-name', 'OKShim', '-Xfrontend', '-disable-availability-checking', '-c', *SWIFTS)
OBJC = ('objc', 'graph', 'runtime', 'names', 'conforms', 'newapi', 'kits')
for f in OBJC:
    build(out(f + '.o'), [src(f + '.m')], *CLANG, '-fobjc-arc', '-Wno-everything', '-c', src(f + '.m'))
OBJC += ('metal',)
build(out('metal.o'), [src('metal.mm')], *CLANG, '-fobjc-arc', '-std=c++17', '-Wno-everything', '-c', src('metal.mm'))
build(out('packs.o'), [src('packs.mm')], *CLANG, '-fobjc-arc', '-std=c++17', '-Wno-everything', '-c', src('packs.mm'))
OBJC += ('packs',)
if 'OK_EXTRA' in os.environ:   # a development aid to link in
    sh(*CLANG, '-fobjc-arc', '-c', os.environ['OK_EXTRA'], '-o', out('extra.o')); OBJC += ('extra',)

syms = open(os.environ.get('OK_SYMS') or src('syms.txt')).read().split()
syms += sorted({s[:-2] for s in syms if s.endswith('Tu')} - set(syms))   # apps may only name an async function's pointer
mine = [l.split()[-1] for l in sh('xcrun', 'nm', '-gUj', out('sw.o'), *[out(f + '.o') for f in OBJC]).splitlines() if l.startswith('_')]
demangle = lambda names: subprocess.run(['xcrun', 'swift-demangle', '-compact'], input='\n'.join(names) + '\n', check=True, capture_output=True, text=True).stdout.splitlines()   # too many for arguments

def norm(d):
    d = d.replace('OKAs_', '').replace('@Sendable ', '').replace('__C.', '')
    d = re.sub(r'\b(OKShim|Swift|SwiftUI|WidgetKit|UIKit|Observation|Synchronization|Accessibility|PhotosUI|AppIntents|DeveloperToolsSupport|Charts|Dispatch|Symbols|TipKit|CryptoKit|Foundation|Vision|XPC|Network|StoreKit|MapKit|_MapKit_SwiftUI|FinanceKit|MarketplaceKit|CoreTransferable|AuthenticationServices|ExtensionFoundation|ContactProvider|PencilKit|LocalAuthentication|_StringProcessing|CoreGraphics|Translation|SwiftData|LiveCommunicationKit|VisionKit|RealityKit|RealityFoundation|HealthKit|WebKit|AVFoundation|_PhotosUI_SwiftUI|ObjectiveC)\.', '', d)
    d = re.sub(r'\(extension in \w+\):', '', d)
    d = re.sub(r' in \w+$', '', d)
    return re.sub(r'\s+', ' ', d)

# iOS 16 has Section, gesture, highPriorityGesture and StaticConfiguration too, and ours use them. Exporting their names would make our own use
# refer to ours, so ours are linked under other names of the same length, put right in the finished library.
RENAMED = {'_$s7SwiftUI7SectionV': '_$s7SwiftUI7SecTIONV', '19highPriorityGesture_9': '19highPRIORityGesture_9', 'PAAE7gesture_9': 'PAAE7geSTURe_9', '19StaticConfigurationV4kind8': '19StaticConfigurationV4kINd8'}
def renamed(s):
    for a, b in RENAMED.items():
        s = s.replace(a, b)
    return s

ours = {}
for m, d in zip(mine, demangle(mine)):
    ours.setdefault(norm(d), m)
ours['protocol conformance descriptor for Never : IntentResult'] = '_$s6OKShim16OKAs_NeverResultV10AppIntents06IntentD0AAMc'
asm = ['.section __TEXT,__text,regular,pure_instructions', '.p2align 2']
for a, t in FORWARD:
    asm += [f'.globl _{a}', f'_{a}:', f' b "_{t}"']
# Photo picking that reports every tap: iOS 16 knows the same two kinds, reported when done.
PICK = '_$s8PhotosUI21PHPickerConfigurationV9SelectionO'
CASES = {PICK + '10continuousyA2EmFWC': 0, PICK + '20continuousAndOrderedyA2EmFWC': 1, '_$s7SwiftUI11ControlSizeO10extraLargeyA2CmFWC': 3,   # and extra large controls, which are large ones
         '_$s17RealityFoundation10BindTargetO7opacityyA2CmFWC': 3}   # .transform; see Reality.swift
strings, aliases, stubs, data = [], [], [], []
ABSENT = ('vpnInactive', 'isLeapMonth')   # cases of an enum iOS 16 has too: a number none of its own uses
for i, (s, d) in enumerate(zip(syms, demangle(syms))):
    q = f'"{s}"'
    if s in mine or 'StaticArrayStorageCN' in s:
        continue
    if s.startswith('_swift_') and s.endswith('2'):   # the "2" variants only differ on arm64e
        asm += [f'.globl {q}', f'{q}:', f' b {s[:-1]}']
        continue
    if s in CASES:
        data += ['.p2align 2', f'.globl {q}', f'{q}:', f' .long {CASES[s]}']
        continue
    if 'PhotosUI' in s and s.startswith('_$s') and norm(d) not in ours:
        continue
    if norm(d) in ours:
        o = ours[norm(d)]
        if s.endswith('fc') and o.endswith('fC'):   # a class's two initializers read the same: one makes the object, the other fills it in
            o = o[:-1] + 'c'
            if o not in mine:
                sys.exit('only the allocating initializer is implemented: ' + s)
        aliases.append((o, renamed(s)))
        continue
    if PROBE and not s.startswith('_$s') and not s.startswith('_swift'):
        continue
    stubs.append(d)
    if s.endswith('Tq') or d.startswith(('associated type descriptor', 'associated conformance descriptor')):   # a protocol requirement iOS 16 lacks: null is skipped by the Swift runtime
        asm += [f'.globl {q}', f'.set {q}, 0']
        continue
    if re.match(r'(Swift\.)?(UnownedJob|ExecutorJob|Job)\.init\(', re.sub(r'\bSwift\.', '', d)):   # all three wrap the same pointer
        asm += [f'.globl {q}', f'{q}:', ' ret']
        continue
    if d.startswith('enum case for'):   # which case it is, of an enum iOS 16 has or of one that never occurs
        data += ['.p2align 2', f'.globl {q}', f'{q}:', ' .long 99' if any(a in d for a in ABSENT) else ' .long 0']
        continue
    if s.endswith('Tu'):          # how to call an async function: where it is, and its context size
        data += ['.p2align 3', f'.globl {q}', f'{q}:', f' .long "{s[:-2]}" - .', ' .long 16']
        continue
    if 'descriptor' in d or 'witness table' in d:
        if PROBE:
            continue
        sys.exit('not implemented: ' + d)
    asm += [f'.globl {q}', f'{q}:', ' stp x29,x30,[sp,#-16]!', ' mov x29,sp', f' adrp x0,Ls{i}@PAGE', f' add x0,x0,Ls{i}@PAGEOFF', ' bl _ok_missing', ' brk #1']
    strings.append(f'Ls{i}: .asciz "{d}"')
open(out('stubs.s'), 'w').write('\n'.join(asm + ['.section __TEXT,__const'] + data + ['.section __TEXT,__cstring,cstring_literals'] + strings) + '\n')
reexport = [s for s in syms if s.startswith('_$s') and 'PhotosUI' in s and norm(demangle([s])[0]) not in ours and s not in mine and s not in CASES]   # in iOS 16's own Swift library, not in PhotosUI
open(out('reexport.txt'), 'w').write('\n'.join(reexport) + '\n')
open(out('alias.txt'), 'w').write(''.join(f'{a} {b}\n' for a, b in aliases))
sh(*CLANG, '-c', out('stubs.s'), '-o', out('stubs.o'))
undefined = [x for _, t in FORWARD for x in ('-Xlinker', '-U', '-Xlinker', '_' + t)]
lib = out('OKCompat16.dylib')
sh('xcrun', 'swiftc', *TARGET, '-emit-library', out('sw.o'), *[out(f + '.o') for f in OBJC], out('stubs.o'), *undefined, '-lc++', '-o', lib,
   '-framework', 'SwiftUI', '-framework', 'WidgetKit', '-framework', 'UIKit', '-framework', 'Foundation', '-framework', 'AVFAudio', '-framework', 'JavaScriptCore', '-framework', 'Accelerate', '-framework', 'ImageIO', '-framework', 'Metal', '-framework', 'MetalKit', '-framework', 'HealthKit', '-framework', 'WebKit', '-framework', 'VideoToolbox', '-framework', 'CoreGraphics', '-Xlinker', '-reexported_symbols_list', '-Xlinker', out('reexport.txt'), '-lswiftPhotosUI', '-Xlinker', '-alias_list', '-Xlinker', out('alias.txt'),
   '-Xlinker', '-alias', '-Xlinker', '_$ss19__EmptyArrayStorageCN', '-Xlinker', '_$ss20__StaticArrayStorageCN',   # an identical class; re-exported
  
   '-Xlinker', '-install_name', '-Xlinker', '/var/jb/usr/lib/okasikit/OKCompat16.dylib')
if PROBE:
    open(out('names.txt'), 'w').write(sh('xcrun', 'nm', '-n', lib))   # to read crash reports with
sh('xcrun', 'strip', '-x', lib)
# iOS 17 made Double Animatable and KeyEquivalent Hashable. Swift won't have that said again here, so stand-ins
# do it and their conformances are made to be about the real types: a relative place of the type, through a pointer (kind 1).
place = {l.split()[2]: int(l.split()[0], 16) for l in sh('xcrun', 'nm', '-gU', lib).splitlines() if l[0] in '0123456789abcdef'}
code = bytearray(open(lib, 'rb').read())   # __TEXT starts the file, so an address in it is a place in the file
for name, slot in (('_$s6OKShim11OKAs_DoubleV7SwiftUI10AnimatableAAMc', '_ok_double_type'), ('_$s6OKShim18OKAs_KeyEquivalentVSHAAMc', '_ok_key_type'), ('_$s6OKShim18OKAs_KeyEquivalentVSQAAMc', '_ok_key_type'),
                   ('_$s6OKShim12OKAs_CGFloatV7SwiftUI10AnimatableAAMc', '_ok_cgfloat_type'), ('_$s6OKShim9OKAs_UUIDVSLAAMc', '_ok_uuid_type'), ('_$s6OKShim11OKAs_CGSizeVSHAAMc', '_ok_cgsize_type'), ('_$s6OKShim12OKAs_CGPointVSHAAMc', '_ok_cgpoint_type'), ('_$s6OKShim16OKAs_NeverResultV10AppIntents06IntentD0AAMc', '_ok_never_type'),
                   ('_$s6OKShim10OKAs_NeverVSeAAMc', '_ok_never_type'), ('_$s6OKShim10OKAs_NeverVSEAAMc', '_ok_never_type')):
    at = place[name]
    struct.pack_into('<i', code, at + 4, place[slot] - (at + 4)); flags, = struct.unpack_from('<I', code, at + 12)
    assert flags >> 3 & 7 == 0; struct.pack_into('<I', code, at + 12, flags | 1 << 3)
at = 32
for _ in range(struct.unpack_from('<I', code, 16)[0]):
    cmd, size, start, length = struct.unpack_from('<IIII', code, at); at += size
    if cmd == 0x80000033:   # LC_DYLD_EXPORTS_TRIE: names are stored as shared pieces
        for a, b in ((b'TIONV', b'tionV'), (b'highPRIOR', b'highPrior'), (b'STURe_9', b'sture_9'), (b'kINd8', b'kind8')):
            assert code.count(a, start, start + length) == 1
            code[start:start + length] = code[start:start + length].replace(a, b)
# Apps look in UIKit and Network for what iOS 16 has in these. dyld then asks library after library, ours first: passing
# theirs on saves it the way through all the others.
at = 32; passed = 0
for _ in range(struct.unpack_from('<I', code, 16)[0]):
    cmd, size, name = struct.unpack_from('<III', code, at)
    if cmd == 0xC and code[at + name:at + size].split(b'\0')[0].decode() in ('/usr/lib/swift/libswiftUIKit.dylib', '/usr/lib/swift/libswiftNetwork.dylib', '/usr/lib/swift/libswiftCoreGraphics.dylib'):
        struct.pack_into('<I', code, at, 0x8000001F); passed += 1   # LC_REEXPORT_DYLIB
    at += size
assert passed == 3
open(lib, 'wb').write(code)
sh('ldid', '-S', lib)
exported = set(re.findall(r'\s(_\S+)', sh('xcrun', 'dyld_info', '-exports', lib)))
gone = [s for s in syms if s not in exported]
if PROBE:
    print('gaps:', len(gone)); syms = [s for s in syms if s not in gone]
elif gone:
    sys.exit('not exported: ' + ' '.join(gone))
# okctl leaves a function where the app looks for it unless it's listed here. So list those too that stand in for one iOS has under the same name.
listed = syms + sorted(s for s in exported - set(syms) if 'OKShim' not in s)
open(out('OKCompat16.syms'), 'w').write('\n'.join(listed) + '\n')
print(f'OKCompat16.dylib: {len(syms)} symbols, {len(stubs)} without an implementation')

# Libraries this SDK has and iOS 16 doesn't: the package links these names to ours (OK_COMPAT_NEWLIBS).
old = os.path.expanduser(os.environ.get('THEOS', '~/theos')) + '/sdks/iPhoneOS16.5.sdk/'
new = []
for d in ('usr/lib/swift', 'System/Library/Frameworks', 'System/Library/SubFrameworks') if os.path.isdir(old) else ():
    for f in sorted(os.listdir(f'{sdk}/{d}')):
        if os.path.exists(f'{old}{d}/{f}'):
            continue
        if f.startswith('libswift') and f.endswith('.tbd'):
            new.append(f[:-4] + '.dylib')
        elif f.endswith('.framework'):
            new.append(f'{f}/{f[:-10]}')
open(out('newlibs.txt'), 'w').write('\n'.join(new) + '\n')
