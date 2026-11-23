#!/bin/zsh
set -euo pipefail

readonly production_app_id="io.github.uponom.LightQuickLook"
readonly production_extension_id="io.github.uponom.LightQuickLook.Preview"
readonly development_app_id="io.github.uponom.LightQuickLook.Dev"
readonly development_extension_id="io.github.uponom.LightQuickLook.Dev.Preview"
readonly quick_look_extension_point="com.apple.quicklook.preview"
readonly lsregister_path="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"

usage() {
  cat <<'EOF'
usage: switch-quicklook.sh <production|development> [--dry-run] [--restart-finder]

Switches the elected LightQuickLook Quick Look provider for the current user.
Both applications remain installed; only one preview extension is elected.

Options:
  --dry-run          Validate bundles and print commands without changing state.
  --restart-finder   Restart Finder after changing the PlugInKit election.
  -h, --help         Show this help.

Default application paths:
  /Applications/LightQuickLook.app
  /Applications/LightQuickLook Dev.app

The paths can be overridden for testing with:
  LIGHTQUICKLOOK_PRODUCTION_APP
  LIGHTQUICKLOOK_DEVELOPMENT_APP
EOF
}

print_command() {
  local argument
  print -n -- "+"
  for argument in "$@"; do
    printf " %q" "$argument"
  done
  print
}

run_command() {
  print_command "$@"
  if (( ! dry_run )); then
    "$@"
  fi
}

run_optional_command() {
  print_command "$@"
  if (( ! dry_run )); then
    "$@" >/dev/null 2>&1 || true
  fi
}

bundle_identifier() {
  local bundle_path="$1"
  /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$bundle_path/Contents/Info.plist" 2>/dev/null
}

extension_path_for_app() {
  local app_path="$1"
  local -a extension_paths
  extension_paths=("$app_path"/Contents/PlugIns/*.appex(N))

  if (( ${#extension_paths} != 1 )); then
    print -u2 "expected exactly one embedded extension in: $app_path"
    return 65
  fi

  print -r -- "$extension_paths[1]"
}

validate_application() {
  local app_path="$1"
  local expected_app_id="$2"
  local expected_extension_id="$3"
  local label="$4"
  local actual_app_id
  local extension_path
  local actual_extension_id

  if [[ ! -d "$app_path" ]]; then
    print -u2 "$label application not found: $app_path"
    return 66
  fi

  if [[ ! -f "$app_path/Contents/Info.plist" ]]; then
    print -u2 "$label application has no Info.plist: $app_path"
    return 65
  fi

  actual_app_id="$(bundle_identifier "$app_path")" || {
    print -u2 "cannot read bundle identifier from: $app_path"
    return 65
  }
  if [[ "$actual_app_id" != "$expected_app_id" ]]; then
    print -u2 "$label application has unexpected bundle identifier"
    print -u2 "  expected: $expected_app_id"
    print -u2 "  actual:   $actual_app_id"
    print -u2 "  path:     $app_path"
    return 65
  fi

  extension_path="$(extension_path_for_app "$app_path")" || return
  actual_extension_id="$(bundle_identifier "$extension_path")" || {
    print -u2 "cannot read extension bundle identifier from: $extension_path"
    return 65
  }
  if [[ "$actual_extension_id" != "$expected_extension_id" ]]; then
    print -u2 "$label extension has unexpected bundle identifier"
    print -u2 "  expected: $expected_extension_id"
    print -u2 "  actual:   $actual_extension_id"
    print -u2 "  path:     $extension_path"
    return 65
  fi

  /usr/bin/codesign --verify --strict "$extension_path"
  /usr/bin/codesign --verify --strict "$app_path"

  print -r -- "$extension_path"
}

registration_line_for_path() {
  local registration_output="$1"
  local extension_path="$2"
  print -r -- "$registration_output" | /usr/bin/grep -F -- "$extension_path" | /usr/bin/head -n 1
}

warn_about_other_instances() {
  local registration_output="$1"
  local expected_extension_path="$2"
  local line

  while IFS= read -r line; do
    [[ "$line" == *".appex"* ]] || continue
    [[ "$line" == *"$expected_extension_path"* ]] && continue
    print -u2 "warning: another physical instance is registered:"
    print -u2 "  $line"
  done <<< "$registration_output"
}

verify_election() {
  local extension_id="$1"
  local expected_extension_path="$2"
  local expected_marker="$3"
  local label="$4"
  local registration_output
  local registration_line

  registration_output="$(/usr/bin/pluginkit -m -A -D -v -i "$extension_id")"
  registration_line="$(registration_line_for_path "$registration_output" "$expected_extension_path")"

  if [[ -z "$registration_line" ]]; then
    print -u2 "$label extension is not registered at the expected path:"
    print -u2 "  $expected_extension_path"
    return 69
  fi
  if [[ "${registration_line[1]}" != "$expected_marker" ]]; then
    print -u2 "$label extension has unexpected PlugInKit election:"
    print -u2 "  $registration_line"
    return 69
  fi

  warn_about_other_instances "$registration_output" "$expected_extension_path"
  print -r -- "$registration_line"
}

if [[ $# -lt 1 ]]; then
  usage >&2
  exit 64
fi
if [[ "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  exit 0
fi

mode="$1"
shift

dry_run=0
restart_finder=0
while (( $# > 0 )); do
  case "$1" in
    --dry-run)
      dry_run=1
      ;;
    --restart-finder)
      restart_finder=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      print -u2 "unknown option: $1"
      usage >&2
      exit 64
      ;;
  esac
  shift
done

if [[ "$(/usr/bin/uname -s)" != "Darwin" ]]; then
  print -u2 "LightQuickLook provider switching is supported only on macOS"
  exit 69
fi
if [[ ! -x "$lsregister_path" ]]; then
  print -u2 "lsregister not found: $lsregister_path"
  exit 69
fi

production_app_path="${LIGHTQUICKLOOK_PRODUCTION_APP:-/Applications/LightQuickLook.app}"
development_app_path="${LIGHTQUICKLOOK_DEVELOPMENT_APP:-/Applications/LightQuickLook Dev.app}"

case "$mode" in
  production)
    active_label="production"
    active_app_path="$production_app_path"
    active_app_id="$production_app_id"
    active_extension_id="$production_extension_id"
    inactive_label="development"
    inactive_app_path="$development_app_path"
    inactive_app_id="$development_app_id"
    inactive_extension_id="$development_extension_id"
    ;;
  development)
    active_label="development"
    active_app_path="$development_app_path"
    active_app_id="$development_app_id"
    active_extension_id="$development_extension_id"
    inactive_label="production"
    inactive_app_path="$production_app_path"
    inactive_app_id="$production_app_id"
    inactive_extension_id="$production_extension_id"
    ;;
  *)
    print -u2 "unknown provider: $mode"
    usage >&2
    exit 64
    ;;
esac

print "Validating $active_label application..."
active_extension_path="$(validate_application \
  "$active_app_path" \
  "$active_app_id" \
  "$active_extension_id" \
  "$active_label")"

inactive_extension_path=""
if [[ -d "$inactive_app_path" ]]; then
  print "Validating $inactive_label application..."
  inactive_extension_path="$(validate_application \
    "$inactive_app_path" \
    "$inactive_app_id" \
    "$inactive_extension_id" \
    "$inactive_label")"
else
  print "$inactive_label application is not installed; there is no inactive bundle to register."
fi

print "Switching Quick Look provider to $active_label..."

if [[ -n "$inactive_extension_path" ]]; then
  run_command "$lsregister_path" -f "$inactive_app_path"
  run_command /usr/bin/pluginkit -a "$inactive_extension_path"
fi
run_command /usr/bin/pluginkit -e ignore -p "$quick_look_extension_point" -i "$inactive_extension_id"

run_command "$lsregister_path" -f "$active_app_path"
run_command /usr/bin/pluginkit -a "$active_extension_path"
run_command /usr/bin/pluginkit -e use -p "$quick_look_extension_point" -i "$active_extension_id"

run_optional_command /usr/bin/pkill -x LightQuickLookPreview
run_optional_command /usr/bin/pkill -x "LightQuickLook Dev Preview"
run_optional_command /usr/bin/pkill -x QuickLookUIService
run_command /usr/bin/qlmanage -r
run_command /usr/bin/qlmanage -r cache

if (( restart_finder )); then
  run_optional_command /usr/bin/pkill -x Finder
fi

if (( dry_run )); then
  print "Dry run complete; no registration or election was changed."
  exit 0
fi

print "Verifying PlugInKit elections..."
verify_election "$active_extension_id" "$active_extension_path" "+" "$active_label"
if [[ -n "$inactive_extension_path" ]]; then
  verify_election "$inactive_extension_id" "$inactive_extension_path" "-" "$inactive_label"
fi

print "Active Quick Look provider: $active_label"
print "Application: $active_app_path"
print "Close any existing Quick Look window before testing a new preview."
