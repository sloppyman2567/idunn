#!/bin/bash
# Build Swift's library for Idunn and put it where Idunn looks for it:
#
#   Tools/Swift.sh <folder of the Swift compiler> <folder of Swift's source>
#
# The compiler is an unpacked download for Linux from https://www.swift.org, and the
# source is https://github.com/swiftlang/swift at the tag of the same version. Build
# Idunn first. This also needs clang, lld, cmake and python3, and takes a few minutes.
set -euo pipefail
[ $# = 2 ] || { sed -n '2,8s/^# \?//p' "$0"; exit 64; }
root=$(cd "$(dirname "$0")/.." && pwd)
toolchain=$(cd "$1" && pwd)
source=$(cd "$2" && pwd)
core=$source/Runtimes/Core
data=${XDG_DATA_HOME:-$HOME/.local/share}
result=$data/idunn/Libraries/usr/lib/swift/libswiftCore.dylib
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export root source core work

# Idunn's own libraries, from the last build.
own=
for folder in "$root"/target/{release,debug}/build/idunn{-*,/*}/out; do
    [ -f "$folder/AVFAudio.dylib" ] && { [ -z "$own" ] || [ "$folder" -nt "$own" ]; } && own=$folder
done
[ -n "$own" ] || { echo "Build Idunn first: cargo build --release" >&2; exit 1; }

mkdir -p "$work"/{generated,objects,resources,include/swift/Runtime,root,lib}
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
import sys
for line in open(sys.argv[1]):
    line = line.strip()
    if line and not line.startswith("#"):
        print('-Xfrontend -define-availability -Xfrontend "%s"' % line)
        if line.startswith("SwiftStdlib "):
            name = line.split(":")[0].replace("SwiftStdlib", "StdlibDeploymentTarget")
            print('-Xfrontend -define-availability -Xfrontend "%s: macOS 14.0"' % name)
P
features=$(grep -ohE 'experimental-feature [A-Za-z]+' "$core/cmake/modules/ExperimentalFeatures.cmake" CMakeLists.txt | awk '{print "-enable-experimental-feature", $2}' | sort -u)
ln -s "$toolchain/usr/lib/swift/clang" "$work/resources/clang"
echo "compiling Swift's half ..."
# shellcheck disable=SC2046,SC2086
swiftc -target arm64-apple-macosx14.0 -module-name Swift -parse-as-library -emit-object -wmo -O \
    -swift-version 5 -suppress-warnings -resource-dir "$work/resources" -module-cache-path "$work/cache" \
    -nostdlibimport -nostdimport -parse-stdlib -library-level api -runtime-compatibility-version none \
    -disable-autolinking-runtime-compatibility-dynamic-replacements -no-link-objc-runtime -enable-library-evolution \
    -Xfrontend -disable-autolinking-runtime-compatibility-concurrency -Xfrontend -enable-lexical-lifetimes=false \
    -Xfrontend -disable-implicit-concurrency-module-import -Xfrontend -disable-implicit-string-processing-module-import \
    -Xfrontend -enforce-exclusivity=unchecked -Xfrontend -empty-abi-descriptor -Xfrontend -target-min-inlining-version \
    -Xfrontend min -Xfrontend -prespecialize-generic-metadata -Xfrontend -enable-experimental-concise-pound-file \
    -Xfrontend -disable-objc-attr-requires-foundation-module -Xfrontend -require-explicit-availability=ignore \
    -Xfrontend -previous-module-installname-map-file -Xfrontend PreviousModuleInstallName.json \
    -Xfrontend -group-info-path -Xfrontend GroupInfo.json -Xllvm -sil-inline-generics -Xllvm -sil-partial-specialization \
    $features "@$work/availability" -DSWIFT_ENABLE_REFLECTION -DSWIFT_STDLIB_HAS_STDIN -DSWIFT_RUNTIME_OS_VERSIONING \
    -DSWIFT_STDLIB_HAS_ENVIRON -DSWIFT_STDLIB_ENABLE_VECTOR_TYPES -DSWIFT_OBJC_INTEROP -DSWIFT_LIBRARY_EVOLUTION \
    -DSWIFT_STDLIB_ENABLE_UNICODE_DATA -DSWIFT_STDLIB_HAS_COMMANDLINE -I "$core/SwiftShims/swift/shims" \
    -Xcc "-I$core/SwiftShims" -Xcc "-I$core/include" -Xcc -DswiftCore_EXPORTS -Xcc -DSWIFT_OBJC_INTEROP=1 \
    -o "$work/objects/Swift.o" $(cat "$work/files")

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
    ls "$work/generated/SwiftNativeNSXXXBase.mm" "$root/Source/Swift/Availability.cpp"
} | sort -u >"$work/sources"
compile() {
    local language=(-std=c++20 -fno-rtti -fno-exceptions)
    [ "${1##*.}" = m ] && language=(-std=c11 -fobjc-arc)
    # Two files may have the same name in different folders.
    clang --target=arm64-apple-macos14 -mcpu=generic+lse -O2 -c "${language[@]}" -w -nostdlib -fno-stack-protector -funwind-tables \
        -fblocks -fvisibility=hidden -fvisibility-inlines-hidden -nostdinc++ -nostdlibinc -isystem "$root/Source/Swift/Include" \
        -I "$root/Source/LibCxx/Config" -I "$root/External/libcxx/include" -I "$root/External/libcxxabi/include" \
        -idirafter "$root/Source/LibCxx/Include" -I "$work/include" -I "$core/include" -I "$core/runtime" -I "$core/SwiftShims" \
        -I "$core" -I "$source/include" -I "$source/stdlib/include" -I "$source/stdlib/public/runtime" -DNDEBUG -DSWIFT_RUNTIME \
        -DSWIFT_TARGET_LIBRARY_NAME=swiftRuntimeCore -DswiftCore_EXPORTS -DSWIFT_OBJC_INTEROP=1 -DSWIFT_LIBRARY_EVOLUTION=1 \
        -DSWIFT_ENABLE_REFLECTION -DSWIFT_ENABLE_RUNTIME_FUNCTION_COUNTERS -DSWIFT_STDLIB_HAS_STDIN -DSWIFT_RUNTIME_OS_VERSIONING \
        -DSWIFT_STDLIB_ENABLE_UNICODE_DATA -DSWIFT_STDLIB_HAS_ENVIRON -DSWIFT_THREADING_DARWIN \
        -DSWIFT_RUNTIME_ENABLE_LEAK_CHECKER=0 -DSWIFT_STDLIB_OVERRIDABLE_RETAIN_RELEASE -DSWIFT_STDLIB_SHORT_MANGLING_LOOKUPS \
        -DSWIFT_STDLIB_HAS_TYPE_PRINTING -DSWIFT_STDLIB_HAS_DLADDR -DSWIFT_STDLIB_HAS_DLSYM -DSWIFT_STDLIB_HAS_FILESYSTEM \
        '-DSWIFT_ARCH="arm64"' '-DSWIFT_LIB_SUBDIR="macosx"' -DSWIFT_STDLIB_ENABLE_VECTOR_TYPES -DSWIFT_STDLIB_HAS_LOCALE \
        "$1" -o "$work/objects/$(echo "$1" | md5sum | cut -c1-8)-$(basename "${1%.*}").o"
}
export -f compile
echo "compiling the runtime ..."
nice xargs -P "$(nproc --ignore=2)" -I{} bash -c 'compile "$1"' _ {} <"$work/sources"

# ---- Together, against Idunn's own libraries ----

libraries=()
for name in LibSystem LibObjc CoreFoundation LibCxx LibCxxAbi; do
    path=$work/root$(llvm-otool -D "$own/$name.dylib" | tail -1)
    mkdir -p "$(dirname "$path")"
    cp "$own/$name.dylib" "$path"
    libraries+=("$path")
done
mkdir -p "$(dirname "$result")"
ld64.lld -arch arm64 -platform_version macos 11.0 14.0 -dylib -syslibroot "$work/root" -ignore_auto_link -fixup_chains -dead_strip \
    -install_name /usr/lib/swift/libswiftCore.dylib -U __dyld_is_objc_constant -o "$work/libswiftCore.dylib" "$work"/objects/*.o \
    "${libraries[@]}" 2>&1 | grep -v 'newer than target' || true
mv "$work/libswiftCore.dylib" "$result"
echo "$result"
