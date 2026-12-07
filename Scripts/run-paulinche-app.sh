#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

paulinche_log="${PAULINCHE_LOG:-/tmp/paulinche.log}"
paulinche_middleware_log="${PAULINCHE_MIDDLEWARE_LOG:-/tmp/paulinche-middleware.log}"
for log_path in "$paulinche_log" "$paulinche_middleware_log"; do
    if [[ "$log_path" != /* || "$log_path" == "/" ]]; then
        echo "Log paths must be absolute files: $log_path" >&2
        exit 2
    fi
done

marketing_version="1.1.0"
build_number="$(git rev-list --count HEAD)"
git_short_hash="$(git rev-parse --short HEAD)"
if [[ ! "$build_number" =~ ^[0-9]+$ ]]; then
    echo "Could not derive the build number from the Git commit count." >&2
    exit 1
fi
if [[ ! "$git_short_hash" =~ ^[0-9a-f]+$ ]]; then
    echo "Could not derive the short Git revision." >&2
    exit 1
fi

# CompleteControl is an optional hardware integration whose package lives outside
# this repository. It is auto-detected and included when present; set
# PAULINCHE_NO_COMPLETECONTROL=1 to build without it when it is missing or drifting.
if [[ "${PAULINCHE_NO_COMPLETECONTROL:-0}" == "1" ]]; then
    export PAULINCHE_NO_COMPLETECONTROL
    echo "▸ Building without CompleteControl"
fi

# A simulator run can leave this override in the invoking shell. Do not let an
# absent simulator daemon prevent the app from discovering the hardware daemon.
if [[ "${KK_DAEMON_SOCKET:-}" == "/tmp/kontrol-simulator-daemon.sock" \
      && ! -S "$KK_DAEMON_SOCKET" ]]; then
    unset KK_DAEMON_SOCKET
fi

build_config="${PAULINCHE_BUILD_CONFIG:-debug}"
case "$build_config" in
    debug)
        product_resources="$repo_root/.build/out/Products/Debug"
        ;;
    release)
        product_resources="$repo_root/.build/out/Products/Release"
        ;;
    *)
        echo "Unsupported PAULINCHE_BUILD_CONFIG=$build_config (expected debug or release)" >&2
        exit 2
        ;;
esac

swift build -c "$build_config" --product PaulincheApp

app_bundle="${PAULINCHE_APP_BUNDLE:-$repo_root/.build/Paulinche.app}"
old_app_bundle="$repo_root/.build/PaulincheApp.app"
contents="$app_bundle/Contents"
macos="$contents/MacOS"
resources="$contents/Resources"
plist="$contents/Info.plist"
executable_name="Paulinche"
if [[ ! -d "$product_resources" ]]; then
    product_resources="$repo_root/.build/$build_config"
fi

mkdir -p "$macos" "$resources"
cp "$repo_root/.build/$build_config/PaulincheApp" "$macos/$executable_name"
cp "$repo_root/Sources/PaulincheApp/Resources/AppIcon.icns" "$resources/AppIcon.icns"
find "$product_resources" -maxdepth 1 -type d -name '*.bundle' -print0 | while IFS= read -r -d '' bundle; do
    destination="$resources/$(basename "$bundle")"
    rm -rf "$destination"
    /usr/bin/ditto "$bundle" "$destination"
done

if [[ ! -f "$plist" ]]; then
    /usr/bin/plutil -create xml1 "$plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string media.vanille.PaulincheApp.dev" "$plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundlePackageType string APPL" "$plist"
fi

/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $executable_name" "$plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string $executable_name" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName Cornucopia" "$plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleName string Cornucopia" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Cornucopia" "$plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string Cornucopia" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$plist"

set_plist_value() {
    local key="$1"
    local type="$2"
    local value="$3"
    /usr/libexec/PlistBuddy -c "Set :$key $value" "$plist" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Add :$key $type $value" "$plist"
}

set_plist_value "CFBundleIdentifier" "string" "${PAULINCHE_BUNDLE_IDENTIFIER:-media.vanille.PaulincheApp.dev}"
set_plist_value "CFBundleShortVersionString" "string" "$marketing_version"
set_plist_value "CFBundleVersion" "string" "$build_number"
set_plist_value "PaulincheGitShortHash" "string" "$git_short_hash"

add_document_type() {
    local index="$1"
    local name="$2"
    local role="$3"
    local rank="$4"
    local uti="$5"
    shift 5

    /usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:$index dict" "$plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:$index:CFBundleTypeName string $name" "$plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:$index:CFBundleTypeRole string $role" "$plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:$index:LSHandlerRank string $rank" "$plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:$index:LSItemContentTypes array" "$plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:$index:LSItemContentTypes:0 string $uti" "$plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:$index:CFBundleTypeExtensions array" "$plist"
    local position=0
    for extension in "$@"; do
        /usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes:$index:CFBundleTypeExtensions:$position string $extension" "$plist"
        position=$((position + 1))
    done
}

add_exported_type() {
    local index="$1"
    local identifier="$2"
    local description="$3"
    local extension="$4"

    /usr/libexec/PlistBuddy -c "Add :UTExportedTypeDeclarations:$index dict" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTExportedTypeDeclarations:$index:UTTypeIdentifier string $identifier" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTExportedTypeDeclarations:$index:UTTypeDescription string $description" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTExportedTypeDeclarations:$index:UTTypeConformsTo array" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTExportedTypeDeclarations:$index:UTTypeConformsTo:0 string public.data" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTExportedTypeDeclarations:$index:UTTypeTagSpecification dict" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTExportedTypeDeclarations:$index:UTTypeTagSpecification:public.filename-extension array" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTExportedTypeDeclarations:$index:UTTypeTagSpecification:public.filename-extension:0 string $extension" "$plist"
}

add_imported_type() {
    local index="$1"
    local identifier="$2"
    local description="$3"
    shift 3

    /usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:$index dict" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:$index:UTTypeIdentifier string $identifier" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:$index:UTTypeDescription string $description" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:$index:UTTypeConformsTo array" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:$index:UTTypeConformsTo:0 string public.data" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:$index:UTTypeTagSpecification dict" "$plist"
    /usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:$index:UTTypeTagSpecification:public.filename-extension array" "$plist"
    local position=0
    for extension in "$@"; do
        /usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations:$index:UTTypeTagSpecification:public.filename-extension:$position string $extension" "$plist"
        position=$((position + 1))
    done
}

add_url_type() {
    local index="$1"
    local name="$2"
    local scheme="$3"

    /usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:$index dict" "$plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:$index:CFBundleURLName string $name" "$plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:$index:CFBundleURLSchemes array" "$plist"
    /usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:$index:CFBundleURLSchemes:0 string $scheme" "$plist"
}

set_plist_value "LSMinimumSystemVersion" "string" "26.0"
/usr/libexec/PlistBuddy -c "Delete :CFBundleDocumentTypes" "$plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleDocumentTypes array" "$plist"
add_document_type 0 "Cornucopia Project" "Editor" "Owner" "media.vanille.paulinche.project" "paulinche"
add_document_type 1 "ProTracker Module" "Viewer" "Alternate" "org.protracker.mod" "mod"
add_document_type 2 "FastTracker Module" "Viewer" "Alternate" "org.fasttracker.xm" "xm"
add_document_type 3 "Scream Tracker Module" "Viewer" "Alternate" "org.screamtracker.s3m" "s3m"
add_document_type 4 "Hippel Module" "Viewer" "Alternate" "media.vanille.paulinche.hippel-module" "hip" "hipc" "hip7"
add_document_type 5 "TFMX Module" "Viewer" "Alternate" "media.vanille.paulinche.tfmx-module" "mdat" "tfx" "tfm" "tfhd"

/usr/libexec/PlistBuddy -c "Delete :UTExportedTypeDeclarations" "$plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :UTExportedTypeDeclarations array" "$plist"
add_exported_type 0 "media.vanille.paulinche.project" "Cornucopia Project" "paulinche"

/usr/libexec/PlistBuddy -c "Delete :UTImportedTypeDeclarations" "$plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :UTImportedTypeDeclarations array" "$plist"
add_imported_type 0 "org.protracker.mod" "ProTracker Module" "mod"
add_imported_type 1 "org.fasttracker.xm" "FastTracker Module" "xm"
add_imported_type 2 "org.screamtracker.s3m" "Scream Tracker Module" "s3m"
add_imported_type 3 "media.vanille.paulinche.hippel-module" "Hippel Module" "hip" "hipc" "hip7"
add_imported_type 4 "media.vanille.paulinche.tfmx-module" "TFMX Module" "mdat" "tfx" "tfm" "tfhd"

/usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes array" "$plist"
add_url_type 0 "Paulinche Open URL" "paulinche"

# Keep every embedded bundle on the same Git-derived build number as the app.
find "$resources" -name Info.plist -type f -print0 | while IFS= read -r -d '' embedded_plist; do
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "$embedded_plist" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $build_number" "$embedded_plist"
done

/usr/bin/codesign --force --sign - --deep "$app_bundle" >/dev/null

# Release packaging shares the document declarations and resource assembly,
# but must not change the running development app or its logging environment.
if [[ "${PAULINCHE_PACKAGE_ONLY:-0}" == "1" ]]; then
    printf '%s\n' "$app_bundle"
    exit 0
fi

/bin/rm -f "$paulinche_log" "$paulinche_middleware_log"
export LOGLEVEL=TRACE
# Flight recorder by default: TRACE logging stays in RAM and only reaches
# $paulinche_log when flushed, so timing-sensitive behavior stays undisturbed.
# Flush the last N seconds with:  kill -USR1 $(pgrep -x Paulinche)
# An .error/.fault log entry flushes automatically (autodump).
# PAULINCHE_RING_KEEP=0 restores direct (live) file logging.
paulinche_ring_keep="${PAULINCHE_RING_KEEP:-30}"
if [[ "$paulinche_ring_keep" == "0" ]]; then
    export LOGSINK="file://$paulinche_log"
else
    export LOGSINK="ring://?keep=${paulinche_ring_keep}&target=file://${paulinche_log}&autodump=error&signal=USR1"
fi
export COMPLETECONTROL_LOGLEVEL=TRACE
export KK_DAEMON_LOG_FILE="$paulinche_middleware_log"
launchctl setenv LOGLEVEL "$LOGLEVEL"
launchctl setenv LOGSINK "$LOGSINK"
launchctl setenv COMPLETECONTROL_LOGLEVEL "$COMPLETECONTROL_LOGLEVEL"
launchctl setenv KK_DAEMON_LOG_FILE "$KK_DAEMON_LOG_FILE"

quit_application() {
    local name="$1"
    /usr/bin/osascript -e "tell application \"$name\" to quit" >/dev/null 2>&1 &
    local pid="$!"
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        if ! kill -0 "$pid" >/dev/null 2>&1; then
            wait "$pid" >/dev/null 2>&1 || true
            return
        fi
        /bin/sleep 0.1
    done
    /bin/kill "$pid" >/dev/null 2>&1 || true
    wait "$pid" >/dev/null 2>&1 || true
}

quit_application "PaulincheApp"
quit_application "Paulinche"
/usr/bin/pkill -x PaulincheApp >/dev/null 2>&1 || true
/usr/bin/pkill -x Paulinche >/dev/null 2>&1 || true
/bin/sleep 1
/bin/rm -rf "$old_app_bundle"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app_bundle" >/dev/null 2>&1 || true
if [[ "$#" -gt 0 ]]; then
    /usr/bin/open -n "$app_bundle" --args "$@"
else
    /usr/bin/open -n "$app_bundle"
fi
