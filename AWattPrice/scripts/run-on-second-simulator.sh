#!/bin/sh
# Called by the AWattPrice scheme right before Xcode starts the app.
# Starts the freshly built app on the other of the two test phones as well, so German and English
# can be compared side by side. Does nothing for other devices or if a phone doesn't exist.
#
# The second app isn't started by Xcode: no debugger, and test purchases from the .storekit file don't work there.

ENGLISH_PHONE="iPhone 18 Pro"
GERMAN_PHONE="iPhone 18 Pro Deutsch"

[ "$PLATFORM_NAME" = "iphonesimulator" ] || exit 0

udid_of() {
    xcrun simctl list devices available | grep -F "    $1 (" | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -n 1
}

english_udid=$(udid_of "$ENGLISH_PHONE")
german_udid=$(udid_of "$GERMAN_PHONE")
[ -n "$english_udid" ] && [ -n "$german_udid" ] || exit 0

case "$TARGET_DEVICE_IDENTIFIER" in
    "$english_udid") second_udid=$german_udid ;;
    "$german_udid") second_udid=$english_udid ;;
    *) exit 0 ;;
esac

app="$TARGET_BUILD_DIR/$WRAPPER_NAME"
[ -d "$app" ] || exit 0

# In the background, so Xcode doesn't have to wait for the second phone.
(
    xcrun simctl bootstatus "$second_udid" -b
    xcrun simctl status_bar "$second_udid" override --time "9:41"
    open "devices://device/open?id=$second_udid"
    xcrun simctl install "$second_udid" "$app" &&
        xcrun simctl launch --terminate-running-process "$second_udid" "$PRODUCT_BUNDLE_IDENTIFIER"
) > "${TMPDIR:-/tmp}/awattprice-second-simulator.log" 2>&1 &
