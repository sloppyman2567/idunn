#!/bin/bash
# Build Swift's libraries for Idunn and put them where Idunn looks for them:
#
#   Tools/Swift.sh <folder of the Swift compiler> <folder of Swift's source> <5.4.3's source> <5.2.5's source>
#
# The compiler is an unpacked download for Linux from https://www.swift.org, and the
# source is https://github.com/swiftlang/swift at the tag of the same version. The parts
# for Apple's frameworks are in no newer source than that of swift-5.4.3-RELEASE, and the
# ones for Network and os in none newer than swift-5.2.5-RELEASE. Build Idunn first. This
# also needs clang, lld, cmake and python3, and takes a few minutes.
set -euo pipefail
[ $# = 4 ] || { sed -n '2,10s/^# \?//p' "$0"; exit 64; }
root=$(cd "$(dirname "$0")/.." && pwd)
toolchain=$(cd "$1" && pwd)
source=$(cd "$2" && pwd)
old=$(cd "$3/stdlib/public" && pwd)
older=$(cd "$4/stdlib/public/Darwin" && pwd)
core=$source/Runtimes/Core
data=${XDG_DATA_HOME:-$HOME/.local/share}
result=$data/idunn/Libraries
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export root source core work

# Idunn's own libraries, from the last build.
own=
for folder in "$root"/target/{release,debug}/build/idunn{-*,/*}/out; do
    [ -f "$folder/Network.dylib" ] && { [ -z "$own" ] || [ "$folder" -nt "$own" ]; } && own=$folder
done
[ -n "$own" ] || { echo "Build Idunn first: cargo build --release" >&2; exit 1; }

mkdir -p "$work"/{generated,objects,concurrency,resources/macosx/{Swift,_Concurrency}.swiftmodule,include/swift/Runtime,root,lib,result}
mkdir -p "$work"/{modules,shims,notes,parts}
# Some distributions only have ncurses under its other name.
known=$(ldconfig -p)
wide=$(awk '/libncursesw\.so\.6 .*x86-64/ {print $NF}' <<<"$known" | tail -1)
[[ $known == *"libncurses.so.6 "* || -z $wide ]] || ln -s "$wide" "$work/lib/libncurses.so.6"
swiftc() { LD_LIBRARY_PATH=$work/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH} nice "$toolchain/usr/bin/swiftc" "$@"; }
(cd "$source/Runtimes" && cmake -P Resync.cmake >/dev/null)
generate() { python3 "$source/utils/gyb" -DCMAKE_SIZEOF_VOID_P=8 -o "$work/generated/$(basename "${1%.gyb}")" "$1"; }
for file in "$core"/Core/*.swift.gyb "$core/stubs/SwiftNativeNSXXXBase.mm.gyb"; do generate "$file"; done

# ---- The half in Swift, with the options of Runtimes/Core/CMakeLists.txt ----

cd "$core/Core"
# The order in CMakeLists.txt matters to the compiler.
python3 -I - "$work" >"$work/files" <<'P'
import re, sys
files = []
for block in re.findall(r"(?:add_library\(swiftCore|target_sources\(swiftCore PRIVATE)(.*?)\n?\s*\)\s*\n", open("CMakeLists.txt").read(), re.S):
    for word in block.split():
        word = word.strip('")').replace("${CMAKE_CURRENT_BINARY_DIR}", sys.argv[1] + "/generated").replace("${PROJECT_SOURCE_DIR}", "..")
        if word.endswith(".swift") and word not in files:
            files.append(word)
print("\n".join(files))
P
python3 -I - "$source/utils/availability-macros.def" >"$work/availability" <<'P'
import re, sys
for line in open(sys.argv[1]):
    line = line.strip()
    if line and not line.startswith("#"):
        print('-Xfrontend -define-availability -Xfrontend "%s"' % line)
        # What came after macOS 14 counts as there, as in AvailabilityMacros.cmake.
        name, _, systems = line.partition(":")
        if name.startswith("SwiftStdlib "):
            version = tuple(map(int, re.search(r"(?:macOS|anyAppleOS) ([0-9.]+)", systems)[1].split(".")))
            if (14, 0) < version < (9999,):
                systems = "macOS 14.0"
            name = name.replace("SwiftStdlib", "StdlibDeploymentTarget")
            print('-Xfrontend -define-availability -Xfrontend "%s:%s"' % (name, systems))
P
features=$(grep -ohE 'experimental-feature [A-Za-z]+' "$core/cmake/modules/ExperimentalFeatures.cmake" CMakeLists.txt | awk '{print "-enable-experimental-feature", $2}' | sort -u)
ln -s "$toolchain/usr/lib/swift/clang" "$work/resources/clang"
ln -s "$core/SwiftShims/swift/shims" "$work/resources/shims"
core_swift() { # module, its library, result, and what is special about it
    # shellcheck disable=SC2086
    swiftc -target arm64-apple-macosx14.0 -module-name "$1" -parse-as-library -emit-object -wmo -O \
        -emit-module -emit-module-path "$work/resources/macosx/$1.swiftmodule/arm64-apple-macos.swiftmodule" -module-link-name "$2" \
        -swift-version 5 -suppress-warnings -resource-dir "$work/resources" -module-cache-path "$work/cache" \
        -nostdlibimport -nostdimport -parse-stdlib -library-level api -runtime-compatibility-version none \
        -disable-autolinking-runtime-compatibility-dynamic-replacements -no-link-objc-runtime -enable-library-evolution \
        -Xfrontend -disable-autolinking-runtime-compatibility-concurrency -Xfrontend -enable-lexical-lifetimes=false \
        -Xfrontend -disable-implicit-concurrency-module-import -Xfrontend -disable-implicit-string-processing-module-import \
        -Xfrontend -enforce-exclusivity=unchecked -Xfrontend -empty-abi-descriptor -Xfrontend -target-min-inlining-version \
        -Xfrontend min -Xfrontend -prespecialize-generic-metadata -Xfrontend -enable-experimental-concise-pound-file \
        -Xfrontend -disable-objc-attr-requires-foundation-module -Xfrontend -require-explicit-availability=ignore \
        -Xllvm -sil-inline-generics -Xllvm -sil-partial-specialization \
        $features "@$work/availability" -DSWIFT_ENABLE_REFLECTION -DSWIFT_STDLIB_HAS_STDIN -DSWIFT_RUNTIME_OS_VERSIONING \
        -DSWIFT_STDLIB_HAS_ENVIRON -DSWIFT_STDLIB_ENABLE_VECTOR_TYPES -DSWIFT_OBJC_INTEROP -DSWIFT_LIBRARY_EVOLUTION \
        -DSWIFT_STDLIB_ENABLE_UNICODE_DATA -DSWIFT_STDLIB_HAS_COMMANDLINE -I "$core/SwiftShims/swift/shims" \
        -Xcc "-I$core/SwiftShims" -Xcc "-I$core/include" -Xcc "-D$2_EXPORTS" -Xcc -DSWIFT_OBJC_INTEROP=1 -o "$3" "${@:4}"
}
echo "compiling Swift's half ..."
# shellcheck disable=SC2046
core_swift Swift swiftCore "$work/objects/Swift.o" -Xfrontend -previous-module-installname-map-file -Xfrontend PreviousModuleInstallName.json \
    -Xfrontend -group-info-path -Xfrontend GroupInfo.json $(cat "$work/files")

# ---- The runtime, in C++ and Objective-C++ ----

version=$(swiftc --version 2>/dev/null | sed -nE 's/^Swift version ([0-9]+\.[0-9]+).*/\1/p')
printf '#define SWIFT_VERSION_MAJOR "%s"\n#define SWIFT_VERSION_MINOR "%s"\n' "${version%.*}" "${version#*.}" >"$work/include/swift/Runtime/CMakeConfig.h"
{
    sed -n '/^add_library(swiftRuntimeCore OBJECT/,/)/p' "$core/runtime/CMakeLists.txt" | grep -oE '^ +[A-Za-z0-9_-]+\.cpp' | tr -d ' ' | sed "s#^#$core/runtime/#"
    ls "$core"/runtime/{ErrorObject,SwiftObject,SwiftValue,ReflectionMirrorObjC,ObjCRuntimeGetImageNameFromClass}.mm
    ls "$core"/stubs/{Assert,GlobalObjects,LibcShims,Random,Stubs,ThreadLocalStorage,MathStubs}.cpp "$core"/stubs/Unicode/*.cpp
    ls "$core"/stubs/{Availability,FoundationHelpers,OptionalBridgingHelper,Reflection,SwiftNativeNSObject}.mm "$core/stubs/SwiftNativeNSXXXBaseARC.m"
    ls "$core"/LLVMSupport/*.cpp "$source"/lib/Demangling/*.cpp "$source/lib/Threading/ThreadSanitizer.cpp"
    ls "$core/CompatibilityOverride/CompatibilityOverride.cpp" "$core/CommandLineSupport/CommandLine.cpp"
    ls "$work/generated/SwiftNativeNSXXXBase.mm" "$root/Source/Libraries/Swift/Availability.cpp"
} | sort -u >"$work/sources"
compile() { # folder for the result, name of the library, its macro for exports, source, and more options
    local language=(-std=c++20 -fno-rtti -fno-exceptions) out=$1 library=$2 exports=$3 file=$4
    shift 4
    [ "${file##*.}" = m ] && language=(-std=c11 -fobjc-arc)
    # Two files may have the same name in different folders.
    clang --target=arm64-apple-macos14 -mcpu=generic+lse -O2 -c "${language[@]}" -w -nostdlib -fno-stack-protector -funwind-tables \
        -fblocks -fvisibility=hidden -fvisibility-inlines-hidden -nostdinc++ -nostdlibinc -isystem "$root/Source/Libraries/Swift/Include" \
        -I "$root/Source/Libraries/LibCxx/Config" -I "$root/External/libcxx/include" -I "$root/External/libcxxabi/include" \
        -idirafter "$root/Source/Libraries/LibCxx/Include" -I "$work/include" -I "$core/include" -I "$core/runtime" -I "$core/SwiftShims" \
        -I "$core" -I "$source/include" -I "$source/stdlib/include" -I "$source/stdlib/public/runtime" -DNDEBUG -DSWIFT_RUNTIME \
        "-DSWIFT_TARGET_LIBRARY_NAME=$library" "-D$exports" -DSWIFT_OBJC_INTEROP=1 -DSWIFT_LIBRARY_EVOLUTION=1 \
        -DSWIFT_ENABLE_REFLECTION -DSWIFT_ENABLE_RUNTIME_FUNCTION_COUNTERS -DSWIFT_STDLIB_HAS_STDIN -DSWIFT_RUNTIME_OS_VERSIONING \
        -DSWIFT_STDLIB_ENABLE_UNICODE_DATA -DSWIFT_STDLIB_HAS_ENVIRON -DSWIFT_THREADING_DARWIN \
        -DSWIFT_RUNTIME_ENABLE_LEAK_CHECKER=0 -DSWIFT_STDLIB_OVERRIDABLE_RETAIN_RELEASE -DSWIFT_STDLIB_SHORT_MANGLING_LOOKUPS \
        -DSWIFT_STDLIB_HAS_TYPE_PRINTING -DSWIFT_STDLIB_HAS_DLADDR -DSWIFT_STDLIB_HAS_DLSYM -DSWIFT_STDLIB_HAS_FILESYSTEM \
        '-DSWIFT_ARCH="arm64"' '-DSWIFT_LIB_SUBDIR="macosx"' -DSWIFT_STDLIB_ENABLE_VECTOR_TYPES -DSWIFT_STDLIB_HAS_LOCALE \
        "$@" "$file" -o "$out/$(echo "$file" | md5sum | cut -c1-8)-$(basename "${file%.*}").o"
}
export -f compile
echo "compiling the runtime ..."
nice xargs -P "$(nproc --ignore=2)" -I{} bash -c 'compile "$work/objects" swiftRuntimeCore swiftCore_EXPORTS "$1"' _ {} <"$work/sources"

# ---- Together, against Idunn's own libraries ----

libraries=()
for name in LibSystem LibObjc CoreFoundation LibCxx LibCxxAbi CoreGraphics Network; do
    path=$work/root$(llvm-otool -D "$own/$name.dylib" | tail -1)
    mkdir -p "$(dirname "$path")"
    cp "$own/$name.dylib" "$path"
    libraries+=("$path")
done
link() { # name, options and objects. `place` is the library's name, if it is no usual one.
    local file=${place:-/usr/lib/swift/libswift$1.dylib}
    mkdir -p "$(dirname "$work/result$file")"
    ld64.lld -arch arm64 -platform_version macos 11.0 14.0 -dylib -syslibroot "$work/root" -ignore_auto_link -fixup_chains -dead_strip \
        -install_name "$file" -o "$work/result$file" "${@:2}" "${libraries[@]}" 2>&1 |
        grep -v 'newer than target' || true
    [ -f "$work/result$file" ] || { echo "$file could not be linked" >&2; exit 1; }
    libraries+=("$work/result$file")
}
link Core -U __dyld_is_objc_constant "$work"/objects/*.o

# ---- The parts for Apple's frameworks, from the last source that has them ----

cp "$old"/SwiftShims/{*OverlayShims,NS*Shims,CF*Shims,FoundationShimSupport,Visibility}.h "$work/shims"
for name in ObjectiveC Dispatch CoreFoundation Foundation; do
    echo "module _Swift${name}OverlayShims [system] { header \"${name}OverlayShims.h\" }"
done >"$work/shims/module.modulemap"
cp "$old/../../apinotes/Dispatch.apinotes" "$root/Source/Libraries/Swift/Notes/"*.apinotes "$work/notes"
generate "$old/Platform/Darwin.swift.gyb"
generate "$old/Platform/tgmath.swift.gyb"
generate "$old/Darwin/CoreGraphics/CGFloat.swift.gyb"
generate "$old/Darwin/Foundation/NSValue.swift.gyb"
cd "$work/generated"
# This names a structure of the kernel's that we do not declare.
sed -i '/^\/\/ Macros defined in bsd/,$d' Darwin.swift
# Combine is not open source, so what connects to it is left out.
sed '/^\/\/ Only support 64bit/,$d' "$old/Darwin/Foundation/Codable.swift" >Codable.swift
# When a dictionary has no elements, the core gives the block that fills it no addresses
# since a later version than this source, which insists on them.
sed -E 's/^ +let numElems = d\.count$/&; if numElems == 0 { result = [:]; return }/
    s/^ +let numElems = x\.count$/&; if numElems == 0 { result = [:]; return true }/' \
    "$old/Darwin/Foundation/NSDictionary.swift" >NSDictionary.swift
# Idunn has only the shapes of CoreGraphics, and no drawing.
graphics=$old/Darwin/CoreGraphics/CoreGraphics.swift
{
    printf '@_exported import CoreGraphics\nimport Darwin\n'
    sed -n '/^extension CGAffineTransform: Equatable/,/^}/p' "$graphics"
    awk '/^\/\/ CGGeometry/ {on = 1} /^\/\/ CGImage/ {on = 0} on' "$graphics"
    sed -n '/^public enum CGPathFillRule/,/^}/p' "$graphics"
} >Geometry.swift

# Network has only the state of the network, so nothing about connections. Two things that
# Apple added after this source are written here.
echo '@import Network;' >"$work/shims/NetworkOverlayShims.h"
echo 'module _SwiftNetworkOverlayShims [system] { header "NetworkOverlayShims.h" }' >>"$work/shims/module.modulemap"
{
    cat "$older/Network/NWPath.swift"
    cat <<'S'
@available(macOS 10.15, iOS 13.0, *)
extension NWPath {
    public var isConstrained: Bool { nw.map(nw_path_is_constrained) ?? false }
}
@available(macOS 11.0, iOS 14.0, *)
extension NWPathMonitor {
    public convenience init(prohibitedInterfaceTypes: [NWInterface.InterfaceType]) {
        self.init()
        for type in prohibitedInterfaceTypes { nw_path_monitor_prohibit_interface_type(nw, type.nw) }
    }
}
S
} >NWPath.swift

# os has only messages. Signposts are missing, so the old source's file for them is not used,
# and neither is the part of os.m that hands both over in a newer way.
mkdir "$work"/shims/{os,sys}
# It includes these two, but uses only MIN of them, which thunks.h has too.
: >"$work/shims/sys/param.h"
: >"$work/shims/Availability.h"
echo 'typedef unsigned long long os_signpost_id_t; typedef unsigned char os_signpost_type_t;' >"$work/shims/os/signpost.h"
echo 'module _SwiftOSOverlayShims [system] { header "OSOverlayShims.h" }' >>"$work/shims/module.modulemap"
cat >os.m <<'C'
unsigned sleep(unsigned seconds);
#include "format.m"
#include "os_trace_blob.c"
void _swift_os_log_reportError(uint32_t flags, const char *message) { fprintf(stderr, "%s\n", message); }
const void *_swift_os_log_return_address(void) { return 0; }
void _swift_os_log(const void *image, const void *caller, os_log_t log, os_log_type_t type, const char *format, va_list arguments) {
    int error = errno;
    char values[OS_LOG_FMT_BUF_SIZE];
    os_trace_blob_s blob = {.ob_s = values, .ob_size = sizeof values, .ob_binary = true};
    if (_os_log_encode(values, format, arguments, error, &blob)) _os_log_impl((void *)image, log, type, format, (uint8_t *)values, blob.ob_len);
}
C
# Logger and OSAllocatedUnfairLock are newer than the source. What Swift programs call on
# them is compiled into the programs, which only need the types and these initializers.
{
    sed -E 's/= __OS_LOG_TYPE_([A-Z]+)/= OSLogType(rawValue: \1)/; s/: DEFAULT\)/: 0)/; s/: INFO\)/: 1)/; s/: DEBUG\)/: 2)/
        s/: ERROR\)/: 16)/; s/: FAULT\)/: 17)/' "$older/os/os_log.swift"
    cat <<'S'
@available(macOS 11.0, iOS 14.0, *)
public struct Logger {
    public let logObject: OSLog
    public init(subsystem: String, category: String) { logObject = OSLog(subsystem: subsystem, category: category) }
    public init() { logObject = .default }
    public init(_ logObj: OSLog) { logObject = logObj }
}
@available(macOS 13.0, iOS 16.0, *)
@frozen public struct OSAllocatedUnfairLock<State>: @unchecked Sendable {
    @usableFromInline let buffer: ManagedBuffer<State, os_unfair_lock>
}
S
} >Log.swift

part() { # name, and its sources
    local name=$1 objects=("$work/parts/$1.o") weak=() module=(-import-underlying-module)
    shift
    # A library in Swift alone has no module of C with its name.
    [ -z "${place:-}" ] || module=()
    echo "compiling Swift's $name ..."
    mkdir -p "$work/modules/$name.swiftmodule"
    swiftc -target arm64-apple-macosx14.0 -module-name "$name" -parse-as-library -emit-object -wmo -O -swift-version 5 \
        -suppress-warnings -resource-dir "$work/resources" -module-cache-path "$work/cache-parts" ${module[@]+"${module[@]}"} \
        -module-link-name "swift$name" -autolink-force-load -enable-library-evolution -runtime-compatibility-version none \
        -no-link-objc-runtime -Xfrontend -disable-implicit-concurrency-module-import \
        -Xfrontend -disable-implicit-string-processing-module-import -Xfrontend -require-explicit-availability=ignore \
        -Xfrontend -disable-objc-attr-requires-foundation-module -Xfrontend -enforce-exclusivity=unchecked \
        -Xllvm -sil-inline-generics -Xllvm -sil-partial-specialization -Xcc -nostdlibinc -Xcc -DSWIFT_STDLIB_HAS_ENVIRON \
        -Xcc -iapinotes-modules -Xcc "$work/notes" -I "$work/modules" -I "$work/shims" \
        -Xcc "-isystem$root/Source/Libraries/Swift/Include" -Xcc "-idirafter$root/Source/Libraries/LibCxx/Include" \
        -emit-module -emit-module-path "$work/modules/$name.swiftmodule/arm64-apple-macos.swiftmodule" \
        -o "$work/parts/$name.o" "$@"
    [ -f "$work/parts/$name-c.o" ] && objects+=("$work/parts/$name-c.o")
    # What Idunn does not have yet is null, and found once it is there.
    for symbol in $(llvm-nm -m --undefined-only "${objects[@]}" | sed -n 's/.*weak external //p' | sort -u); do weak+=(-U "$symbol"); done
    link "$name" ${weak[@]+"${weak[@]}"} "${objects[@]}"
}
compile_c() { # result and source, as in `compile`
    clang --target=arm64-apple-macos14 -mcpu=generic+lse -O2 -c -w -nostdlib -fno-stack-protector -funwind-tables -fblocks \
        -fvisibility=hidden -nostdinc++ -nostdlibinc -isystem "$root/Source/Libraries/Swift/Include" -I "$root/Source/Libraries/LibCxx/Config" \
        -I "$root/External/libcxx/include" -I "$root/External/libcxxabi/include" -idirafter "$root/Source/Libraries/LibCxx/Include" \
        -I "$work/include" -I "$core/include" -I "$source/include" -I "$source/stdlib/include" -I "$core/SwiftShims" "${@:3}" "$2" -o "$1"
}
compile_c "$work/parts/Dispatch-c.o" "$old/Darwin/Dispatch/Dispatch.mm" -std=c++20 -fno-rtti -fno-exceptions
compile_c "$work/parts/Foundation-c.o" "$old/Darwin/Foundation/DataThunks.m" -std=gnu11
compile_c "$work/parts/os-c.o" os.m -std=gnu11 -I "$older/os" -I "$work/shims"

foundation=(NSValue.swift Codable.swift NSDictionary.swift)
for file in "$old"/Darwin/Foundation/*.swift; do
    case $(basename "$file" .swift) in
    Codable | NSDictionary) ;;                              # changed above
    Publishers* | Schedulers* | CombineTypealiases) ;;      # for Combine
    DispatchData+* | NSItemProvider | URLSession | URLCache) ;; # not declared yet
    *) foundation+=("$file") ;;
    esac
done
part Darwin Darwin.swift tgmath.swift "$old"/Platform/{Platform,POSIXError,MachError,TiocConstants}.swift
part ObjectiveC "$old/Darwin/ObjectiveC/ObjectiveC.swift"
part CoreFoundation "$old/Darwin/CoreFoundation/CoreFoundation.swift"
part CoreGraphics CGFloat.swift Geometry.swift
part Dispatch "$old"/Darwin/Dispatch/{Dispatch,Block,Data,IO,Private,Queue,Source,Time}.swift
part Foundation "${foundation[@]}"
part Network NWPath.swift "$older"/Network/{Network,NWEndpoint,NWError}.swift
part os Log.swift

# ---- Concurrency, with the options of Runtimes/Core/Concurrency/CMakeLists.txt ----

echo "compiling concurrency ..."
cd "$core/Concurrency"
for file in *.gyb; do generate "$file"; done
# Swift counts on the clock of Apple's computers, which ticks 24 million times a second. Ours
# counts nanoseconds.
sed 's/^#define TIME_UNIT_USES_NANOSECONDS 0/#define TIME_UNIT_USES_NANOSECONDS 1/' DispatchGlobalExecutor.cpp >"$work/generated/DispatchGlobalExecutor.cpp"
{
    sed -n '/^add_library(swift_Concurrency/,/)$/p' CMakeLists.txt | grep -oE '^ +[A-Za-z0-9_-]+\.cpp' | tr -d ' ' | sed "s#^#$PWD/#"
    ls "$PWD/CFExecutor.cpp" "$core/CompatibilityOverride/CompatibilityOverride.cpp" "$work/generated/DispatchGlobalExecutor.cpp"
} >"$work/sources"
nice xargs -P "$(nproc --ignore=2)" -I{} bash -c 'compile "$work/concurrency" swift_Concurrency swift_Concurrency_EXPORTS "$1" \
    -DSWIFT_CONCURRENCY_USES_DISPATCH=1 -D__STDC_WANT_LIB_EXT1__=1 -fswift-async-fp=always -I "$core/Concurrency"' _ {} <"$work/sources"
{
    sed -n '/^add_library(swift_Concurrency/,/)$/p' CMakeLists.txt | grep -oE '[A-Za-z0-9_+/-]+\.swift' | sed "s#^/#$work/generated/#"
    ls {CFExecutor,DispatchExecutor,ExecutorImpl}.swift
} | awk '!seen[$0]++' >"$work/files"
# shellcheck disable=SC2046
core_swift _Concurrency swift_Concurrency "$work/concurrency/Swift.o" -DSWIFT_CONCURRENCY_USES_DISPATCH -Xcc -DSWIFT_CONCURRENCY_USES_DISPATCH \
    -Xfrontend -swift-async-frame-pointer=always -I "$work/resources/macosx" -I "$PWD/InternalShims" -Xcc -nostdlibinc \
    -Xcc "-isystem$root/Source/Libraries/Swift/Include" -Xcc "-idirafter$root/Source/Libraries/LibCxx/Include" $(cat "$work/files")
link _Concurrency "$work"/concurrency/*.o

# Ours, because Apple's is in no published source.
place=/System/Library/Frameworks/StoreKit.framework/StoreKit
part StoreKit "$root/Source/Libraries/Swift/StoreKit.swift"

mkdir -p "$result"
cp -R "$work"/result/* "$result"
(cd "$work/result" && find . -name '*.dylib' -o -name StoreKit) | sed "s#^\.#$result#"
