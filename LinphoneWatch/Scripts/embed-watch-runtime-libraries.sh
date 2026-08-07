#!/bin/sh

set -eu

# The watch simulator SDK is linked with static third-party libraries. The
# physical-watch SDK uses dynamic libraries so one set of frameworks can cover
# both arm64 and arm64_32 watches. Xcode does not discover those loose dylibs
# through the local Swift package, so embed and sign them in the app bundle.
if [ "${PLATFORM_NAME:-}" != "watchos" ]; then
	exit 0
fi

sdk_root="${SRCROOT}/../linphone-sdk"
arm64_library_directory="${sdk_root}/build-watchos-arm64/install/lib"
arm64_32_library_directory="${sdk_root}/build-watchos-arm64_32/install/lib"
destination_directory="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"

runtime_libraries="
libbv16.dylib
libbzrtp.0.dylib
libdecaf.0.dylib
libgsm.dylib
libjpeg.62.dylib
libjsoncpp.25.dylib
libopus.0.dylib
libspeex.6.dylib
libspeexdsp.6.dylib
libsqlite3.dylib
libsrtp2.2.7.0.dylib
libturbojpeg.0.dylib
libxerces-c.dylib
libxml2.2.dylib
libyuv.dylib
libz.1.dylib
"

runtime_frameworks="
mswebrtc
soci_core
soci_sqlite3
"

/bin/mkdir -p "${destination_directory}"

for library in ${runtime_libraries}; do
	arm64_library="${arm64_library_directory}/${library}"
	arm64_32_library="${arm64_32_library_directory}/${library}"
	destination="${destination_directory}/${library}"

	if [ ! -f "${arm64_library}" ] || [ ! -f "${arm64_32_library}" ]; then
		echo "error: Missing watchOS runtime library ${library}. Build both local SDK device architectures first." >&2
		exit 1
	fi

	/usr/bin/lipo -create "${arm64_library}" "${arm64_32_library}" -output "${destination}"
	/usr/bin/install_name_tool -id "@rpath/${library}" "${destination}"

	if [ "${CODE_SIGNING_ALLOWED:-NO}" = "YES" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
		/usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY}" --timestamp=none "${destination}"
	fi
done

for framework in ${runtime_frameworks}; do
	arm64_framework="${sdk_root}/build-watchos-arm64/install/Frameworks/${framework}.framework"
	arm64_32_framework="${sdk_root}/build-watchos-arm64_32/install/Frameworks/${framework}.framework"
	destination_framework="${destination_directory}/${framework}.framework"

	if [ ! -f "${arm64_framework}/${framework}" ] || [ ! -f "${arm64_32_framework}/${framework}" ]; then
		echo "error: Missing watchOS runtime framework ${framework}. Build both local SDK device architectures first." >&2
		exit 1
	fi

	/usr/bin/ditto "${arm64_framework}" "${destination_framework}"
	/usr/bin/lipo -create \
		"${arm64_framework}/${framework}" \
		"${arm64_32_framework}/${framework}" \
		-output "${destination_framework}/${framework}"
	/usr/bin/install_name_tool -id "@rpath/${framework}.framework/${framework}" "${destination_framework}/${framework}"

	if [ "${CODE_SIGNING_ALLOWED:-NO}" = "YES" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
		/usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY}" --timestamp=none "${destination_framework}"
	fi
done
