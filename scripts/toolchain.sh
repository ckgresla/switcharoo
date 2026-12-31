# The CLT 27.0 SDK shipped without the matching SwiftUI macro plugin.
if [[ -z "${SDKROOT:-}" && "$(xcrun --show-sdk-version)" == "27.0" && -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then
  export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi
