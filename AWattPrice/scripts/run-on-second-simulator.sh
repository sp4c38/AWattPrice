#!/bin/sh
# Called by the AWattPrice scheme right before Xcode starts the app.
# Starts the freshly built app on the other of the two test phones as well, so German and English
# can be compared side by side. Does nothing for other devices or if a phone doesn't exist.
#
# The second app isn't started by Xcode, so there is no debugger.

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

# Xcode enables test purchases only on the phone it starts itself, by storing the .storekit file in the simulator.
# Without that file, the App Store asks for an Apple Account. This does the same for the second phone.
enable_test_purchases() {
    storekit_file="$PROJECT_DIR/AWattPrice/AWattPrice.storekit"
    [ -f "$storekit_file" ] || return 0

    for container in "$HOME/Library/Developer/CoreSimulator/Devices/$1/data/Containers/Shared/AppGroup"/*; do
        group=$(plutil -extract MCMMetadataIdentifier raw \
            "$container/.com.apple.mobile_container_manager.metadata.plist" 2>/dev/null)
        [ "$group" = "group.com.apple.storekit" ] || continue

        config_dir="$container/Documents/Persistence/Octane/$PRODUCT_BUNDLE_IDENTIFIER"
        mkdir -p "$config_dir" && cp "$storekit_file" "$config_dir/Configuration.storekit" &&
            echo "Test purchases enabled"
        return 0
    done
    echo "Test purchases not enabled: StoreKit container not found"
}

# In the background, so Xcode doesn't have to wait for the second phone.
(
    xcrun simctl bootstatus "$second_udid" -b
    xcrun simctl status_bar "$second_udid" override --time "9:41"
    open "devices://device/open?id=$second_udid"
    enable_test_purchases "$second_udid"
    xcrun simctl install "$second_udid" "$app" &&
        xcrun simctl launch --terminate-running-process "$second_udid" "$PRODUCT_BUNDLE_IDENTIFIER"
) > "${TMPDIR:-/tmp}/awattprice-second-simulator.log" 2>&1 &
